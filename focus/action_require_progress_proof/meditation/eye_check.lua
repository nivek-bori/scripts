-- Runs the local eye check (verifier/verify.py, OpenCV on this Mac) on one recording, preparing it first if needed.
-- Reports progress as it goes and hands back the verifier's JSON verdict only when it is well formed.
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
if sourceDir:sub(1, 1) ~= "/" then sourceDir = assert(hs.fs.pathToAbsolute(sourceDir)) end

local EyeCheck = {}
local verifierDir = sourceDir .. "/verifier"
local readyMarker = verifierDir .. "/.venv/READY"
local python = verifierDir .. "/.venv/bin/python"
local script = verifierDir .. "/verify.py"
local setupScript = verifierDir .. "/setup.sh"
local setupSeconds = 5 * 60
local verifySeconds = 15 * 60

local messages = {
  setup = "The eye check could not be prepared. Check the internet connection and try again.",
  slow = "The eye check took too long. Try again.",
  broken = "The eye check could not run. Try again.",
}

local function clamp(value)
  if value ~= value then return 0 end -- NaN
  return math.max(0, math.min(1, value))
end

local function epochArgument(value)
  if math.type(value) == "integer" then return tostring(value) end
  if value == math.floor(value) and math.abs(value) < 2 ^ 53 then return ("%d"):format(value) end
  return ("%.3f"):format(value)
end

-- The verdict must be exactly what the contract promises, or it never counts.
local function wellFormed(result)
  if type(result) ~= "table" or type(result.verified) ~= "boolean" or type(result.summary) ~= "string"
      or type(result.problems) ~= "table" then return false end
  local count = 0
  for key in pairs(result.problems) do
    if math.type(key) ~= "integer" or key < 1 then return false end
    count = count + 1
  end
  for index = 1, count do
    local problem = result.problems[index]
    if type(problem) ~= "table" or type(problem.message) ~= "string" then return false end
  end
  return not (result.verified and count > 0)
end

function EyeCheck.start(path, options, onProgress, done)
  if type(path) ~= "string" or path:sub(1, 1) ~= "/" or path:find("%z") or type(options) ~= "table"
      or type(options.askedDay) ~= "string" or not options.askedDay:match("^%d%d%d%d%-%d%d%-%d%d$")
      or (options.usedUntil ~= nil and (type(options.usedUntil) ~= "number" or options.usedUntil ~= options.usedUntil))
      or type(onProgress) ~= "function" or type(done) ~= "function" then
    return nil, messages.broken
  end

  local handle = {}
  local closed, task, timer = false, nil, nil

  local function stopTimer()
    if timer then timer:stop() end
    timer = nil
  end

  local function complete(result, message)
    if closed then return end
    closed = true
    stopTimer()
    done(result, message)
  end

  local function progress(...)
    if not closed then onProgress(...) end
  end

  function handle.stop()
    if closed then return end
    closed = true
    stopTimer()
    if task and task:isRunning() then task:terminate() end
    task = nil
  end

  -- Runs one child with a time limit. `stream`, when given, receives each chunk of stdout and stderr.
  local function run(executable, args, timeout, slowMessage, failMessage, stream, callback)
    local child
    local function finished(code, stdout, stderr)
      if closed or task ~= child then return end
      task = nil
      stopTimer()
      callback(code, stdout, stderr)
    end
    local function streamed(_, stdout, stderr)
      if closed or task ~= child then return false end
      stream(stdout, stderr)
      return true
    end
    if stream then
      child = hs.task.new(executable, finished, streamed, args)
    else
      child = hs.task.new(executable, finished, args)
    end
    task = child
    if not child or not child:start() then
      task = nil
      return complete(nil, failMessage)
    end
    if not closed and task == child then
      timer = hs.timer.doAfter(timeout, function()
        if closed or task ~= child then return end
        task = nil
        if child:isRunning() then child:terminate() end
        complete(nil, slowMessage)
      end)
    end
  end

  local function verify()
    progress("verify", 0)
    if closed then return end
    local args = { script, path, "--asked-day", options.askedDay }
    if options.usedUntil ~= nil then
      args[#args + 1] = "--used-until"
      args[#args + 1] = epochArgument(options.usedUntil)
    end
    args[#args + 1] = "--progress"

    local out, pendingErr = {}, ""
    local function readProgress(chunk)
      pendingErr = pendingErr .. chunk
      while true do
        local line, rest = pendingErr:match("^([^\n]*)\n(.*)$")
        if not line then break end
        pendingErr = rest
        local number = line:match("^%s*PROGRESS%s+([%d%.eE%+%-]+)%s*$")
        local fraction = number and tonumber(number)
        if fraction then progress("verify", clamp(fraction)) end
        if closed then return end
      end
      if #pendingErr > 4096 then pendingErr = pendingErr:sub(-4096) end -- a line that never ends
    end

    run(python, args, verifySeconds, messages.slow, messages.broken, function(stdout, stderr)
      if type(stdout) == "string" and stdout ~= "" then out[#out + 1] = stdout end
      if type(stderr) == "string" and stderr ~= "" then readProgress(stderr) end
    end, function(code, stdout)
      if type(stdout) == "string" and stdout ~= "" then out[#out + 1] = stdout end
      if code ~= 0 then return complete(nil, messages.broken) end
      local text = table.concat(out):match("^%s*(.-)%s*$")
      if text == "" or text:find("\n", 1, true) then return complete(nil, messages.broken) end
      local ok, result = pcall(hs.json.decode, text)
      if not ok or not wellFormed(result) then return complete(nil, messages.broken) end
      complete(result, nil)
    end)
  end

  if hs.fs.attributes(readyMarker) then
    verify()
  else
    progress("setup")
    if not closed then
      run("/bin/sh", { setupScript }, setupSeconds, messages.setup, messages.setup, nil, function(code)
        if code ~= 0 or not hs.fs.attributes(readyMarker) then return complete(nil, messages.setup) end
        verify()
      end)
    end
  end
  return handle
end

return EyeCheck
