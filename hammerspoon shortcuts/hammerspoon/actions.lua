local actions = {
  proof_window = "toggleProof",
  show_focus_proof = "showProof",
  test_proof_ui = "preview",
  preview_verified_notification = "previewSuccessNotice",
  test_grace_countdown = "previewCountdown",
}

local shortcutIds = { "proof_window" }

local module = {}

local function envelope(ok, status, message)
  return hs.json.encode({ ok = ok, status = status, message = message })
end

function module.run(id)
  if id == "dictation" then
    local dictation = package.loaded["whisper-dictation"]
    if type(dictation) ~= "table" then
      return envelope(false, "error", "Whisper Dictation is not loaded in Hammerspoon.")
    end
    if type(dictation.toggle) ~= "function" then
      return envelope(false, "error", "Whisper Dictation needs the next safe Hammerspoon reload before this action works.")
    end
    local succeeded = pcall(dictation.toggle)
    if not succeeded then
      return envelope(false, "error", "The Whisper Dictation action could not be completed.")
    end
    return envelope(true, "executed", "Whisper Dictation toggled.")
  end

  if type(id) ~= "string" or not actions[id] then
    return envelope(false, "error", "Unknown Hammerspoon action.")
  end

  local currentFocus = focus
  if type(currentFocus) ~= "table" then
    return envelope(false, "error", "Focus is not available in Hammerspoon.")
  end

  local callback = currentFocus[actions[id]]
  if type(callback) ~= "function" then
    return envelope(false, "error", "The requested Focus action is not available.")
  end

  local succeeded, result = pcall(callback)
  if not succeeded then
    return envelope(false, "error", "The Focus action could not be completed.")
  end

  if result == false then
    return envelope(true, "unchanged", "No change; the action may be busy or already active.")
  end

  return envelope(true, "executed", "Focus action executed.")
end

function module.install()
  local currentFocus = focus
  if type(currentFocus) ~= "table" then
    return envelope(false, "error", "Focus is not available in Hammerspoon.")
  end

  local hotkeys, shortcutLabels = currentFocus.hotkeys, currentFocus.shortcutLabels
  if hotkeys == nil then
    return envelope(true, "unchanged", "Legacy Focus shortcuts are already absent.")
  end
  if type(hotkeys) ~= "table" or (shortcutLabels ~= nil and type(shortcutLabels) ~= "table") then
    return envelope(false, "error", "Focus shortcut state is not available.")
  end

  local deleted, failed = false, false
  for _, id in ipairs(shortcutIds) do
    local handle = hotkeys[id]
    if handle ~= nil then
      local succeeded, result = pcall(function() return handle:delete() end)
      if succeeded and result ~= false then
        hotkeys[id] = nil
        if shortcutLabels then shortcutLabels[id] = nil end
        deleted = true
      else
        failed = true
      end
    end
  end

  if failed then
    return envelope(false, "error", "Some legacy Focus shortcuts could not be removed.")
  end
  if deleted then
    return envelope(true, "executed", "Legacy Focus shortcuts removed.")
  end
  return envelope(true, "unchanged", "Legacy Focus shortcuts are already absent.")
end

return module
