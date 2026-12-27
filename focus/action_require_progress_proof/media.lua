-- Proof evidence capture: screenshot, camera photo or video, screen recording and file upload,
-- each returned as a removable evidence table.
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
if sourceDir:sub(1, 1) ~= "/" then sourceDir = assert(hs.fs.pathToAbsolute(sourceDir)) end
local evidenceFile = dofile(sourceDir .. "/evidence_file.lua")
local photoModule = sourceDir .. "/photo_camera/camera_capture.lua"

local Media = {}
local helper = sourceDir .. "/.build/FocusProofMedia.app/Contents/MacOS/FocusProofMedia"
local buildScript = sourceDir .. "/native/build.sh"
local nativeSource = sourceDir .. "/native/main.swift"
local owned = setmetatable({}, { __mode = "k" })
local kinds = { screenshot = true, photo = true, record = true, upload = true, paste = true }
local videos = { mov = true, mp4 = true, m4v = true, mpg = true, mpeg = true, avi = true, ["3gp"] = true, ["3g2"] = true }
local maxVideoBytes = 1024 * 1024 * 1024
local maxVideoSeconds = 2 * 60 * 60
local maxFrames = 6

local function readableSize(path)
  local info = hs.fs.attributes(path)
  return info and info.mode == "file" and info.size > 0 and info.size or nil
end

local function clearWorkspace(directory, keepFrames)
  os.remove(directory .. "/screenshot.png")
  os.remove(directory .. "/recording.mov")
  os.remove(directory .. "/finish")
  if keepFrames then return end
  for index = 1, maxFrames do
    os.remove(directory .. "/frame-" .. index .. ".png")
  end
  hs.fs.rmdir(directory)
end

function Media.remove(evidence)
  local cleanup = owned[evidence]
  if not cleanup then return end
  owned[evidence] = nil
  cleanup()
end

function Media.start(kind, done)
  if not kinds[kind] or type(done) ~= "function" then return nil, "Choose a supported evidence source." end
  if (kind == "screenshot" or kind == "record") and not hs.screenRecordingState(true) then
    return nil, "Allow Screen Recording for Hammerspoon in System Settings, then try again."
  end

  local directory, created = hs.execute("/usr/bin/mktemp -d -t focus-proof")
  directory = created and directory:match("^(/[^\n]+)\n$") or nil
  if not directory then return nil, "Couldn’t prepare private storage for the attachment." end

  local operation = {}
  local closed, workspaceKept, task, photo, timer
  local finishRequested = false

  local function stopTimer()
    if timer then timer:stop() end
    timer = nil
  end

  function operation.stop()
    if closed then return end
    closed = true
    stopTimer()
    if task and task:isRunning() then task:terminate() end
    if photo then photo.stop() end
    clearWorkspace(directory)
  end

  local function complete(evidence, message, cleanup, keepFrames)
    if closed then
      if cleanup then cleanup() end
      return
    end
    closed = true
    workspaceKept = keepFrames
    stopTimer()
    if cleanup then owned[evidence] = cleanup end
    clearWorkspace(directory, keepFrames)
    local ok, err = pcall(done, evidence, message)
    if not ok then
      Media.remove(evidence)
      error(err)
    end
  end

  local function runTask(executable, args, callback, message, timeout)
    local child
    child = hs.task.new(executable, function(code, stdout, stderr)
      if closed then
        if not workspaceKept then clearWorkspace(directory) end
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
      return complete(nil, message)
    end
    if timeout and not closed and task == child then
      timer = hs.timer.doAfter(timeout, function()
        if closed or task ~= child then return end
        task = nil
        if child:isRunning() then child:terminate() end
        complete(nil, message)
      end)
    end
  end

  local function withHelper(continuation)
    local built = hs.fs.attributes(helper, "modification")
    local changed = math.max(hs.fs.attributes(buildScript, "modification") or 0,
      hs.fs.attributes(nativeSource, "modification") or 0)
    if built and built >= changed then return continuation() end
    local message = "Couldn’t prepare the Mac evidence helper. Try again."
    runTask("/bin/sh", { buildScript }, function(code)
      if code == 0 then return continuation() end
      complete(nil, message)
    end, message, 90)
  end

  local function stillOrText(path, name)
    local ok, attachment, message = pcall(evidenceFile.read, path)
    if not ok then return complete(nil, "Couldn’t prepare the selected attachment.") end
    if not attachment then return complete(nil, message) end

    local evidence = { name = name or attachment.name, text = attachment.text }
    if not attachment.imagePath then return complete(evidence) end

    local destination = directory .. "/frame-1.png"
    local moved = os.rename(attachment.imagePath, destination)
    evidenceFile.remove(attachment)
    if not moved or not readableSize(destination) then
      return complete(nil, "Couldn’t prepare the image for review.")
    end
    evidence.imagePaths = { destination }
    complete(evidence, nil, function() clearWorkspace(directory) end, true)
  end

  local function sample(path, name)
    local bytes = readableSize(path)
    if not bytes then return complete(nil, "Choose a readable video with some content.") end
    if bytes > maxVideoBytes then return complete(nil, "Choose a video up to 1 GiB.") end
    local message = "Couldn’t sample that video. Try a readable local video up to two hours long."
    runTask(helper, { "sample", path, directory }, function(code, stdout)
      if code ~= 0 then return complete(nil, message) end
      local ok, info = pcall(hs.json.decode, stdout)
      if not ok or type(info) ~= "table" or type(info.duration) ~= "number"
          or not (info.duration > 0 and info.duration <= maxVideoSeconds)
          or type(info.count) ~= "number" or info.count % 1 ~= 0
          or info.count < (info.duration >= 2 and 3 or 1) or info.count > maxFrames then
        return complete(nil, message)
      end
      local paths = {}
      for index = 1, info.count do
        local frame = directory .. "/frame-" .. index .. ".png"
        if not readableSize(frame) then return complete(nil, message) end
        paths[index] = frame
      end
      complete({ name = name, imagePaths = paths, duration = info.duration }, nil,
        function() clearWorkspace(directory) end, true)
    end, "Couldn’t finish preparing the video. Try a shorter video.", 60)
  end

  local function attachFile(path)
    local name = path:match("[^/]+$")
    if not name then return complete(nil, "Choose a file with some content.") end
    local extension = name:lower():match("%.([^%.]+)$")
    if videos[extension] then return sample(path, name) end
    stillOrText(path)
  end

  if kind == "screenshot" then
    local path = directory .. "/screenshot.png"
    local message = "Couldn’t take a screenshot. Check Screen Recording permission or attach a file."
    runTask("/usr/sbin/screencapture", { "-i", "-x", "-o", "-tpng", path }, function(code, _, stderr)
      if code == 0 and readableSize(path) then return stillOrText(path, "Screenshot.png") end
      if code ~= 0 and stderr and stderr:find("%S") then return complete(nil, message) end
      complete(nil)
    end, message)
  elseif kind == "photo" then
    -- The Camera tile: a photo or a silent video. Other sources remain usable if the camera helper is absent.
    local loaded, startPhoto = pcall(dofile, photoModule)
    if not loaded then return complete(nil, "Photo capture is unavailable. Try attaching a file.") end
    local ok, capture, message = pcall(startPhoto, function(path, failure, result)
      if closed then return end
      if path and result == "video" then
        -- camera_capture deletes its files as soon as this returns, so take the movie now.
        local movie = directory .. "/recording.mov"
        if not os.rename(path, movie) then return complete(nil, "Couldn’t prepare the video for review.") end
        return withHelper(function() sample(movie, "Camera video.mov") end)
      end
      if path then return stillOrText(path, "Photo.png") end
      complete(nil, failure)
    end)
    if ok and capture then photo = capture
    else complete(nil, message or "Couldn’t open the Mac camera.") end
  elseif kind == "upload" then
    withHelper(function()
      local message = "Couldn’t open the Mac file picker. Try again."
      runTask(helper, { "pick" }, function(code, path)
        if code == 2 then return complete(nil) end
        if code ~= 0 or type(path) ~= "string" or path:sub(1, 1) ~= "/" or path:find("%z") then
          return complete(nil, message)
        end
        attachFile(path)
      end, message)
    end)
  elseif kind == "paste" then
    local copied = hs.pasteboard.readURL()
    local path = type(copied) == "table" and copied.filePath
    if path then
      local extension = path:lower():match("%.([^%./]+)$")
      if videos[extension] then withHelper(function() attachFile(path) end)
      else attachFile(path) end
    else
      local image = hs.pasteboard.readImage()
      local saved = directory .. "/screenshot.png"
      if image and image:saveToFile(saved, false, "PNG") then stillOrText(saved, "Screenshot.png")
      else complete(nil, "Copy a screenshot first, then press Cmd+V.") end
    end
  else
    function operation.finish()
      if finishRequested then return true end
      if closed then return nil, "The recording is no longer active." end
      local marker = io.open(directory .. "/finish", "wb")
      if not marker then
        return nil, "Couldn’t finish the recording. Try again."
      end
      marker:close()
      finishRequested = true
      return true
    end

    -- The whole main screen, leaving Hammerspoon's windows out. A limit stop keeps the video, as Stop does.
    local screen = hs.screen.mainScreen() or hs.screen.primaryScreen()
    local displayID = screen and screen:id()
    withHelper(function()
      local message = "Couldn’t record the screen. Try again or attach a file."
      runTask(helper, { "record-screen", directory, tostring(displayID or 0) }, function(code)
        local movie = directory .. "/recording.mov"
        if code == 0 and readableSize(movie) then return sample(movie, "Screen recording.mov") end
        if code == 3 then
          message = "Allow Screen Recording for Hammerspoon in System Settings, then try again."
        elseif code == 4 then
          message = "There is no screen to record. Try again."
        elseif code == 5 then
          message = "The screen recording stopped unexpectedly. Try again."
        end
        complete(nil, message)
      end, message, 15 * 60 + 45)
    end)
  end

  return operation
end

return Media
