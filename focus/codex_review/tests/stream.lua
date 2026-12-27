local decoded = {}
hs = { json = { decode = function(text)
  local value = decoded[text]
  if value == nil then error("bad json") end
  return value
end } }

local Stream = dofile("codex_review/stream.lua")
do
  local args = { "exec", "--color", "never", "$(printf unsafe)", "a'b" }
  local command = Stream.command("/path/to/codex", args, 12345)
  assert(command[1] == "-c" and command[2]:find('exec "$@"', 1, true))
  assert(command[3] == "focus-codex" and command[4] == "12345" and command[5] == "/path/to/codex")
  for i, value in ipairs(args) do assert(command[i + 5] == value) end
end
local function setup(map, validator)
  decoded = map
  local calls = {}
  local reader = Stream.new(validator or function(text)
    if text == "valid" then return { verified = true } end
  end, function(result, kind) calls[#calls + 1] = { result, kind } end)
  return reader, calls
end
local function msg(text) return 'msg:' .. text end
local function ev(value) return 'event:' .. value end
local function mapFor(text)
  return {
    [msg(text)] = text,
    [ev("item")] = { type = "item.completed", item = { type = "agent_message", text = text } },
    [ev("done")] = { type = "turn.completed" },
  }
end

-- Split JSONL and UTF-8 bytes are kept intact until the record is complete.
do
  local map = mapFor("valid")
  map["split1"] = { type = "item.completed", item = { type = "agent_message", text = "valid" } }
  map["split2"] = { type = "turn.completed" }
  local reader, calls = setup(map)
  reader.push("split")
  assert(#calls == 0)
  reader.push("1\nsplit2\n")
  assert(#calls == 1 and calls[1][1].verified == true and calls[1][2] == nil)
end

-- UTF-8 bytes split across chunks are reassembled before JSON decoding.
do
  local line = "utf8-event-é"
  local map = { [line] = { type = "item.completed", item = { type = "agent_message", text = "valid" } }, [ev("done")] = { type = "turn.completed" } }
  local reader, calls = setup(map)
  local split = #line - 1
  reader.push(line:sub(1, split))
  reader.push(line:sub(split + 1) .. "\n" .. ev("done") .. "\n")
  assert(#calls == 1 and calls[1][1].verified)
end

-- No early approval; completed messages replace the pending verdict, including invalidation.
do
  local map = mapFor("valid")
  map[ev("invalid")] = { type = "item.completed", item = { type = "agent_message", text = "bad" } }
  local reader, calls = setup(map)
  reader.push(ev("item") .. "\n")
  assert(#calls == 0)
  reader.push(ev("invalid") .. "\n" .. ev("done") .. "\n")
  assert(#calls == 1 and calls[1][1] == nil and calls[1][2] == "invalid")
end

-- Successful streamed delivery is terminal; late errors and duplicate completion are ignored.
do
  local map = mapFor("valid")
  map[ev("error")] = { type = "turn.failed" }
  local reader, calls = setup(map)
  reader.push(ev("item") .. "\n" .. ev("done") .. "\n")
  reader.push(ev("error") .. "\n")
  reader.finish(1, "")
  assert(#calls == 1 and calls[1][1].verified)
end

-- Malformed JSON, failed turns, and malformed extra-key verdicts fail closed.
do
  local reader, calls = setup({ bad = false })
  reader.push("bad\n")
  assert(calls[1][2] == "invalid")
end
do
  local map = { fail = { type = "turn.failed" } }
  local reader, calls = setup(map)
  reader.push("fail\n")
  assert(calls[1][2] == "failed")
end
do
  local map = { bad = { verified = true, feedback = "", extra = true } }
  local reader, calls = setup(map, function(text)
    if text == "bad" then return nil end
    return { verified = true }
  end)
  map["item"] = { type = "item.completed", item = { type = "agent_message", text = "bad" } }
  map.done = { type = "turn.completed" }
  reader.push("item\ndone\n")
  assert(calls[1][2] == "invalid")
end

-- Final stdout fallback: aggregate output and remainder both work; missing completion fails.
do
  local map = mapFor("valid")
  local reader, calls = setup(map)
  reader.push(ev("item") .. "\n")
  reader.finish(0, ev("item") .. "\n" .. ev("done") .. "\n")
  assert(#calls == 1 and calls[1][1].verified)
end
do
  local map = mapFor("valid")
  local reader, calls = setup(map)
  reader.push(ev("item") .. "\n")
  reader.finish(0, ev("done") .. "\n")
  assert(#calls == 1 and calls[1][1].verified)
end
do
  local reader, calls = setup({})
  reader.finish(0, "partial")
  assert(#calls == 1 and calls[1][2] == "invalid")
end
do
  local reader, calls = setup({})
  reader.finish(1, "")
  assert(#calls == 1 and calls[1][2] == "failed")
end
do
  local map = mapFor("valid")
  local reader, calls = setup(map)
  reader.finish(1, ev("item") .. "\n" .. ev("done") .. "\n")
  assert(#calls == 1 and calls[1][1] == nil and calls[1][2] == "failed")
end
do
  local map = mapFor("valid")
  local reader, calls = setup(map)
  reader.finish(0, ev("item") .. "\n" .. ev("done") .. "\n  \t\n")
  assert(#calls == 1 and calls[1][1].verified)
end

-- Oversized output is rejected; cancellation is represented by ignoring late callbacks.
do
  local reader, calls = setup({})
  reader.push(string.rep(" ", 70 * 1024) .. "\n")
  reader.push(string.rep(" ", 60 * 1024))
  assert(#calls == 1 and calls[1][2] == "invalid")
end
do
  local reader, calls = setup(mapFor("valid"))
  reader.finish(1, "") -- terminal failure suppresses any late success
  reader.push(ev("item") .. "\n" .. ev("done") .. "\n")
  assert(#calls == 1 and calls[1][2] == "failed")
end

print("codex_review stream tests passed")
