local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
local RETRY_NOTICE = "Could not save completion. Retrying…"
local TIMEOUT_NS = 2e9

local codexReview = dofile(sourceDir .. "/review.lua")
local makeLock = dofile(sourceDir .. "/../trigger/focus_lock.lua")

return function(host)
  local view = host.view
  local guard = host.inputGuard
  local review = host.review or codexReview
  local log = host.log or function() end
  local action = { name = "name_the_impulse", blocksDistractions = false }
  local session

  local function tearDown(restoreOrigin)
    local run = session
    if not run then return end
    session = nil
    local pending = run.pending
    run.pending, run.form = nil, nil
    if pending and pending.handle then pcall(pending.handle.stop) end
    run.lock.stop()
    pcall(view.close)
    if restoreOrigin and run.origin then pcall(run.origin.activate, run.origin) end
  end

  local function release(run)
    local ok, saved = pcall(run.release, { answered = true })
    if session ~= run then return end
    if ok and saved ~= false then
      tearDown(true)
    else
      run.retryAt = hs.timer.absoluteTime() + TIMEOUT_NS
      run.form.feedback = RETRY_NOTICE
      view.render(run.form)
    end
  end

  local function render(run, phase, feedback)
    run.form.phase, run.form.feedback = phase, feedback
    view.render(run.form)
  end

  local function submit(run, answer)
    if session ~= run or run.pending or run.form.phase == "complete" then return end
    if not codexReview.hasAnswer(answer) then
      if type(answer) == "string" then
        local feedback = #answer > codexReview.MAX_ANSWER_BYTES
          and "Shorten your reflection to 8 KiB or less." or "Enter a reflection to continue."
        render(run, "rejected", feedback)
      end
      return
    end

    local pending = {}
    run.pending = pending
    run.form.draft = answer
    render(run, "reviewing", "Codex is checking your reflection…")

    local function verdict(result, message)
      if session ~= run or run.pending ~= pending then return end
      run.pending = nil
      if type(result) == "table" and result.verified == true then
        run.form.draft = ""
        render(run, "complete", "Saving completion…")
        release(run)
      elseif type(result) == "table" and result.verified == false then
        render(run, "rejected", result.feedback or "Connect the urge to why you opened the site.")
      else
        render(run, "error", message or "Codex could not check your reflection. Try again.")
      end
    end
    local ok, handle, message = pcall(review.start, answer, run.domain, verdict)
    if not ok or not handle then verdict(nil, ok and message or nil) end
    if run.pending == pending then pending.handle = handle end
  end

  local function open(run)
    run.openedAt = hs.timer.absoluteTime()
    local ok, opened = pcall(view.open, function(answer)
      submit(run, answer)
    end, function(draft)
      if session == run and not run.pending and run.form.phase ~= "complete"
          and type(draft) == "string" and #draft <= 4 * codexReview.MAX_ANSWER_BYTES then
        run.form.draft = draft
        run.form.phase, run.form.feedback = "idle", nil
      end
    end, run.form)
    if ok and opened then return true end
    pcall(view.close)
    return false
  end

  local function tick(run)
    if session ~= run then return end
    local now = hs.timer.absoluteTime()
    if run.retryAt and now >= run.retryAt then
      release(run)
      if session ~= run then return end
    end
    local status = view.status()
    if status ~= "ready" then
      if now - run.openedAt >= TIMEOUT_NS then
        pcall(view.close)
        log("name_the_impulse could not display the prompt, retrying")
        open(run)
      end
      return
    end
    run.lock.startTap()
    run.lock.present()
  end

  function action.activate(sighting, complete)
    if session or type(complete) ~= "function" then return false end
    view = view or dofile(sourceDir .. "/view.lua")()
    local run = {
      release = complete,
      domain = sighting and sighting.host,
      form = { phase = "idle", draft = "" },
      origin = hs.application.frontmostApplication(),
      lock = makeLock(guard, view),
    }
    if run.origin and run.origin:pid() == hs.processInfo.processID then run.origin = nil end
    session = run
    local ok, started, message = pcall(function()
      if not open(run) then return false, "Focus · Could not display the impulse question." end
      local tapped, errorMessage = run.lock.startTap()
      if not tapped then return false, errorMessage end
      run.lock.start(function() tick(run) end)
      run.lock.present()
      return true
    end)
    if ok and started then return true end
    tearDown(false)
    if not ok then log("name_the_impulse could not start: %s", tostring(started)) end
    if message then hs.alert.show(message) end
    return false
  end

  function action.resume(complete) return action.activate(nil, complete) end
  function action.stop() tearDown(false) end
  function action.isActive() return session ~= nil end
  function action.show() if session then view.show() end end

  return action
end
