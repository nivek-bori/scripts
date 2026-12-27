-- The proof window's meditation recording: chosen from Photos or a file, and passed only by the local eye check.
-- The picker and the eye check live in meditation/.
-- action.lua owns the session and lends `proof`: operationStart, render, setFeedback, passPreview and release.
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
local helperDir = sourceDir .. "/meditation/"
local ASKED_DAY = "focus.meditation.askedDay.v1"
local USED_UNTIL = "focus.meditation.usedUntil.v1"
local PROGRESS_STEP = 0.01 -- re-render the percentage only after it moved this much (or the phase changed)
local UNREADABLE = "The eye check could not run. Try again."
local sources = { photos = true, file = true }

local function today() return os.date("%Y-%m-%d") end
local function isDay(value) return type(value) == "string" and value:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil end

local function wellFormed(result)
  if type(result) ~= "table" or type(result.verified) ~= "boolean" or type(result.summary) ~= "string"
      or type(result.problems) ~= "table" then return false end
  for _, problem in ipairs(result.problems) do
    if type(problem) ~= "table" or type(problem.message) ~= "string" then return false end
  end
  return true
end

local function failureText(result)
  local lines = { result.summary }
  if #result.problems > 0 then lines[#lines + 1] = "" end
  for _, problem in ipairs(result.problems) do lines[#lines + 1] = problem.message end
  return table.concat(lines, "\n")
end

return function(host, deps, proof)
  local meditation = { today = today }
  local settings = host.settings or (hs and hs.settings) -- the fallback only when the host passes none
  local helpers = { picker = deps.picker, eyeCheck = deps.eyeCheck }

  -- Loaded on first use, so a broken helper never takes the rest of the proof with it.
  local function helper(name, file)
    if not helpers[name] then
      local ok, module = pcall(dofile, helperDir .. file)
      if ok and type(module) == "table" then helpers[name] = module end
    end
    return helpers[name]
  end

  local function log(fmt, ...)
    if type(host.log) == "function" then pcall(host.log, fmt, ...) end
  end

  local function readSetting(key)
    local ok, value = pcall(function() return settings.get(key) end)
    if ok then return value end
  end
  local function writeSetting(key, value)
    if not pcall(function() settings.set(key, value) end) then log("[focus] meditation: could not save %s", key) end
  end

  local function usedUntil()
    local value = readSetting(USED_UNTIL)
    if type(value) == "number" and value == value and value > -math.huge and value < math.huge then return value end
    return nil
  end

  -- The day the block asked for a recording: saved on activate, read back on resume, gone after a live release.
  function meditation.askToday()
    local day = today()
    writeSetting(ASKED_DAY, day)
    return day
  end

  function meditation.askedDay()
    local day = readSetting(ASKED_DAY)
    return isDay(day) and day or today()
  end

  function meditation.released()
    if not pcall(function() settings.clear(ASKED_DAY) end) then log("[focus] meditation: could not clear %s", ASKED_DAY) end
  end

  -- Deletes a recording the picker owns (a Photos copy); a file chosen in place is never touched.
  function meditation.discard(recording)
    if type(recording) == "table" and helpers.picker then pcall(helpers.picker.remove, recording) end
  end

  function meditation.clear(session)
    meditation.discard(session.recording)
    session.recording, session.accepted = nil, nil
  end

  function meditation.describe(session, snapshot)
    local recording = session.recording
    if recording then
      snapshot.recording = { name = tostring(recording.name or "Recording"),
        source = sources[recording.source] and recording.source or nil }
    end
    if session.busy == "check" then snapshot.progress = session.progress or 0 end
  end

  function meditation.choose(session, source)
    if not sources[source] then return false end
    return proof.operationStart(session, source, function(done)
      local picker = helper("picker", "picker.lua")
      if not picker then return nil, UNREADABLE end
      return picker.start(source, done)
    end, function(recording, message)
      if message or type(recording) ~= "table" then
        meditation.discard(recording)
        if message then return proof.setFeedback(session, message) end
        return proof.render(session) -- cancelled: the earlier recording stays
      end
      local previous = session.recording
      session.recording, session.accepted = recording, nil
      if previous and previous ~= recording then meditation.discard(previous) end
      proof.render(session)
    end)
  end

  function meditation.remove(session)
    if not session.recording then return false end
    meditation.clear(session)
    session.feedback, session.rejected, session.verified = nil, nil, nil
    proof.render(session)
    return true
  end

  -- The recording passed: record it as used, then release the block.
  local function accept(session)
    local epoch = session.accepted.recorded_end_epoch
    if type(epoch) == "number" and epoch == epoch then writeSetting(USED_UNTIL, epoch) end
    proof.release(session)
    return true
  end

  function meditation.verify(session)
    if session.accepted then return accept(session) end -- only the release failed before
    local recording = session.recording
    if not recording then proof.setFeedback(session, "Add evidence first."); return false end
    local options = { askedDay = session.askedDay, usedUntil = usedUntil() }
    return proof.operationStart(session, "check", function(done, isCurrent)
      local eyeCheck = helper("eyeCheck", "eye_check.lua")
      if not eyeCheck then return nil, UNREADABLE end
      local shown
      return eyeCheck.start(recording.path, options, function(phase, fraction)
        if not isCurrent() then return end
        if phase == "setup" then
          if session.busy ~= "setup" then
            session.busy, session.progress, shown = "setup", nil, nil
            proof.render(session)
          end
        elseif phase == "verify" and type(fraction) == "number" then
          fraction = fraction ~= fraction and 0 or math.max(0, math.min(1, fraction))
          session.busy, session.progress = "check", fraction
          if not shown or math.abs(fraction - shown) >= PROGRESS_STEP - 1e-9 then
            shown = fraction
            proof.render(session)
          end
        end
      end, done)
    end, function(result, message)
      if result == nil then return proof.setFeedback(session, message or UNREADABLE) end
      if not wellFormed(result) then return proof.setFeedback(session, UNREADABLE) end
      if result.verified ~= true or next(result.problems) ~= nil then
        return proof.setFeedback(session, failureText(result))
      end
      if session.preview then
        return proof.passPreview(session, result.summary .. " This recording would be accepted.")
      end
      session.accepted = result
      accept(session)
    end)
  end

  return meditation
end
