-- Media capture with fake Hammerspoon services: screenshot, camera photo and video, screen recording, upload.
-- Run from the repository root with Lua 5.4. No macOS capture tools are launched.
local root = assert(os.getenv("PWD"))
local scratch = assert(os.getenv("FOCUS_MEDIA_TEST_DIR"), "Set FOCUS_MEDIA_TEST_DIR to a scratch directory")
local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end
local function write(path, contents)
  local file = assert(io.open(path, "wb"))
  assert(file:write(contents))
  assert(file:close())
end
local function read(path)
  local file = io.open(path, "rb")
  if not file then return end
  local contents = file:read("a")
  file:close()
  return contents
end
local function equal(actual, expected)
  assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

local tasks, directories, timers = {}, {}, {}
local screenPermission = true
local sampleOutput = { duration = 601.5, count = 3 }
local nativeBuilt = true
hs = {
  execute = function(command)
    equal(command, "/usr/bin/mktemp -d -t focus-proof")
    local pipe = assert(io.popen("/usr/bin/mktemp -d " .. quote(scratch .. "/media.XXXXXX")))
    local output = pipe:read("a")
    assert(pipe:close())
    directories[#directories + 1] = output:match("^(.*)\n$")
    return output, true
  end,
  fs = {
    attributes = function(path, key)
      if key == "modification" then
        if path:match("Contents/MacOS") then return nativeBuilt and 2 or nil end
        return 1
      end
      local contents = read(path)
      if contents then return { mode = "file", size = #contents } end
    end,
    rmdir = function(path)
      if os.rename(path, path) then return os.execute("/bin/rmdir " .. quote(path)) end
    end,
  },
  image = {
    imageFromPath = function(path)
      if read(path) ~= "\0original image" then return nil end
      return {
        size = function() return { w = 7, h = 7 } end,
        saveToFile = function(_, destination)
          write(destination, "\0normalized image")
          return true
        end,
      }
    end,
  },
  json = {
    decode = function(stdout)
      equal(stdout, "video metadata")
      return sampleOutput
    end,
  },
  screenRecordingState = function() return screenPermission end,
  screen = {
    mainScreen = function() return { id = function() return 42 end } end,
    primaryScreen = function() error("the main screen is used when there is one") end,
  },
  task = {
    new = function(executable, callback, args)
      local task = { executable = executable, args = args }
      function task:start() self.running = true; return self end
      function task:isRunning() return self.running end
      function task:terminate() self.running = false; self.terminated = true end
      function task:complete(code, stdout, stderr)
        self.running = false
        callback(code, stdout, stderr)
      end
      tasks[#tasks + 1] = task
      return task
    end,
  },
  timer = {
    doAfter = function(timeout, callback)
      local timer = {
        timeout = timeout,
        stop = function(self) self.stopped = true end,
        fire = callback,
      }
      timers[#timers + 1] = timer
      return timer
    end,
  },
}

local media = dofile(root .. "/action_require_progress_proof/media.lua")
local calls = {}
local function start(kind)
  calls = {}
  return media.start(kind, function(evidence, message)
    calls[#calls + 1] = { evidence = evidence, message = message }
  end)
end
local function expectOnce()
  equal(#calls, 1)
  return calls[1].evidence, calls[1].message
end
local function lastTask(arg)
  local task = assert(tasks[#tasks])
  if arg then equal(task.args[1], arg) end
  return task
end

screenPermission = false
local unavailable, permission = start("screenshot")
equal(unavailable, nil)
assert(permission:find("Screen Recording"))
equal(#calls, 0)
screenPermission = true
assert(start("screenshot"))
local screenshot = lastTask("-i")
equal(screenshot.executable, "/usr/sbin/screencapture")
local screenshotPath = screenshot.args[#screenshot.args]
write(screenshotPath, "\0original image")
screenshot:complete(0)
local evidence = assert(expectOnce())
equal(evidence.name, "Screenshot.png")
equal(evidence.text, nil)
equal(read(screenshotPath), nil)
local derived = evidence.imagePaths[1]
equal(read(derived), "\0normalized image")
media.remove({ imagePaths = { derived } })
equal(read(derived), "\0normalized image")
media.remove(evidence)
media.remove(evidence)
equal(read(derived), nil)

assert(start("screenshot"))
lastTask("-i"):complete(1, "", "")
local noEvidence, message = expectOnce()
equal(noEvidence, nil)
equal(message, nil)

-- The local camera app may be absent on deployments using only the
-- native media helper. Missing it must not break the other evidence sources.
local photo = start("photo")
if not loadfile(root .. "/action_require_progress_proof/photo_camera/camera_capture.lua") then
  local missing, failure = expectOnce()
  assert(not photo and not missing and failure:find("unavailable"))
else
  -- A photo: the camera gets a photo path and a video path, and the photo is used as before.
  assert(photo)
  local camera = lastTask()
  if camera.executable == "/bin/sh" then camera:complete(0); camera = lastTask() end
  assert(camera.executable:find("FocusProofCamera", 1, true))
  equal(#camera.args, 2)
  local photoPath, moviePath = camera.args[1], camera.args[2]
  equal(moviePath, photoPath .. ".mov")
  write(photoPath, "\0original image")
  camera:complete(0)
  evidence = assert(expectOnce())
  equal(evidence.name, "Photo.png")
  equal(read(photoPath), nil)
  equal(read(moviePath), nil)
  equal(read(evidence.imagePaths[1]), "\0normalized image")
  media.remove(evidence)
  photo.stop()

  -- A video from the same tile: moved into the workspace before the callback returns, then sampled.
  photo = assert(start("photo"))
  camera = lastTask()
  if camera.executable == "/bin/sh" then camera:complete(0); camera = lastTask() end
  photoPath, moviePath = camera.args[1], camera.args[2]
  write(moviePath, "synthetic camera movie")
  camera:complete(0)
  equal(#calls, 0)
  equal(read(photoPath), nil)
  equal(read(moviePath), nil)
  local cameraSampler = lastTask("sample")
  directory = cameraSampler.args[3]
  equal(cameraSampler.args[2], directory .. "/recording.mov")
  equal(read(directory .. "/recording.mov"), "synthetic camera movie")
  for index = 1, sampleOutput.count do write(directory .. "/frame-" .. index .. ".png", "frame " .. index) end
  cameraSampler:complete(0, "video metadata")
  evidence = assert(expectOnce())
  equal(evidence.name, "Camera video.mov")
  equal(#evidence.imagePaths, 3)
  equal(read(directory .. "/recording.mov"), nil)
  media.remove(evidence)
  photo.stop()

  -- Closing the camera writes neither file: nothing is attached, and nothing is left behind.
  assert(start("photo"))
  camera = lastTask()
  if camera.executable == "/bin/sh" then camera:complete(0); camera = lastTask() end
  photoPath, moviePath = camera.args[1], camera.args[2]
  camera:complete(0)
  local none, said = expectOnce()
  assert(none == nil and said == nil)
  equal(read(photoPath), nil)
  equal(read(moviePath), nil)

  -- Stopping the capture while the camera is open removes both paths.
  photo = assert(start("photo"))
  camera = lastTask()
  if camera.executable == "/bin/sh" then camera:complete(0); camera = lastTask() end
  photoPath, moviePath = camera.args[1], camera.args[2]
  write(moviePath, "partial camera movie")
  photo.stop()
  assert(camera.terminated)
  equal(read(photoPath), nil)
  equal(read(moviePath), nil)
  camera:complete(0)
  equal(#calls, 0)
end

nativeBuilt = false
local building = assert(start("upload"))
local builder = lastTask()
equal(builder.executable, "/bin/sh")
building.stop()
builder:complete(0)
equal(#calls, 0)
nativeBuilt = true

assert(start("upload"))
lastTask("pick"):complete(2)
noEvidence, message = expectOnce()
equal(noEvidence, nil)
equal(message, nil)

local originalText = scratch .. "/original.txt"
write(originalText, "Synthetic proof notes.")
assert(start("upload"))
lastTask("pick"):complete(0, originalText)
evidence = assert(expectOnce())
equal(evidence.text, "Synthetic proof notes.")
equal(evidence.name, "original.txt")
media.remove(evidence)
equal(read(originalText), "Synthetic proof notes.")

local invalidPath = scratch .. "/unsupported"
write(invalidPath, "\0unsupported")
assert(start("upload"))
lastTask("pick"):complete(0, invalidPath)
noEvidence, message = expectOnce()
equal(noEvidence, nil)
assert(message:find("readable image"))

local originalMovie = scratch .. "/original.MP4"
write(originalMovie, "synthetic movie placeholder for mocked helper")
assert(start("upload"))
lastTask("pick"):complete(0, originalMovie)
local sampler = lastTask("sample")
equal(sampler.args[2], originalMovie)
local directory = sampler.args[3]
for index = 1, sampleOutput.count do write(directory .. "/frame-" .. index .. ".png", "frame " .. index) end
sampler:complete(0, "video metadata")
evidence = assert(expectOnce())
equal(evidence.duration, 601.5)
equal(#evidence.imagePaths, 3)
equal(evidence.name, "original.MP4")
media.remove(evidence)
equal(read(originalMovie), "synthetic movie placeholder for mocked helper")

assert(start("upload"))
lastTask("pick"):complete(0, originalMovie)
sampler = lastTask("sample")
timers[#timers]:fire()
assert(sampler.terminated)
noEvidence, message = expectOnce()
equal(noEvidence, nil)
assert(message:find("shorter video"))
sampler:complete(0, "video metadata")
equal(#calls, 1)

-- Screen recording needs Screen Recording permission, like the screenshot.
screenPermission = false
unavailable, permission = start("record")
equal(unavailable, nil)
equal(permission, "Allow Screen Recording for Hammerspoon in System Settings, then try again.")
equal(#calls, 0)
screenPermission = true

-- Stop: the finish marker, then the movie is sampled as a screen recording.
local record = assert(start("record"))
local recorder = lastTask("record-screen")
equal(#recorder.args, 3)
directory = recorder.args[2]
equal(recorder.args[3], "42")
equal(timers[#timers].timeout, 15 * 60 + 45)
equal(record.finish(), true)
equal(record.finish(), true)
equal(read(directory .. "/finish"), "")
write(directory .. "/recording.mov", "synthetic recorded movie")
recorder:complete(0)
sampler = lastTask("sample")
equal(sampler.args[2], directory .. "/recording.mov")
for index = 1, sampleOutput.count do write(directory .. "/frame-" .. index .. ".png", "frame " .. index) end
sampler:complete(0, "video metadata")
evidence = assert(expectOnce())
equal(evidence.name, "Screen recording.mov")
equal(read(directory .. "/recording.mov"), nil)
equal(read(directory .. "/finish"), nil)
media.remove(evidence)

-- A limit stop (exit 0 without finish) keeps the video too.
assert(start("record"))
recorder = lastTask("record-screen")
directory = recorder.args[2]
write(directory .. "/recording.mov", "fifteen minutes of screen")
recorder:complete(0)
sampler = lastTask("sample")
for index = 1, sampleOutput.count do write(directory .. "/frame-" .. index .. ".png", "frame " .. index) end
sampler:complete(0, "video metadata")
evidence = assert(expectOnce())
equal(evidence.name, "Screen recording.mov")
equal(read(directory .. "/recording.mov"), nil)
media.remove(evidence)

-- Stop while recording terminates the helper and deletes the movie.
record = assert(start("record"))
recorder = lastTask("record-screen")
directory = recorder.args[2]
write(directory .. "/recording.mov", "unfinished movie")
record.stop()
assert(recorder.terminated)
recorder:complete(7)
equal(#calls, 0)
equal(read(directory .. "/recording.mov"), nil)
equal(record.finish(), nil)

-- Each failure says what happened; none leaves a movie.
local failures = {
  [3] = "Allow Screen Recording for Hammerspoon in System Settings, then try again.",
  [4] = "There is no screen to record. Try again.",
  [5] = "The screen recording stopped unexpectedly. Try again.",
  [7] = "Couldn’t record the screen. Try again or attach a file.",
  [1] = "Couldn’t record the screen. Try again or attach a file.",
}
for code, expected in pairs(failures) do
  assert(start("record"))
  recorder = lastTask("record-screen")
  directory = recorder.args[2]
  write(directory .. "/recording.mov", "half a movie")
  recorder:complete(code)
  noEvidence, message = expectOnce()
  equal(noEvidence, nil)
  equal(message, expected)
  equal(read(directory .. "/recording.mov"), nil)
end

-- Exit 0 with no readable movie is a failure, not an empty attachment.
assert(start("record"))
lastTask("record-screen"):complete(0)
noEvidence, message = expectOnce()
equal(noEvidence, nil)
equal(message, "Couldn’t record the screen. Try again or attach a file.")

local copiedURL, copiedImage
hs.pasteboard = {
  readURL = function() return copiedURL end,
  readImage = function() return copiedImage end,
}
screenPermission = false

copiedImage = { saveToFile = function(_, destination) write(destination, "\0original image"); return true end }
assert(start("paste"))
evidence = assert(expectOnce())
equal(evidence.name, "Screenshot.png")
equal(read(evidence.imagePaths[1]), "\0normalized image")
media.remove(evidence)

local copiedPicture = scratch .. "/copied.png"
write(copiedPicture, "\0original image")
copiedURL = { url = "file://" .. copiedPicture, filePath = copiedPicture }
assert(start("paste"))
evidence = assert(expectOnce())
equal(evidence.name, "copied.png")
media.remove(evidence)
equal(read(copiedPicture), "\0original image")

nativeBuilt = false
copiedURL = { filePath = originalMovie }
assert(start("paste"))
lastTask():complete(0)
sampler = lastTask("sample")
equal(sampler.args[2], originalMovie)
directory = sampler.args[3]
for index = 1, sampleOutput.count do write(directory .. "/frame-" .. index .. ".png", "frame " .. index) end
sampler:complete(0, "video metadata")
evidence = assert(expectOnce())
equal(evidence.name, "original.MP4")
media.remove(evidence)
equal(read(originalMovie), "synthetic movie placeholder for mocked helper")
nativeBuilt = true

copiedURL, copiedImage = { url = "https://example.com" }, nil
assert(start("paste"))
noEvidence, message = expectOnce()
equal(noEvidence, nil)
equal(message, "Copy a screenshot first, then press Cmd+V.")
screenPermission = true
os.remove(copiedPicture)

for _, path in ipairs(directories) do
  assert(not os.rename(path, path), "leaked workspace " .. path)
end
for _, path in ipairs({ originalText, invalidPath, originalMovie }) do os.remove(path) end
print("media: lifecycle, camera photo and video, screen recording, private derivatives, cancellation, and original preservation passed")
