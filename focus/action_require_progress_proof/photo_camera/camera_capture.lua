-- Runs the Camera helper (Photo / Video switch) and hands back whichever file it wrote: receive(path, message, kind),
-- kind "photo" or "video". Both private paths are deleted right after receive returns, and by capture.stop().
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
local buildScript = sourceDir .. "/build_camera.sh"
local sourceFile = sourceDir .. "/camera.m"
local executable = sourceDir .. "/.build/FocusProofCamera.app/Contents/MacOS/FocusProofCamera"

return function(receive)
  local output = os.tmpname()
  local movie = output .. ".mov"
  local capture = {}
  local task
  local stopped = false

  function capture.stop()
    stopped = true
    if task and task:isRunning() then task:terminate() end
    os.remove(output)
    os.remove(movie)
  end

  local function finish(path, message, kind)
    if stopped then return end
    task = nil
    local ok, err = pcall(receive, path, message, kind)
    capture.stop()
    if not ok then error(err) end
  end

  local function startCamera()
    task = hs.task.new(executable, function(code)
      if stopped then
        os.remove(output)
        os.remove(movie)
        return
      end
      if code ~= 0 then return finish(nil, "Camera capture couldn’t start. Try attaching a file instead.") end
      local function written(path)
        local info = hs.fs.attributes(path)
        return info and info.size > 0
      end
      if written(output) then return finish(output, nil, "photo") end
      if written(movie) then return finish(movie, nil, "video") end
      finish(nil)
    end, { output, movie })
    return task and task:start()
  end

  local built = hs.fs.attributes(executable, "modification")
  local changed = math.max(hs.fs.attributes(buildScript, "modification") or 0,
    hs.fs.attributes(sourceFile, "modification") or 0)
  if built and built >= changed then
    if startCamera() then return capture end
  else
    task = hs.task.new("/bin/sh", function(code)
      if stopped then return end
      if code ~= 0 or not startCamera() then
        finish(nil, "Couldn’t prepare the Mac camera. Try attaching a file instead.")
      end
    end, { buildScript })
    if task and task:start() then return capture end
  end
  capture.stop()
  return nil, "Couldn’t open the Mac camera."
end
