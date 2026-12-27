-- require_progress_proof: keeps the trigger's block active until proof of progress is verified.
-- Two steps: the activity, then its evidence: up to five attachments for one Codex review, or for meditation a
-- recording for the local eye check (meditation.lua). The view is an adapter and never owns decisions.
-- The window comes forward on activate, on resume, on a real blocked sighting, and when asked (show, preview, the shortcut).
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))

local MAX_ATTACHMENTS = 5            -- the review limits, checked here when adding and again in review.lua
local MAX_IMAGES = 12
local MAX_TEXT_BYTES = 64 * 1024
local TOO_MUCH = "That would be more than Codex can check at once. Remove an attachment first."
local RESUME = "Please describe the activity again to resume verification."
local RETRY_RELEASE = "Proof accepted. The block is still active because settings could not be updated. Retry verification."
local VIDEO_EXTENSIONS = { mov = true, mp4 = true, m4v = true, mpg = true, mpeg = true, avi = true,
  ["3gp"] = true, ["3g2"] = true }

return function(host, deps)
  host = host or {}
  deps = deps or {}
  local view = host.view
  if view == nil then
    view = dofile(sourceDir .. "/view.lua")({
      inputGuard = host.inputGuard, suspended = host.suspended,
    })
  end
  assert(type(view) == "table", "Activity view must be a table")
  for _, method in ipairs({ "bind", "render", "focus", "hide", "close", "isShowing", "setLocked" }) do
    assert(type(view[method]) == "function", "Activity view requires " .. method)
  end
  local review = deps.review or dofile(sourceDir .. "/review.lua")
  local media = deps.media or dofile(sourceDir .. "/media.lua")
  local successNotice = deps.successNotice or host.successNotice or dofile(sourceDir .. "/success_notice.lua")()
  local action = { name = "require_progress_proof" }
  local captureKinds = { screenshot = true, photo = true, record = true, upload = true, paste = true }
  local pickerKinds = { photos = true, file = true }          -- choosing a meditation recording
  local active, previewSession, meditation

  local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return result
  end

  local function capturesElsewhere(busy)       -- the screenshot overlay, the photo window, Photos, the file picker
    return busy == "screenshot" or busy == "photo" or busy == "upload" or pickerKinds[busy] == true
  end

  local function render(session)
    if active ~= session and previewSession ~= session then return end
    local attachments, counts = {}, {}
    for i, item in ipairs(session.attachments) do
      local evidence = item.evidence
      local extension = type(evidence.name) == "string" and evidence.name:match("%.([%w]+)$")
      extension = extension and extension:lower() or nil
      local fileType
      if item.kind == "screenshot" then
        fileType = "screenshot"
      elseif item.kind == "record" or evidence.duration ~= nil or VIDEO_EXTENSIONS[extension] then
        fileType = "video"
      elseif item.kind == "paste" then
        fileType = evidence.imagePaths ~= nil and "screenshot" or extension or "file"
      elseif item.kind == "photo" then
        fileType = "photo"
      elseif item.kind == "upload" then
        fileType = evidence.imagePaths ~= nil and "image" or extension or "file"
      else
        fileType = "file"
      end
      counts[fileType] = (counts[fileType] or 0) + 1
      attachments[i] = { id = item.id, kind = item.kind, fileType = fileType, sourceName = evidence.name }
    end
    local ordinals = {}
    for i, attachment in ipairs(attachments) do
      local fileType = attachment.fileType
      ordinals[fileType] = (ordinals[fileType] or 0) + 1
      attachment.name = counts[fileType] > 1 and (fileType .. ordinals[fileType]) or fileType
    end
    local notices = {}
    if session.notice then notices[#notices + 1] = session.notice end
    if session.feedback then notices[#notices + 1] = session.feedback end
    local snapshot = {
      preview = session.preview == true,
      busy = session.busy,
      finishing = session.finishing == true,
      attachments = attachments,
      feedback = #notices > 0 and table.concat(notices, " ") or nil,
      -- A lockdown or saving notice is a problem too, so it takes the warning style.
      rejected = (session.rejected == true or session.notice ~= nil) or nil,
      verified = session.verified == true or nil,
      shortcut = host.showShortcut,         -- the test-window shortcut for the Hide tooltip, or nil
    }
    meditation.describe(session, snapshot)
    pcall(view.render, snapshot)
  end

  -- A problem (Codex said no, an error, a refused step) by default; pass neutral for a plain message.
  local function setFeedback(session, message, neutral)
    session.feedback = type(message) == "string" and message or nil
    session.rejected = (session.feedback ~= nil and not neutral) or nil
    render(session)
  end

  local function stopHandle(handle)
    if handle and type(handle.stop) == "function" then pcall(handle.stop) end
  end

  local function removeEvidence(evidence)
    if evidence then pcall(media.remove, evidence) end
  end

  local function clearAttachments(session)
    for _, item in ipairs(session.attachments) do removeEvidence(item.evidence) end
    session.attachments = {}
    meditation.clear(session)
  end

  local function cancelOperation(session)
    session.token = (session.token or 0) + 1 -- stale callbacks are invalid before stop()
    stopHandle(session.operation)
    session.operation = nil
    session.busy, session.finishing, session.progress = nil, nil, nil
  end

  local function tearDown(session)
    cancelOperation(session)
    pcall(view.close)
  end

  local function newSession(preview)
    return { preview = preview == true, attachments = {}, nextId = 1, token = 0 }
  end

  local function endPreview()
    if not previewSession then return end
    local session = previewSession
    previewSession = nil
    tearDown(session)
    clearAttachments(session)
  end

  local function startLive(release, askedDay, feedback)
    endPreview()
    local session = newSession(false)
    active = session
    session.release = release
    session.askedDay = askedDay
    session.feedback = feedback
    render(session)
    pcall(view.setLocked, true)
    return true
  end

  -- Starts a capture, a picker or a check. `starter(callback, isCurrent)` returns a handle or nil, message.
  local function operationStart(session, busy, starter, done)
    session.token = session.token + 1
    local token = session.token
    session.busy = busy
    session.feedback, session.rejected, session.verified = nil, nil, nil
    render(session)
    local function isCurrent()
      return (active == session or previewSession == session) and session.token == token
    end
    local called = false
    local function callback(...)
      if called then return end
      called = true
      if not isCurrent() then
        local first = select(1, ...)
        if captureKinds[busy] then removeEvidence(first) end
        if pickerKinds[busy] then meditation.discard(first) end
        return
      end
      session.operation = nil
      session.busy, session.finishing, session.progress = nil, nil, nil
      done(...)
    end
    local ok, handle, err = pcall(starter, callback, isCurrent)
    if not ok then err, handle = "That step could not start. Try again.", nil end
    if isCurrent() then
      if called then
        session.operation = nil
        stopHandle(handle)
      elseif not handle then
        session.operation = nil
        session.busy, session.progress = nil, nil
        setFeedback(session, err or "That step could not start. Try again.")
      else
        session.operation = handle
      end
    else
      stopHandle(handle)
    end
    return handle ~= nil
  end

  -- Would adding this evidence keep the attachments within what one review can take?
  local function fits(session, evidence)
    if #session.attachments + 1 > MAX_ATTACHMENTS then return false end
    local images, textBytes = 0, 0
    local all = { evidence }
    for _, item in ipairs(session.attachments) do all[#all + 1] = item.evidence end
    for _, each in ipairs(all) do
      if type(each.imagePaths) == "table" then images = images + #each.imagePaths end
      if type(each.text) == "string" then textBytes = textBytes + #each.text end
    end
    return images <= MAX_IMAGES and textBytes <= MAX_TEXT_BYTES
  end

  local function dispatchCapture(session, kind)
    if session.busy then return false end
    if not captureKinds[kind] then setFeedback(session, "Choose a supported evidence type."); return false end
    if #session.attachments >= MAX_ATTACHMENTS then return false end
    return operationStart(session, kind, function(done)
      return media.start(kind, done)
    end, function(evidence, err)
      if err then
        removeEvidence(evidence)
        return setFeedback(session, err)
      end
      if not evidence then return render(session) end -- cancellation keeps everything as it was
      if type(evidence) ~= "table" or not fits(session, evidence) then
        removeEvidence(evidence)
        return setFeedback(session, TOO_MUCH)
      end
      session.attachments[#session.attachments + 1] = { id = session.nextId, evidence = evidence, kind = kind }
      session.nextId = session.nextId + 1
      render(session)
    end)
  end

  local function removeAttachment(session, id)
    if session.busy or type(id) ~= "number" then return false end
    for i, item in ipairs(session.attachments) do
      if item.id == id then
        table.remove(session.attachments, i)
        removeEvidence(item.evidence)
        session.feedback, session.rejected, session.verified = nil, nil, nil
        render(session)
        return true
      end
    end
    return false
  end

  local function finishRecording(session)
    if session.busy ~= "record" or session.finishing then return false end
    local operation = session.operation
    if not operation or type(operation.finish) ~= "function" then return false end
    session.finishing, session.feedback, session.rejected = true, nil, nil
    render(session)
    local ok, result, reason = pcall(operation.finish)
    if not ok or result == false or (result == nil and reason) then
      if session.operation == operation then
        session.finishing = nil
        setFeedback(session, reason or "Recording could not be finished. Try again.")
      end
      return false
    end
    return true
  end

  -- The one path that completes a live proof, for Codex's approval and the eye check alike.
  local function completeLive(session)
    local ok, released = pcall(session.release, { verified = true })
    if not ok or released ~= true then return setFeedback(session, RETRY_RELEASE) end
    meditation.released()
    active = nil
    tearDown(session)
    clearAttachments(session)
    pcall(successNotice.show)
  end

  -- A preview that passed saves and releases nothing; its evidence goes.
  local function passPreview(session, said)
    clearAttachments(session)
    session.verified = true
    setFeedback(session, "Preview · " .. said, true)
  end

  meditation = dofile(sourceDir .. "/meditation.lua")(host, deps, {
    operationStart = operationStart, render = render, setFeedback = setFeedback,
    release = completeLive, passPreview = passPreview,
  })

  local function verify(session, answers)
    if session.busy then return false end
    if type(answers) == "table" and answers.activity == "meditation" then  -- only the eye check passes it
      setFeedback(session, "Choose a supported activity.")
      return false
    end
    if #session.attachments == 0 then setFeedback(session, "Add evidence first."); return false end
    local canonical, reason = review.normalize(answers)
    if not canonical then setFeedback(session, reason or "Check the required fields."); return false end
    local evidenceList = {}
    for i, item in ipairs(session.attachments) do evidenceList[i] = copy(item.evidence) end
    return operationStart(session, "verify", function(done)
      return review.start(copy(canonical), evidenceList, done)
    end, function(result, err)
      if not result then return setFeedback(session, err or "Codex could not verify this. Retry.") end
      if type(result) ~= "table" or result.verified ~= true then
        return setFeedback(session, type(result) == "table" and type(result.feedback) == "string" and result.feedback
          or "The proof was not verified. Revise it and try again.")
      end
      if session.preview then
        return passPreview(session, type(result.feedback) == "string" and result.feedback or "Verified.")
      end
      completeLive(session)
    end)
  end

  local allowed = {
    verify = { action = true, answers = true },
    capture = { action = true, kind = true },
    remove = { action = true, id = true },
    finishRecording = { action = true },
    cancelCapture = { action = true },
    chooseRecording = { action = true, source = true },
    removeRecording = { action = true },
    verifyRecording = { action = true },
    cancelCheck = { action = true },
    closePreview = { action = true },
    hide = { action = true },
    planned = { action = true },
  }

  function action.dispatch(body)
    if type(body) ~= "table" then return false end
    local kind = body.action
    if not allowed[kind] then return false end
    for key in pairs(body) do if not allowed[kind][key] then return false end end
    local session = active or previewSession
    if not session then return false end
    if kind == "closePreview" then
      if not session.preview then return false end
      endPreview()
      return true
    end
    if kind == "hide" then                            -- only the window goes; the session, any review or capture carry on
      if session.preview or not session.planned then return false end
      pcall(view.hide)
      return true
    end
    if kind == "planned" then
      if session.preview then return false end
      session.planned = true
      pcall(view.setLocked, false)
      return true
    end
    if kind == "cancelCapture" or kind == "cancelCheck" then
      if kind == "cancelCapture" and not (captureKinds[session.busy] or pickerKinds[session.busy]) then return false end
      if kind == "cancelCheck" and session.busy ~= "setup" and session.busy ~= "check" then return false end
      cancelOperation(session)
      render(session)
      return true
    end
    if kind == "finishRecording" then return finishRecording(session) end
    if session.busy then return false end
    if kind == "capture" then return dispatchCapture(session, body.kind) end
    if kind == "remove" then return removeAttachment(session, body.id) end
    if kind == "verify" then return verify(session, body.answers) end
    if kind == "chooseRecording" then return meditation.choose(session, body.source) end
    if kind == "removeRecording" then return meditation.remove(session) end
    if kind == "verifyRecording" then return meditation.verify(session) end
    return false
  end

  -- A release saved by upkeep can leave this window open for a later activation.
  local function rebindRelease(release)
    local changed = active.release ~= release
    local verifying = changed and (active.busy == "verify" or active.busy == "setup" or active.busy == "check")
    if verifying then cancelOperation(active) end
    if changed then active.accepted = nil end  -- that pass belonged to the earlier activation
    active.release = release
    if verifying then render(active) end
    return true
  end

  function action.activate(_, release)
    if previewSession then return false end           -- the engine never fires during a preview
    if active then return rebindRelease(release) end
    return startLive(release, meditation.askToday())
  end

  function action.resume(release)
    if active then return rebindRelease(release) end
    return startLive(release, meditation.askedDay(), RESUME)
  end

  function action.setNotice(text)
    local session = active
    if not session then return end
    text = type(text) == "string" and text or nil
    if text == session.notice then return end
    session.notice = text
    render(session)
  end

  -- Only a distraction that was actually seen and closed brings the window forward; a call without one does not.
  function action.onDistractionBlocked(sighting)
    if active and type(sighting) == "table" then pcall(view.focus) end
  end

  function action.isActive()
    return active ~= nil
  end

  -- The menu bar's "Show Focus proof": bring a live (possibly hidden) panel back.
  function action.show()
    if not active then return false end
    pcall(view.focus)
    return true
  end

  function action.isPreviewing()
    return previewSession ~= nil
  end

  function action.preview()
    if active then pcall(view.focus); return false end
    if previewSession then pcall(view.focus); return true end
    previewSession = newSession(true)
    previewSession.askedDay = meditation.today()
    previewSession.feedback = "Preview · nothing is blocked or saved. Real blocks pause while this window is open."
    render(previewSession)
    return true
  end

  -- Shows the real success treatment for testing. It does not inspect evidence or release the action.
  function action.previewSuccessNotice()
    local ok, shown = pcall(successNotice.show)
    return ok and shown ~= false
  end

  -- The proof window's shortcut: hide or show a live panel after step 1, or close or open a preview.
  function action.toggleWindow()
    local session = active or previewSession
    if session and capturesElsewhere(session.busy) then return false end
    -- While the screen is recorded the window is hidden: the shortcut acts as Stop, and the window comes back
    -- once the recording is ready. While it is being prepared, the shortcut does nothing.
    if session and session.busy == "record" then
      if session.finishing then return false end
      return finishRecording(session) and "shown" or false
    end
    if active then
      if not active.planned then return false end
      local ok, showing = pcall(view.isShowing)
      if ok and showing == true then
        pcall(view.hide)
        return "hidden"
      end
      pcall(view.focus)
      return "shown"
    end
    if previewSession then
      endPreview()
      return "closed"
    end
    return action.preview() and "opened" or false
  end

  function action.stop()
    pcall(successNotice.hide)
    local session = active
    if session then
      active = nil
      tearDown(session) -- never release: the trigger keeps this action active across a restart
      clearAttachments(session)
    end
    endPreview()
  end

  view.bind(action.dispatch)
  return action
end
