-- Runs FocusMeditationPicker (Photos or a file) and returns the chosen recording; builds the helper when needed.
-- A recording from Photos is a private copy this module owns and deletes; a file chosen in place is never touched.
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
if sourceDir:sub(1, 1) ~= "/" then sourceDir = assert(hs.fs.pathToAbsolute(sourceDir)) end

local Picker = {}
local helper = sourceDir .. "/picker/.build/FocusMeditationPicker.app/Contents/MacOS/FocusMeditationPicker"
local buildScript = sourceDir .. "/picker/build.sh"
local nativeSource = sourceDir .. "/picker/main.swift"
local buildSeconds = 90
local owned = setmetatable({}, { __mode = "k" }) -- recordings this module made, so only those are deleted

local failures = {
  build = "Couldn’t prepare the picker. Try again.",
  space = "Not enough free disk space to bring that video out of Photos.",
  photos = "Couldn’t open Photos. Try again.",
  file = "Couldn’t open the file picker. Try again.",
}

local function readableFile(path)
  local info = hs.fs.attributes(path)
  return type(info) == "table" and info.mode == "file" and (info.size or 0) > 0
end

-- Empties and removes a private directory made for a Photos pick. Only plain files directly inside it go.
local function clearDirectory(directory)
  if not directory then return end
  local ok, iterator, state = pcall(hs.fs.dir, directory)
  if ok and iterator then
    for entry in iterator, state do
      if entry ~= "." and entry ~= ".." then
        local path = directory .. "/" .. entry
        local info = hs.fs.attributes(path)
        if type(info) == "table" and info.mode == "file" then os.remove(path) end
      end
    end
  end
  hs.fs.rmdir(directory)
end

local function makeDirectory()
  local output, ok = hs.execute("/usr/bin/mktemp -d -t focus-meditation")
  return ok and type(output) == "string" and output:match("^(/[^\n]+)\n?$") or nil
end

local function helperIsCurrent()
  local built = hs.fs.attributes(helper, "modification")
  local changed = math.max(hs.fs.attributes(buildScript, "modification") or 0,
    hs.fs.attributes(nativeSource, "modification") or 0)
  return built ~= nil and built >= changed
end

function Picker.remove(recording)
  local directory = owned[recording]
  if not directory then return end
  owned[recording] = nil
  os.remove(recording.path)
  clearDirectory(directory)
end

function Picker.start(source, done)
  if (source ~= "photos" and source ~= "file") or type(done) ~= "function" then
    return nil, "Choose Photos or a file."
  end
  local directory
  if source == "photos" then
    directory = makeDirectory()
    if not directory then return nil, failures.photos end
  end

  local handle = {}
  local closed, delivered, task, timer = false, false, nil, nil

  local function stopTimer()
    if timer then timer:stop() end
    timer = nil
  end

  local function complete(recording, message)
    if closed then
      if recording then Picker.remove(recording) end
      return
    end
    closed, delivered = true, recording ~= nil
    stopTimer()
    if not recording then clearDirectory(directory) end
    local ok, err = pcall(done, recording, message)
    if not ok then
      if recording then Picker.remove(recording) end
      error(err)
    end
  end

  function handle.stop()
    if closed then return end
    closed = true
    stopTimer()
    if task and task:isRunning() then task:terminate() end
    task = nil
    clearDirectory(directory)
  end

  local function run(executable, args, callback, failure, timeout)
    local child
    child = hs.task.new(executable, function(code, stdout, stderr)
      if closed then
        -- Stopped while the helper was finishing: whatever it left in the private directory goes.
        if not delivered then clearDirectory(directory) end
        return
      end
      if task ~= child then return end
      task = nil
      stopTimer()
      callback(code, stdout, stderr)
    end, args)
    task = child
    if not child or not child:start() then
      task = nil
      return complete(nil, failure)
    end
    if timeout and not closed and task == child then
      timer = hs.timer.doAfter(timeout, function()
        if closed or task ~= child then return end
        task = nil
        if child:isRunning() then child:terminate() end
        complete(nil, failure)
      end)
    end
  end

  local function pick()
    local args = source == "photos" and { "photos", directory } or { "file" }
    run(helper, args, function(code, stdout)
      if code == 2 then return complete(nil, nil) end
      if code == 5 and source == "photos" then return complete(nil, failures.space) end
      local path = code == 0 and type(stdout) == "string" and stdout:match("^(/[^\n]+)\n?$") or nil
      if not path or path:find("%z") or not readableFile(path) then
        return complete(nil, failures[source])
      end
      local name = path:match("([^/]+)$")
      if source == "photos" then
        -- An owned file must sit directly in its private directory, so remove() can never reach another file.
        if path:sub(1, #directory + 1) ~= directory .. "/" or path:find("/", #directory + 2, true) then
          return complete(nil, failures.photos)
        end
      end
      local recording = { path = path, name = name, source = source, owned = source == "photos", dir = directory }
      if source == "photos" then owned[recording] = directory end
      complete(recording, nil)
    end, failures[source])
  end

  if helperIsCurrent() then
    pick()
  else
    run("/bin/sh", { buildScript }, function(code)
      if code ~= 0 or not helperIsCurrent() then return complete(nil, failures.build) end
      pick()
    end, failures.build, buildSeconds)
  end
  return handle
end

return Picker
