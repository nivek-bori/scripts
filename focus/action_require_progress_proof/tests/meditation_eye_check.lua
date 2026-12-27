-- Tests for eye_check.lua with fake hs.task, hs.fs, hs.json and hs.timer: no Python or OpenCV runs.
-- Covers setup only when needed, the argument list, streamed progress and stdout, malformed verdicts, limits, stop.
local passed, failed = 0, 0
local function check(name, condition)
  if condition then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local function equal(name, got, want) check(name .. " (got " .. tostring(got) .. ")", got == want) end

local ROOT = "/repo/action_require_progress_proof/meditation"
local READY = ROOT .. "/verifier/.venv/READY"
local PYTHON = ROOT .. "/verifier/.venv/bin/python"
local SCRIPT = ROOT .. "/verifier/verify.py"
local SETUP = ROOT .. "/verifier/setup.sh"
local VIDEO = "/private/var/folders/xx/T/focus-meditation.1/IMG_0001.MOV"
local BROKEN = "The eye check could not run. Try again."
local SLOW = "The eye check took too long. Try again."
local PREPARE = "The eye check could not be prepared. Check the internet connection and try again."

local tasks, timers, exists, decoded, startFails

-- The fake decoder knows a fixed set of documents; anything else raises, as hs.json.decode does.
local documents = {
  ['{"verified":false}'] = { verified = false, summary = "Video of 12:00.", problems = { { code = "too_short", message = "Too short." } } },
  ['{"verified":true}'] = { verified = true, summary = "Video of 21:00.", problems = {} },
  ['{"string":true}'] = { verified = "true", summary = "x", problems = {} },
  ['{"nosummary":true}'] = { verified = true, problems = {} },
  ['{"noproblems":true}'] = { verified = true, summary = "x" },
  ['{"keyed":true}'] = { verified = false, summary = "x", problems = { first = { message = "m" } } },
  ['{"nomessage":true}'] = { verified = false, summary = "x", problems = { { code = "eyes_open" } } },
  ['{"contradiction":true}'] = { verified = true, summary = "x", problems = { { code = "eyes_open", message = "Open." } } },
  ['{"number":true}'] = 42,
}

local function reset()
  tasks, timers, decoded, startFails = {}, {}, {}, false
  exists = { [READY] = true }
end

local fakeHs = {
  fs = {
    pathToAbsolute = function(path)
      assert(path == "action_require_progress_proof/meditation")
      return ROOT
    end,
    attributes = function(path) if exists[path] then return { mode = "file", size = 1 } end end,
  },
  json = {
    decode = function(text)
      decoded[#decoded + 1] = text
      local value = documents[text]
      if value == nil then error("not JSON: " .. text) end
      return value
    end,
  },
  task = {
    new = function(executable, callback, third, fourth)
      local stream, args = nil, third
      if type(third) == "function" then stream, args = third, fourth end
      assert(type(callback) == "function" and type(args) == "table", "hs.task.new(path, callback, [stream,] args)")
      local task = { executable = executable, callback = callback, stream = stream, args = args, running = false }
      function task:start()
        if startFails then return nil end
        self.running = true
        return self
      end
      function task:isRunning() return self.running end
      function task:terminate() self.terminated = true; self.running = false end
      function task:send(stdout, stderr) return self.stream(self, stdout or "", stderr or "") end
      function task:finish(code, stdout, stderr) self.running = false; self.callback(code, stdout or "", stderr or "") end
      tasks[#tasks + 1] = task
      return task
    end,
  },
  timer = {
    doAfter = function(delay, callback)
      local timer = { delay = delay, callback = callback }
      function timer:stop() self.stopped = true end
      timers[#timers + 1] = timer
      return timer
    end,
  },
}
local env = setmetatable({ hs = fakeHs }, { __index = _G })
local EyeCheck = assert(loadfile("action_require_progress_proof/meditation/eye_check.lua", "t", env))()

local function run(options)
  local log = { progress = {}, calls = 0 }
  local handle, message = EyeCheck.start(options and options.path or VIDEO,
    options and options.options or { askedDay = "2026-12-15" },
    function(phase, fraction) log.progress[#log.progress + 1] = { phase, fraction } end,
    function(result, err) log.calls = log.calls + 1; log.result, log.message = result, err end)
  return log, handle, message
end
local function joined(list) return table.concat(list, " ") end

-- Refused inputs never start anything.
reset()
for label, options in pairs({
  ["a relative path"] = { path = "IMG.MOV" },
  ["a missing day"] = { options = {} },
  ["a malformed day"] = { options = { askedDay = "15/12/2026" } },
  ["a string usedUntil"] = { options = { askedDay = "2026-12-15", usedUntil = "1797375081" } },
}) do
  local log, handle, message = run(options)
  check(label .. " is refused", handle == nil and message == BROKEN and log.calls == 0)
end
equal("refusals run nothing", #tasks, 0)

-- READY present: no setup; the argument list as a list, never a shell string.
reset()
local log, handle = run()
check("a handle", type(handle) == "table" and type(handle.stop) == "function")
equal("one task", #tasks, 1)
equal("runs the private Python", tasks[1].executable, PYTHON)
equal("argument list without usedUntil", joined(tasks[1].args), SCRIPT .. " " .. VIDEO .. " --asked-day 2026-12-15 --progress")
equal("five arguments", #tasks[1].args, 5)
check("streams", type(tasks[1].stream) == "function")
equal("first progress is verify 0", log.progress[1] and log.progress[1][1] .. ":" .. tostring(log.progress[1][2]), "verify:0")
equal("no setup phase", #log.progress, 1)
equal("15-minute limit", timers[1] and timers[1].delay, 900)

for value, text in pairs({ [1797375081] = "1797375081", [1797375081.0] = "1797375081", [1797375081.25] = "1797375081.250" }) do
  reset()
  run({ options = { askedDay = "2026-12-15", usedUntil = value } })
  equal("usedUntil " .. text, joined(tasks[1].args),
    SCRIPT .. " " .. VIDEO .. " --asked-day 2026-12-15 --used-until " .. text .. " --progress")
end
reset()
run({ path = "/Users/k/Movies/My sit; rm -rf ~.mov" })
equal("a path with shell characters is one argument", tasks[1].args[2], "/Users/k/Movies/My sit; rm -rf ~.mov")

-- Progress from streamed stderr: split lines, noise ignored, values clamped.
reset()
log = run()
local t = tasks[1]
equal("stream keeps going", t:send("", "PROGRESS 0.1"), true)
t:send("", "0\nPROG")
t:send("", "RESS 0.50\nwarning: something\nPROGRESS 1.70\nPROGRESS -0.2\nPROGRESS nan-ish\n")
local seen = {}
for i = 2, #log.progress do seen[#seen + 1] = log.progress[i][1] .. ":" .. tostring(log.progress[i][2]) end
equal("parsed progress", table.concat(seen, ","), "verify:0.1,verify:0.5,verify:1,verify:0")
-- stdout arrives in pieces through the stream, the rest in the final callback.
t:send('{"verif', "")
t:send("", "PROGRESS 1.00\n")
t:finish(0, 'ied":true}\n', "")
equal("streamed and final stdout are joined", decoded[1], '{"verified":true}')
equal("done once", log.calls, 1)
equal("a verified result", log.result and log.result.verified, true)
equal("no message", log.message, nil)
check("the time limit is stopped", timers[1].stopped)

-- stdout only in the final callback.
reset()
log = run()
tasks[1]:finish(0, '{"verified":false}\n', "PROGRESS 1.00\n")
equal("final-only stdout", decoded[1], '{"verified":false}')
equal("a failing verdict is passed on", log.result and log.result.verified, false)
equal("its problems are passed on", log.result and log.result.problems[1].message, "Too short.")

-- Malformed results and other exits: the "could not run" message, never a result.
local bad = {
  { 0, "not json" }, { 0, "" }, { 0, '{"number":true}' }, { 0, '{"string":true}' }, { 0, '{"nosummary":true}' },
  { 0, '{"noproblems":true}' }, { 0, '{"keyed":true}' }, { 0, '{"nomessage":true}' },
  { 0, '{"contradiction":true}' }, { 0, '{"verified":true}\n{"verified":true}' },
  { 1, '{"verified":true}' }, { 2, '{"verified":true}' }, { 3, "" }, { 15, '{"verified":true}' },
}
for index, case in ipairs(bad) do
  reset()
  log = run()
  tasks[1]:finish(case[1], case[2], "")
  local label = ("bad case %d (exit %d)"):format(index, case[1])
  equal(label .. " calls done once", log.calls, 1)
  equal(label .. " gives no result", log.result, nil)
  equal(label .. " message", log.message, BROKEN)
end

-- A child that cannot start.
reset()
startFails = true
log = run()
equal("start failure message", log.message, BROKEN)
equal("start failure no result", log.result, nil)

-- The 15-minute limit.
reset()
log = run()
timers[1].callback()
equal("slow check message", log.message, SLOW)
check("slow check terminated", tasks[1].terminated)
equal("stream ends after the limit", tasks[1]:send("", "PROGRESS 0.9\n"), false)
tasks[1]:finish(0, '{"verified":true}')
equal("a late exit calls nothing more", log.calls, 1)
equal("no late progress", #log.progress, 1)

-- READY missing: setup first, with its own 5-minute limit.
reset()
exists[READY] = nil
log = run()
equal("setup phase first", log.progress[1] and log.progress[1][1], "setup")
equal("setup has no fraction", log.progress[1] and log.progress[1][2], nil)
equal("runs setup.sh", tasks[1].executable, "/bin/sh")
equal("setup argument", joined(tasks[1].args), SETUP)
check("setup does not stream", tasks[1].stream == nil)
equal("5-minute limit", timers[1].delay, 300)
exists[READY] = true
tasks[1]:finish(0, "READY\n", "")
check("setup timer stopped", timers[1].stopped)
equal("then the check", tasks[2] and tasks[2].executable, PYTHON)
equal("then verify 0", log.progress[2] and log.progress[2][1] .. ":" .. tostring(log.progress[2][2]), "verify:0")
tasks[2]:finish(0, '{"verified":true}')
equal("after setup the verdict arrives", log.result and log.result.verified, true)

for _, case in ipairs({ { 1, false, "setup fails" }, { 0, false, "setup exits 0 without READY" } }) do
  reset()
  exists[READY] = nil
  log = run()
  tasks[1]:finish(case[1], "", "pip: no network")
  equal(case[3] .. " message", log.message, PREPARE)
  equal(case[3] .. " runs no check", #tasks, 1)
end
reset()
exists[READY] = nil
log = run()
timers[1].callback()
equal("slow setup message", log.message, PREPARE)
check("slow setup terminated", tasks[1].terminated)

-- stop: everything goes quiet, whatever is running.
reset()
log, handle = run()
tasks[1]:send("", "PROGRESS 0.2\n")
local before = #log.progress
handle.stop()
check("stop terminates", tasks[1].terminated)
check("stop stops the limit", timers[1].stopped)
equal("stream refused after stop", tasks[1]:send("", "PROGRESS 0.4\n"), false)
tasks[1]:finish(0, '{"verified":true}')
equal("stop silences done", log.calls, 0)
equal("stop silences progress", #log.progress, before)
handle.stop()

reset()
exists[READY] = nil
log, handle = run()
handle.stop()
check("stop during setup terminates it", tasks[1].terminated)
exists[READY] = true
tasks[1]:finish(0, "READY\n")
equal("stop during setup starts no check", #tasks, 1)
equal("stop during setup silences done", log.calls, 0)

-- A progress callback that stops the check stops it at once.
reset()
local stopping
stopping = EyeCheck.start(VIDEO, { askedDay = "2026-12-15" }, function(_, fraction)
  if fraction and fraction > 0.3 then stopping.stop() end
end, function() error("done after stop") end)
tasks[1]:send("", "PROGRESS 0.5\nPROGRESS 0.6\n")
check("stopping from progress terminates", tasks[1].terminated)

print(("Meditation eye check: %d checks passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
