-- Bounded reader for Codex's JSONL exec protocol.
local M = {}
local MAX_BYTES = 128 * 1024
-- Streaming hs.task keeps stdin open; frame the input without racing its asynchronous writer.
local STATIC_SCRIPT = 'bytes=$1; shift; exec "$@" < <(/usr/bin/head -c "$bytes")'

function M.command(executable, args, inputBytes)
  assert(type(executable) == "string", "executable path required")
  assert(type(args) == "table", "argument list required")
  assert(type(inputBytes) == "number" and inputBytes >= 0 and inputBytes % 1 == 0,
    "input byte count required")
  local command = { "-c", STATIC_SCRIPT, "focus-codex", tostring(inputBytes), executable }
  for _, arg in ipairs(args) do command[#command + 1] = arg end
  return command
end

function M.new(validate, done)
  assert(type(validate) == "function", "validate callback required")
  assert(type(done) == "function", "done callback required")

  local state = { bytes = "", streamed = "", total = 0, pending = nil, terminal = false }

  local function deliver(result, kind)
    if state.terminal then return end
    state.terminal = true
    done(result, kind)
  end

  local function fail(kind)
    deliver(nil, kind)
  end

  local function event(line)
    local ok, value = pcall(hs.json.decode, line)
    if not ok or type(value) ~= "table" then return fail("invalid") end
    if value.type == "turn.failed" or value.type == "error" then return fail("failed") end
    if value.type == "item.completed" then
      local item = value.item
      if type(item) == "table" and item.type == "agent_message" then
        local text = item.text
        local valid, result
        if type(text) == "string" then
          local called
          called, result = pcall(validate, text)
          valid = called and result ~= nil
        end
        state.pending = valid and result or nil
      end
    elseif value.type == "turn.completed" then
      if state.pending then deliver(state.pending)
      else fail("invalid") end
    end
  end

  local function processLines(flush)
    while true do
      local at = state.bytes:find("\n", 1, true)
      if not at then break end
      local line = state.bytes:sub(1, at - 1)
      state.bytes = state.bytes:sub(at + 1)
      if line:find("%S") then event(line) end
      if state.terminal then return end
    end
    if flush and #state.bytes > 0 then
      local line = state.bytes
      state.bytes = ""
      if line:find("%S") then event(line) end
    end
  end

  local reader = {}
  function reader.push(chunk)
    if state.terminal or chunk == nil then return true end
    if type(chunk) ~= "string" then fail("invalid"); return true end
    if state.total + #chunk > MAX_BYTES then fail("invalid"); return true end
    state.total = state.total + #chunk
    state.streamed = state.streamed .. chunk
    state.bytes = state.bytes .. chunk
    processLines(false)
    return true
  end

  function reader.finish(exitCode, stdout)
    if state.terminal then return end
    if exitCode ~= 0 then fail("failed"); return end
    if stdout ~= nil then
      if type(stdout) ~= "string" then fail("invalid"); return end
      -- Hammerspoon may return all streamed stdout again, or only its remainder.
      local streamed = state.streamed
      if #stdout >= #streamed and stdout:sub(1, #streamed) == streamed then
        stdout = stdout:sub(#streamed + 1)
      end
      if state.total + #stdout > MAX_BYTES then fail("invalid"); return end
      state.total = state.total + #stdout
      state.bytes = state.bytes .. stdout
    end
    processLines(true)
    if state.terminal then return end
    fail("invalid")
  end

  return reader
end

return M
