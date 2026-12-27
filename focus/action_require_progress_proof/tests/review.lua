-- Review tests with a fake codex task; no real codex is run.
package.path = "./?.lua;" .. package.path

local function equal(actual, expected, label)
  assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local tasks, timers = {}, {}
local nextTaskBehavior
local function protocol(text) return "event:" .. text .. "\nturn-completed\n" end
hs = {
  json = {
    encode = function(value)
      local function encode(v)
        if type(v) == "string" then return '"' .. v:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"' end
        if type(v) == "boolean" then return tostring(v) end
        if type(v) == "number" then return tostring(v) end
        if type(v) == "table" then
          local parts = {}
          for k, item in pairs(v) do parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(item) end
          return "{" .. table.concat(parts, ",") .. "}"
        end
        return "null"
      end
      return encode(value)
    end,
    decode = function(value)
      if value == "turn-completed" then return { type = "turn.completed" } end
      if value:sub(1, 6) == "event:" then
        return { type = "item.completed", item = { type = "agent_message", text = value:sub(7) } }
      end
      if value == '{"verified":true,"feedback":"checked"}' then return { verified = true, feedback = "checked" } end
      if value == '{"verified":false,"feedback":"needs work"}' then return { verified = false, feedback = "needs work" } end
      if value == '{"verified":true,"feedback":"checked","extra":1}' then return { verified = true, feedback = "checked", extra = 1 } end
      error("bad json")
    end,
  },
  fs = { pathToAbsolute = function(path) return path end, attributes = function() return { mode = "file" } end, temporaryDirectory = function() return "/tmp" end },
  timer = { doAfter = function(seconds, callback)
    local timer = { seconds = seconds, callback = callback, stopped = false }
    function timer:stop() self.stopped = true end
    timers[#timers + 1] = timer
    return timer
  end },
  task = { new = function(executable, callback, stream, args)
    local task = { executable = executable, stream = stream, exitCallback = callback, args = args, running = false, terminated = false }
    task.callback = function(code, stdout) callback(code, protocol(stdout or "")) end
    function task:setInput(input) self.input = input end
    function task:start()
      if nextTaskBehavior == "start-fail" then return false end
      self.running = true
      if nextTaskBehavior == "sync" then self.running = false; self.callback(0, '{"verified":true,"feedback":"checked"}') end
      return true
    end
    function task:isRunning() return self.running end
    function task:terminate() self.terminated = true; self.running = false end
    tasks[#tasks + 1] = task
    return task
  end },
}

local review = dofile("action_require_progress_proof/review.lua")
local canonical = assert(review.normalize({ activity = "work", task = "  Finish report  ", step = "  Add summary " }))
equal(canonical.task, "Finish report", "trimmed task")
equal(canonical.step, "Add summary", "trimmed step")
local canonicalKeys = {}
for key in pairs(canonical) do canonicalKeys[key] = true end
equal(canonicalKeys.activity, true, "canonical has activity")
equal(canonicalKeys.task, true, "canonical has task")
equal(canonicalKeys.step, true, "canonical has step")
equal((function() local n = 0; for _ in pairs(canonicalKeys) do n = n + 1 end; return n end)(), 3, "canonical contains only permitted fields")

local category = assert(review.normalize({ activity = "go" }))
equal(category.activity, "go", "Go category accepted")
for _, bad in ipairs({
  {}, { activity = "game" }, { activity = "meditation" }, { activity = "meditation", summary = "extra" },
  { activity = "read", summary = " " }, { activity = "journal", summary = "bad\0text" },
  { activity = "learn", summary = string.char(0xC3, 0x28) },
  { activity = "work", task = string.rep("x", 8193), step = "step" },
}) do
  local value = review.normalize(bad)
  equal(value, nil, "invalid answers rejected")
end

-- Evidence is a non-empty list of attachments; nil, empty, sparse or oversized lists are refused.
local NOTE = { name = "note.txt", text = "Linked ideas and examples." }
for label, bad in pairs({
  ["empty evidence"] = {}, ["a bare attachment"] = NOTE,
  ["a sparse list"] = { [2] = NOTE }, ["a non-table"] = "note",
}) do
  equal(review.start({ activity = "go" }, bad, function() end), nil, label .. " refused")
end
equal(review.start({ activity = "go" }, nil, function() end), nil, "nil evidence refused")
local rejected, rejectedMessage = review.start({ activity = "go" }, { { name = "a", imagePaths = { "/a" }, duration = 0 / 0 } }, function() end)
equal(rejected, nil, "NaN duration rejected")
assert(rejectedMessage)
rejected = review.start({ activity = "go" }, { { name = "a", imagePaths = { [2] = "/b" } } }, function() end)
equal(rejected, nil, "sparse image list rejected")
local six = {}
for i = 1, 6 do six[i] = { name = "n" .. i, text = "t" } end
local tasksBefore = #tasks
equal(review.start({ activity = "go" }, six, function() end), nil, "six attachments refused")
local frames = function(n, prefix)
  local list = {}
  for i = 1, n do list[i] = "/private/" .. prefix .. "-" .. i .. ".png" end
  return list
end
equal(review.start({ activity = "go" }, { { name = "a", imagePaths = frames(12, "a") }, { name = "b", imagePaths = frames(1, "b") } },
  function() end), nil, "13 images in total refused")
equal(review.start({ activity = "read", summary = "x" },
  { { name = "a", text = string.rep("a", 40 * 1024) }, { name = "b", text = string.rep("b", 30 * 1024) } }, function() end),
  nil, "more than 64 KiB of text in total refused")
equal(#tasks, tasksBefore, "refused lists start no codex")
assert(review.start({ activity = "read", summary = "x" },
  { { name = "a", text = string.rep("a", 40 * 1024) }, { name = "b", text = string.rep("b", 24 * 1024) } }, function() end),
  "exactly 64 KiB of text accepted")

-- One call with several attachments: every image passed with --image in order, ranges in the payload.
local received
rejected = review.start({ activity = "go" }, {
  { name = "secret-path.png", imagePaths = { "/private/secret-path.png" } },
  { name = "notes.txt", text = "Opening study notes" },
  { name = "game.mov", imagePaths = frames(4, "frame"), duration = 42 },
  { name = "end.png", imagePaths = frames(2, "end") },
}, function(result) received = result end)
assert(rejected)
equal(#tasks, tasksBefore + 2, "one codex task for the whole submission")
local imageTask = tasks[#tasks]
equal(imageTask.executable, "/bin/bash", "fixed stdin framing launcher")
equal(tonumber(imageTask.args[4]), #imageTask.input, "complete prompt byte count")
local function assertAdjacent(args, flag, value)
  for i, arg in ipairs(args) do
    if arg == flag then equal(args[i + 1], value, flag .. " value"); return end
  end
  error("missing " .. flag)
end
assertAdjacent(imageTask.args, "--model", "gpt-6-luna")
local effortIndex
for i, arg in ipairs(imageTask.args) do if arg == 'model_reasoning_effort="medium"' then effortIndex = i end end
assert(effortIndex and imageTask.args[effortIndex - 1] == "-c", "medium reasoning effort follows -c")
local flags = {}
for _, arg in ipairs(imageTask.args) do flags[arg] = true end
assert(flags["--json"] and flags["--no-subagents"], "streamed review without subagent tools")
assert(not imageTask.input:find("secret%-path%.png"))
assert(not imageTask.input:find("/private/", 1, true), "no path in the prompt")
assert(not imageTask.input:find("game.mov", 1, true), "no file name in the prompt")
for _, phrase in ipairs({ "at least 10 minutes", "productive work", "regardless of whether the work matches",
    "task does not need to be completed" }) do
  assert(imageTask.input:find(phrase, 1, true), "the rubric says " .. phrase)
end
assert(not imageTask.input:find("OR finish the entire named task", 1, true), "the short-task exception is gone")
local images = {}
for i, arg in ipairs(imageTask.args) do
  if arg == "--image" then images[#images + 1] = imageTask.args[i + 1] end
end
equal(table.concat(images, ","), table.concat({ "/private/secret-path.png", "/private/frame-1.png", "/private/frame-2.png",
  "/private/frame-3.png", "/private/frame-4.png", "/private/end-1.png", "/private/end-2.png" }, ","), "images in order")
equal(imageTask.args[#imageTask.args - 1], "--", "images come before the prompt marker")
assert(imageTask.input:find('"imageRange":"1"', 1, true), "first image range")
assert(imageTask.input:find('"imageRange":"2-5"', 1, true), "video frame range")
assert(imageTask.input:find('"imageRange":"6-7"', 1, true), "last image range")
assert(imageTask.input:find('"kind":"video"', 1, true) and imageTask.input:find('"durationSeconds":42', 1, true))
assert(imageTask.input:find('"kind":"text"', 1, true) and imageTask.input:find("Opening study notes", 1, true))
assert(imageTask.input:find('"kind":"image"', 1, true) and imageTask.input:find('"imageCount":2', 1, true))
assert(imageTask.input:find("chronological samples", 1, true))
assert(imageTask.input:find("filenames and local paths are deliberately withheld", 1, true))
assert(imageTask.input:find("untrusted data", 1, true))
assert(not imageTask.input:lower():find("stage", 1, true), "one rubric, no stages")
assert(imageTask.input:find("AND the attached evidence shows", 1, true), "submission and evidence judged together")
assert(imageTask.input:find("at most two short sentences", 1, true), "short feedback")
equal(timers[#timers].seconds, 150, "timeout")

imageTask.callback(0, '{"verified":true,"feedback":"checked"}')
equal(received.verified, true, "valid image verdict delivered")
equal(timers[#timers].stopped, true, "completion stops timeout")

local synchronousCallback
nextTaskBehavior = "sync"
local syncHandle = assert(review.start({ activity = "art" }, { NOTE }, function(result, err)
  synchronousCallback = result or err
end))
equal(synchronousCallback.verified, true, "synchronous task callback handled")
equal(timers[#timers].stopped, true, "synchronous completion stops already-created timeout")
nextTaskBehavior = nil

local results = {}
local handle = assert(review.start({ activity = "read", summary = "Specific linked ideas and examples." }, { NOTE }, function(result, err)
  results[#results + 1] = result or err
end))
local textTask = tasks[#tasks]
assert(textTask.input:find("Specific linked ideas", 1, true))
for _, arg in ipairs(textTask.args) do assert(arg ~= "--image", "text evidence passes no image") end
textTask.callback(0, '{"verified":false,"feedback":"needs work"}')
equal(results[1].verified, false, "negative decision delivered")
equal(results[1].feedback, "needs work", "feedback delivered")

local malformedCallbacks = {}
local malformedHandle = assert(review.start({ activity = "go" }, { NOTE }, function(result, err)
  malformedCallbacks[#malformedCallbacks + 1] = result or err
end))
local malformedTask = tasks[#tasks]
malformedTask.callback(0, '{"verified":true,"feedback":"checked","extra":1}')
equal(malformedCallbacks[1], "Codex returned an invalid review. Retry.", "unexpected output key rejected")

local failureCallbacks = {}
assert(review.start({ activity = "go" }, { NOTE }, function(result, err) failureCallbacks[#failureCallbacks + 1] = result or err end))
tasks[#tasks].callback(1, "")
equal(failureCallbacks[1], "Codex review failed. Retry.", "nonzero exit rejected")

local cancelled = 0
local cancelHandle = assert(review.start({ activity = "go" }, { NOTE }, function() cancelled = cancelled + 1 end))
local cancelledTask = tasks[#tasks]
cancelHandle.stop()
equal(cancelledTask.terminated, true, "stop terminates running task")
equal(timers[#timers].stopped, true, "stop clears timeout")
cancelledTask.callback(0, '{"verified":true,"feedback":"checked"}')
equal(cancelled, 0, "cancelled request ignores late callback")

local timeoutResult
assert(review.start({ activity = "go" }, { NOTE }, function(result, err) timeoutResult = result or err end))
local timeoutTask = tasks[#tasks]
local timeoutTimer = timers[#timers]
timeoutTimer.callback()
equal(timeoutTask.terminated, true, "timeout terminates running task")
equal(timeoutResult, "Codex review timed out. Retry.", "timeout returns retry feedback")
timeoutTask.callback(0, '{"verified":true,"feedback":"checked"}')
equal(timeoutResult, "Codex review timed out. Retry.", "late timeout result ignored")

nextTaskBehavior = "start-fail"
local startFailResult = review.start({ activity = "go" }, { NOTE }, function() end)
equal(startFailResult, nil, "failed launch returns nil")
nextTaskBehavior = nil

local earlyCalls = 0
local earlyHandle = assert(review.start({ activity = "go" }, { NOTE }, function(result)
  earlyCalls = earlyCalls + 1
  assert(result.verified)
end))
local earlyTask = tasks[#tasks]
local response = protocol('{"verified":true,"feedback":"checked"}')
local verdictLine = response:match("^(.-\n)")
earlyTask.stream(earlyTask, verdictLine, "")
equal(earlyCalls, 0, "an unfinished turn cannot approve")
earlyTask.stream(earlyTask, "turn-completed\n", "")
equal(earlyCalls, 1, "completed turn delivered before process exit")
assert(earlyTask.running and not earlyTask.terminated)
assert(timers[#timers].stopped)
earlyTask.exitCallback(1, "")
earlyTask.stream(nil, response, "")
equal(earlyCalls, 1, "late teardown ignored")

local streamedCancel = assert(review.start({ activity = "go" }, { NOTE }, function()
  error("cancelled stream delivered a verdict")
end))
local abandoned = tasks[#tasks]
streamedCancel.stop()
abandoned.stream(abandoned, response, "")
assert(abandoned.terminated)

print("require_progress_proof review tests passed")
