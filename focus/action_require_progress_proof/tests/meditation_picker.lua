-- Tests for picker.lua with fake hs.task, hs.fs, hs.execute and hs.timer: no helper is built or shown.
-- Covers building on demand, the exit-status table, owned and in-place recordings, stop and remove.
local passed, failed = 0, 0
local function check(name, condition)
  if condition then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local function equal(name, got, want) check(name .. " (got " .. tostring(got) .. ")", got == want) end

local ROOT = "/repo/action_require_progress_proof/meditation"
local HELPER = ROOT .. "/picker/.build/FocusMeditationPicker.app/Contents/MacOS/FocusMeditationPicker"
local BUILD = ROOT .. "/picker/build.sh"
local SOURCE = ROOT .. "/picker/main.swift"

local tasks, timers, removed, rmdirs, files, mtimes, executes = {}, {}, {}, {}, {}, {}, {}
local mktempOutput, mktempOk, startFails = nil, true, false
local dirCount = 0

local function reset()
  tasks, timers, removed, rmdirs, executes = {}, {}, {}, {}, {}
  files = {}
  mtimes = { [BUILD] = 10, [SOURCE] = 10, [HELPER] = 20 }
  mktempOutput, mktempOk, startFails = nil, true, false
end

local fakeHs = {
  execute = function(command)
    executes[#executes + 1] = command
    if mktempOutput then return mktempOutput, mktempOk end
    dirCount = dirCount + 1
    return ("/var/folders/xx/T/focus-meditation.%d\n"):format(dirCount), mktempOk
  end,
  fs = {
    pathToAbsolute = function(path)
      assert(path == "action_require_progress_proof/meditation", "unexpected relative path " .. path)
      return ROOT
    end,
    attributes = function(path, key)
      if key == "modification" then return mtimes[path] end
      assert(key == nil)
      local size = files[path]
      if size then return { mode = "file", size = size } end
      return nil
    end,
    dir = function(path)
      local names = {}
      for file in pairs(files) do
        local name = file:sub(#path + 2)
        if file:sub(1, #path + 1) == path .. "/" and not name:find("/", 1, true) then names[#names + 1] = name end
      end
      table.sort(names)
      local entries = { ".", ".." }
      for _, name in ipairs(names) do entries[#entries + 1] = name end
      local index = 0
      return function() index = index + 1; return entries[index] end, nil
    end,
    rmdir = function(path) rmdirs[#rmdirs + 1] = path; return true end,
  },
  task = {
    new = function(executable, callback, args)
      assert(type(callback) == "function" and type(args) == "table", "hs.task.new(path, callback, args)")
      local task = { executable = executable, callback = callback, args = args, running = false, terminated = false }
      function task:start()
        if startFails then return nil end
        self.running = true
        return self
      end
      function task:isRunning() return self.running end
      function task:terminate() self.terminated = true; self.running = false end
      function task:finish(code, stdout, stderr) self.running = false; self.callback(code, stdout or "", stderr or "") end
      tasks[#tasks + 1] = task
      return task
    end,
  },
  timer = {
    doAfter = function(delay, callback)
      local timer = { delay = delay, callback = callback, stopped = false }
      function timer:stop() self.stopped = true end
      timers[#timers + 1] = timer
      return timer
    end,
  },
}

local fakeOs = setmetatable({
  remove = function(path) removed[#removed + 1] = path; files[path] = nil; return true end,
}, { __index = os })
local env = setmetatable({ hs = fakeHs, os = fakeOs }, { __index = _G })
local Picker = assert(loadfile("action_require_progress_proof/meditation/picker.lua", "t", env))()

local function recorder()
  local log = { calls = 0 }
  return log, function(recording, message)
    log.calls = log.calls + 1
    log.recording, log.message = recording, message
  end
end
local function contains(list, value)
  for _, item in ipairs(list) do if item == value then return true end end
  return false
end
local function lastDir() return ("/var/folders/xx/T/focus-meditation.%d"):format(dirCount) end

-- Arguments.
reset()
local h, m = Picker.start("camera", function() end)
check("an unknown source is refused", h == nil and type(m) == "string")
h, m = Picker.start("photos", nil)
check("a missing done is refused", h == nil and type(m) == "string")
equal("refusals run nothing", #tasks, 0)

-- A current helper is not rebuilt; Photos gets a private directory and an owned recording.
reset()
local log, done = recorder()
local handle = Picker.start("photos", done)
check("photos returns a handle", type(handle) == "table" and type(handle.stop) == "function")
equal("mktemp command", executes[1], "/usr/bin/mktemp -d -t focus-meditation")
equal("no build when current", #tasks, 1)
local dir = lastDir()
equal("runs the helper", tasks[1].executable, HELPER)
equal("photos argument", tasks[1].args[1], "photos")
equal("destination argument", tasks[1].args[2], dir)
equal("two arguments", #tasks[1].args, 2)
equal("no time limit on the picker itself", #timers, 0)
local path = dir .. "/IMG_0001.MOV"
files[path] = 5000
tasks[1]:finish(0, path .. "\n")
equal("done once", log.calls, 1)
local rec = log.recording
check("a recording", type(rec) == "table")
equal("recording path", rec.path, path)
equal("recording name", rec.name, "IMG_0001.MOV")
equal("recording source", rec.source, "photos")
equal("recording owned", rec.owned, true)
equal("recording dir", rec.dir, dir)
equal("no message", log.message, nil)
equal("the picked file is kept", #removed, 0)
equal("the directory is kept", #rmdirs, 0)

-- remove: an owned recording's file and directory go, once.
Picker.remove(rec)
check("remove deletes the file", contains(removed, path))
check("remove deletes the directory", contains(rmdirs, dir))
local removedCount, rmdirCount = #removed, #rmdirs
Picker.remove(rec)
equal("remove twice deletes nothing more", #removed, removedCount)
equal("remove twice removes no directory", #rmdirs, rmdirCount)
Picker.remove(nil)
Picker.remove({ path = "/Users/k/Movies/forged.mov", owned = true, dir = "/Users/k/Movies" })
equal("a forged owned table is never deleted", #removed, removedCount)
equal("a forged owned table removes no directory", #rmdirs, rmdirCount)

-- A file chosen in place: no directory, not owned, never deleted.
reset()
log, done = recorder()
Picker.start("file", done)
equal("file mode makes no directory", #executes, 0)
equal("file argument list", #tasks[1].args == 1 and tasks[1].args[1], "file")
files["/Users/k/Movies/sit.mov"] = 9
tasks[1]:finish(0, "/Users/k/Movies/sit.mov\n")
rec = log.recording
equal("in-place path", rec and rec.path, "/Users/k/Movies/sit.mov")
equal("in-place name", rec and rec.name, "sit.mov")
equal("in-place source", rec and rec.source, "file")
equal("in-place not owned", rec and rec.owned, false)
equal("in-place has no dir", rec and rec.dir, nil)
Picker.remove(rec)
Picker.remove(rec)
equal("an in-place file is never deleted", #removed, 0)
equal("an in-place pick removes no directory", #rmdirs, 0)

-- The exit-status table, message for message.
local cases = {
  { "photos", 2, nil, nil, "cancel" },
  { "photos", 5, nil, "Not enough free disk space to bring that video out of Photos." },
  { "photos", 1, nil, "Couldn’t open Photos. Try again." },
  { "photos", 7, nil, "Couldn’t open Photos. Try again." },
  { "photos", 15, nil, "Couldn’t open Photos. Try again." },
  { "file", 2, nil, nil, "cancel" },
  { "file", 1, nil, "Couldn’t open the file picker. Try again." },
  { "file", 5, nil, "Couldn’t open the file picker. Try again." },
  -- Exit 0 with a path that is not absolute, empty, missing, or outside the private directory.
  { "file", 0, "Movies/sit.mov\n", "Couldn’t open the file picker. Try again." },
  { "file", 0, "", "Couldn’t open the file picker. Try again." },
  { "file", 0, "/Users/k/empty.mov\n", "Couldn’t open the file picker. Try again.", "empty" },
  { "file", 0, "/Users/k/missing.mov\n", "Couldn’t open the file picker. Try again." },
  { "photos", 0, "relative.mov\n", "Couldn’t open Photos. Try again." },
  { "photos", 0, "/Users/k/Movies/outside.mov\n", "Couldn’t open Photos. Try again.", "outside" },
  { "photos", 0, "DIR/sub/deeper.mov\n", "Couldn’t open Photos. Try again.", "deeper" },
}
for index, case in ipairs(cases) do
  reset()
  local source, code, stdout, message, note = case[1], case[2], case[3], case[4], case[5]
  log, done = recorder()
  Picker.start(source, done)
  local d = source == "photos" and lastDir() or nil
  if stdout then stdout = stdout:gsub("^DIR", d or "") end
  if note == "empty" then files["/Users/k/empty.mov"] = 0 end
  if note == "outside" then files["/Users/k/Movies/outside.mov"] = 5 end
  if note == "deeper" then files[d .. "/sub/deeper.mov"] = 5 end
  if source == "photos" and code ~= 0 then files[d .. "/partial.mov"] = 3 end -- left behind by a failed move
  tasks[1]:finish(code, stdout or "")
  local label = ("case %d (%s exit %d)"):format(index, source, code)
  equal(label .. " calls done once", log.calls, 1)
  equal(label .. " gives no recording", log.recording, nil)
  equal(label .. " message", log.message, message)
  if d then
    check(label .. " removes its directory", contains(rmdirs, d))
    if code ~= 0 then check(label .. " empties its directory", contains(removed, d .. "/partial.mov")) end
  end
  check(label .. " never deletes a file outside the directory",
    not contains(removed, "/Users/k/Movies/outside.mov") and not contains(removed, "/Users/k/empty.mov"))
end

-- Building: when the helper is missing, and when it is older than main.swift or build.sh.
for _, setup in ipairs({
  { "missing", function() mtimes[HELPER] = nil end },
  { "older than main.swift", function() mtimes[SOURCE] = 30 end },
  { "older than build.sh", function() mtimes[BUILD] = 30 end },
}) do
  reset()
  setup[2]()
  log, done = recorder()
  Picker.start("file", done)
  equal("build when helper " .. setup[1], tasks[1].executable, "/bin/sh")
  equal("build script when helper " .. setup[1], tasks[1].args[1], BUILD)
  equal("build time limit when helper " .. setup[1], timers[1] and timers[1].delay, 90)
  mtimes[HELPER] = 40
  tasks[1]:finish(0, "")
  check("build timer stopped when helper " .. setup[1], timers[1].stopped)
  equal("helper runs after building when " .. setup[1], tasks[2] and tasks[2].executable, HELPER)
  equal("done not called yet when " .. setup[1], log.calls, 0)
end

-- A build that fails, one that exits 0 without producing the helper, and one that takes too long.
reset()
mtimes[HELPER] = nil
log, done = recorder()
Picker.start("photos", done)
local buildDir = lastDir()
tasks[1]:finish(1, "", "swiftc: error")
equal("failed build message", log.message, "Couldn’t prepare the picker. Try again.")
equal("failed build no recording", log.recording, nil)
equal("failed build runs no helper", #tasks, 1)
check("failed build removes the photos directory", contains(rmdirs, buildDir))

reset()
mtimes[HELPER] = nil
log, done = recorder()
Picker.start("file", done)
tasks[1]:finish(0, "")
equal("a build without a helper fails", log.message, "Couldn’t prepare the picker. Try again.")

reset()
mtimes[HELPER] = nil
log, done = recorder()
Picker.start("file", done)
timers[1].callback()
equal("slow build message", log.message, "Couldn’t prepare the picker. Try again.")
check("slow build is terminated", tasks[1].terminated)
tasks[1]:finish(15, "")
equal("a late build exit calls nothing more", log.calls, 1)

-- A helper that cannot start; a private directory that cannot be made.
reset()
startFails = true
log, done = recorder()
Picker.start("photos", done)
equal("start failure message", log.message, "Couldn’t open Photos. Try again.")
check("start failure removes the directory", contains(rmdirs, lastDir()))
reset()
mktempOk = false
log, done = recorder()
h, m = Picker.start("photos", done)
check("mktemp failure refuses to start", h == nil and m == "Couldn’t open Photos. Try again.")
equal("mktemp failure runs nothing", #tasks, 0)
equal("mktemp failure does not call done", log.calls, 0)

-- stop: terminates, silences done, clears the directory, also against a late pick.
reset()
log, done = recorder()
handle = Picker.start("photos", done)
local stopDir = lastDir()
handle.stop()
check("stop terminates the helper", tasks[1].terminated)
check("stop removes the directory", contains(rmdirs, stopDir))
local latePath = stopDir .. "/late.mov"
files[latePath] = 50
tasks[1]:finish(0, latePath .. "\n")
equal("stop silences done", log.calls, 0)
check("a file moved in after stop is removed", contains(removed, latePath))
handle.stop()
equal("stop twice is harmless", log.calls, 0)

reset()
mtimes[HELPER] = nil
log, done = recorder()
handle = Picker.start("file", done)
handle.stop()
check("stop during a build terminates it", tasks[1].terminated)
check("stop during a build stops its timer", timers[1].stopped)
mtimes[HELPER] = 40
tasks[1]:finish(0, "")
equal("stop during a build runs no helper", #tasks, 1)
equal("stop during a build silences done", log.calls, 0)

-- A done that raises: the owned recording is removed and the error goes on.
reset()
handle = Picker.start("photos", function() error("boom") end)
local raiseDir = lastDir()
files[raiseDir .. "/x.mov"] = 4
local ok = pcall(tasks[1].finish, tasks[1], 0, raiseDir .. "/x.mov\n")
check("an error in done propagates", not ok)
check("its owned recording is removed", contains(removed, raiseDir .. "/x.mov"))

print(("Meditation picker: %d checks passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
