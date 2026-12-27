local passed = 0

local function same(actual, expected, message)
  assert(actual == expected, message or "Unexpected value")
end

local function test(name, callback)
  local succeeded, message = pcall(callback)
  if not succeeded then error(name .. ": " .. tostring(message), 0) end
  passed = passed + 1
  print("PASS " .. name)
end

local function readOnly(values)
  return setmetatable({}, {
    __index = values,
    __newindex = function() error("Existing Focus state must not be reset", 0) end,
  })
end

local function fixture(callbacks)
  local encodings = 0
  local state = readOnly({ active = true, recording = true })
  local settings = readOnly({ enabled = true })
  local schedules = readOnly({ enabled = true })
  local focusValues = {
    state = state,
    settings = settings,
    schedules = schedules,
    toggleProof = callbacks.toggleProof,
    showProof = callbacks.showProof,
    preview = callbacks.preview,
    previewSuccessNotice = callbacks.previewSuccessNotice,
    previewCountdown = callbacks.previewCountdown,
  }
  local originalFocus = readOnly(focusValues)
  local environment = {
    type = type,
    pcall = pcall,
    ipairs = ipairs,
    focus = originalFocus,
    dictation = readOnly({ active = true }),
    package = { loaded = {} },
    require = function() error("The bridge must not load or bootstrap other modules", 0) end,
    hs = setmetatable({ json = {
      encode = function(value)
        encodings = encodings + 1
        same(type(value.ok), "boolean", "ok must be a boolean")
        assert(value.status == "executed" or value.status == "unchanged" or value.status == "error")
        same(type(value.message), "string", "message must be a string")
        assert(#value.message > 0, "message must not be empty")
        same(value.ok, value.status ~= "error", "Only errors have ok=false")
        local fields = 0
        for key in pairs(value) do
          assert(key == "ok" or key == "status" or key == "message", "Unexpected envelope field")
          fields = fields + 1
        end
        same(fields, 3, "Envelope must have exactly three fields")
        local message = value.message:gsub("\\", "\\\\"):gsub('"', '\\"')
        return string.format('{"ok":%s,"status":"%s","message":"%s"}',
          tostring(value.ok), value.status, message)
      end,
    } }, {
      __index = function() error("Only fake hs.json may be used", 0) end,
    }),
  }
  setmetatable(environment, {
    __newindex = function() error("The bridge must not create globals", 0) end,
  })
  local bridge = assert(loadfile("actions.lua", "t", environment))()
  same(type(bridge), "table", "The bridge returns a module")
  same(type(bridge.run), "function", "The bridge exposes run")
  same(type(bridge.install), "function", "The bridge exposes explicit install")
  same(encodings, 0, "Loading the bridge must not dispatch")

  local function invoke(callback, expectedStatus)
    local before = encodings
    local output = callback()
    same(type(output), "string", "run returns encoded JSON, not a table")
    same(encodings, before + 1, "Encode exactly one envelope per dispatch")
    local ok, status, message = output:match('^{"ok":(%a+),"status":"(%a+)","message":"(.-)"}$')
    same(status, expectedStatus, "Unexpected status: " .. output)
    same(ok, expectedStatus == "error" and "false" or "true", "Unexpected ok: " .. output)
    same(environment.focus.state, state, "Preserve state identity")
    same(environment.focus.settings, settings, "Preserve settings identity")
    same(environment.focus.schedules, schedules, "Preserve schedules identity")
    same(state.active, true, "Preserve active state")
    same(state.recording, true, "Preserve recording state")
    same(settings.enabled, true, "Preserve settings")
    same(schedules.enabled, true, "Preserve schedules")
    return message
  end

  local function run(id, expectedStatus)
    return invoke(function() return bridge.run(id) end, expectedStatus)
  end

  local function install(expectedStatus)
    return invoke(bridge.install, expectedStatus)
  end

  return {
    bridge = bridge,
    environment = environment,
    originalFocus = originalFocus,
    focusValues = focusValues,
    run = run,
    install = install,
  }
end

test("dictation calls the current cached toggle once without arguments or hotkey changes", function()
  local context = fixture({})
  local calls = 0
  local hotkey = readOnly({ delete = function() error("Dictation hotkey must not be deleted", 0) end })
  local dictation = readOnly({
    hotkey = hotkey,
    toggle = function(...)
      same(select("#", ...), 0, "Call the toggle without arguments")
      calls = calls + 1
    end,
  })
  context.focusValues.hotkeys = setmetatable({}, {
    __index = function() error("Dispatch must not inspect Focus hotkeys", 0) end,
    __newindex = function() error("Dispatch must not modify Focus hotkeys", 0) end,
  })
  context.environment.package.loaded["whisper-dictation"] = dictation
  context.run("dictation", "executed")
  same(calls, 1, "Call the toggle exactly once")
  same(context.environment.package.loaded["whisper-dictation"], dictation)
  same(dictation.hotkey, hotkey, "Preserve the dictation hotkey")

  local replacementCalls = 0
  context.environment.package.loaded["whisper-dictation"] = {
    toggle = function() replacementCalls = replacementCalls + 1 end,
  }
  context.environment.focus = nil
  local output = context.bridge.run("dictation")
  assert(output:find('"ok":true,"status":"executed"', 1, true))
  same(calls, 1, "Do not cache the previous toggle")
  same(replacementCalls, 1, "Dictation is independent of Focus")
end)

for _, unavailable in ipairs({ "absent", false, "not a module", 42 }) do
  test("dictation reports missing cached module: " .. type(unavailable), function()
    local context = fixture({})
    if unavailable ~= "absent" then context.environment.package.loaded["whisper-dictation"] = unavailable end
    local message = context.run("dictation", "error")
    assert(message:find("not loaded", 1, true))
    assert(not message:find("reload", 1, true))
  end)
end

for _, invalid in ipairs({ "absent", false, "not a function", {} }) do
  test("dictation reports an old or invalid cached toggle: " .. type(invalid), function()
    local context = fixture({})
    local dictation = {}
    if invalid ~= "absent" then dictation.toggle = invalid end
    context.environment.package.loaded["whisper-dictation"] = dictation
    local message = context.run("dictation", "error")
    assert(message:find("next safe Hammerspoon reload", 1, true))
    same(context.environment.package.loaded["whisper-dictation"], dictation)
  end)
end

test("dictation catches a callback failure without retrying or exposing details", function()
  local context = fixture({})
  local calls = 0
  context.environment.package.loaded["whisper-dictation"] = { toggle = function(...)
    same(select("#", ...), 0)
    calls = calls + 1
    error("PRIVATE token=123", 0)
  end }
  local message = context.run("dictation", "error")
  same(calls, 1)
  assert(message:find("could not be completed", 1, true))
  assert(not message:find("PRIVATE", 1, true))
  assert(not message:find("reload", 1, true))
end)

test("dictation module exports the exact callback registered on its existing hotkey", function()
  local boundCallback, boundHandle, bindCalls = nil, {}, 0
  local environment = {
    assert = assert,
    debug = { getinfo = function() return { source = "@/fake/whisper-tools/hammerspoon/whisper-dictation.lua" } end },
    hs = setmetatable({
      fs = { pathToAbsolute = function(path) return path end },
      execute = function()
        return "/fake/ffmpeg\0/fake/whisper\0/fake/model\0en\0", true
      end,
      pasteboard = {},
      hotkey = { bind = function(modifiers, key, callback)
        bindCalls = bindCalls + 1
        same(#modifiers, 2)
        same(modifiers[1], "ctrl")
        same(modifiers[2], "alt")
        same(key, "l")
        same(type(callback), "function")
        boundCallback = callback
        return boundHandle
      end },
    }, { __index = function() error("No real Hammerspoon services may be used", 0) end }),
  }
  local dictation = assert(loadfile("../../whisper-tools/hammerspoon/whisper-dictation.lua", "t", environment))()
  same(bindCalls, 1, "Bind exactly one hotkey")
  same(dictation.hotkey, boundHandle)
  same(dictation.toggle, boundCallback, "Export the bound callback itself")
end)

local mappings = {
  { id = "proof_window", callback = "toggleProof", other = "preview" },
  { id = "show_focus_proof", callback = "showProof", other = "toggleProof" },
  { id = "test_proof_ui", callback = "preview", other = "previewSuccessNotice" },
  { id = "preview_verified_notification", callback = "previewSuccessNotice", other = "preview" },
  { id = "test_grace_countdown", callback = "previewCountdown", other = "preview" },
}
local shortcutMappings = {
  { id = "proof_window" },
}

for _, mapping in ipairs(mappings) do
  test(mapping.id .. " invokes only its exact callback once with no arguments", function()
    local calls = 0
    local callbacks = {
      [mapping.callback] = function(...)
        same(select("#", ...), 0, "Use a dot-call, without self or input arguments")
        calls = calls + 1
        return true
      end,
      [mapping.other] = function() error("Wrong action invoked", 0) end,
    }
    local context = fixture(callbacks)
    same(calls, 0, "No callback invocation during load")
    context.run(mapping.id, "executed")
    same(calls, 1, "Exactly one invocation")
    same(context.environment.focus, context.originalFocus, "Preserve Focus instance")
    same(context.focusValues[mapping.callback], callbacks[mapping.callback], "Preserve callback")
  end)

  for _, outcome in ipairs({ "busy", "already active" }) do
    test(mapping.id .. " reports unchanged when " .. outcome, function()
      local calls = 0
      local context = fixture({ [mapping.callback] = function()
        calls = calls + 1
        return false
      end })
      context.run(mapping.id, "unchanged")
      same(calls, 1, "No retry on a false result")
      same(context.environment.focus, context.originalFocus, "No state reset")
    end)
  end

  for _, outcome in ipairs({ "nil", "closed", "sensitive callback result" }) do
    test(mapping.id .. " accepts non-false result: " .. outcome, function()
      local calls = 0
      local context = fixture({ [mapping.callback] = function()
        calls = calls + 1
        if outcome ~= "nil" then return outcome end
      end })
      local message = context.run(mapping.id, "executed")
      same(calls, 1)
      assert(not message:find(outcome, 1, true), "Do not expose callback results")
    end)
  end

  for _, invalidCallback in ipairs({ "absent", false, "not a function", {} }) do
    test(mapping.id .. " rejects callback type: " .. type(invalidCallback), function()
      local otherCalls = 0
      local callbacks = { [mapping.other] = function() otherCalls = otherCalls + 1 end }
      if invalidCallback ~= "absent" then callbacks[mapping.callback] = invalidCallback end
      local context = fixture(callbacks)
      context.run(mapping.id, "error")
      same(otherCalls, 0, "Do not fall back to another callback")
    end)
  end

  for _, raised in ipairs({ "PRIVATE /Users/example/secret token=123", setmetatable({}, {
    __tostring = function() error("Do not stringify exception objects", 0) end,
  }) }) do
    test(mapping.id .. " catches " .. type(raised) .. " exception without retry", function()
      local calls = 0
      local context = fixture({ [mapping.callback] = function()
        calls = calls + 1
        error(raised, 0)
      end })
      local message = context.run(mapping.id, "error")
      same(calls, 1, "No retry after an exception")
      same(context.environment.focus, context.originalFocus, "No reset after an exception")
      assert(not message:find("PRIVATE", 1, true), "Hide sensitive exception details")
      assert(not message:find("token", 1, true), "Hide sensitive exception details")
    end)
  end

  test(mapping.id .. " resolves the current callback after load", function()
    local originalCalls, replacementCalls = 0, 0
    local context = fixture({ [mapping.callback] = function() originalCalls = originalCalls + 1 end })
    context.focusValues[mapping.callback] = function() replacementCalls = replacementCalls + 1 end
    context.run(mapping.id, "executed")
    same(originalCalls, 0, "Do not cache callbacks")
    same(replacementCalls, 1)
  end)
end

test("resolves the current global Focus instance after load", function()
  local originalCalls, currentCalls = 0, 0
  local context = fixture({ toggleProof = function() originalCalls = originalCalls + 1 end })
  local replacementValues = {
    state = context.originalFocus.state,
    settings = context.originalFocus.settings,
    schedules = context.originalFocus.schedules,
    toggleProof = function() currentCalls = currentCalls + 1 end,
  }
  local replacement = readOnly(replacementValues)
  context.environment.focus = replacement
  context.run("proof_window", "executed")
  same(originalCalls, 0, "Do not cache the Focus instance")
  same(currentCalls, 1)
  same(context.environment.focus, replacement, "Do not restore an older Focus instance")
end)

for _, unavailable in ipairs({ "absent", false, "not a module", 42, function() end }) do
  test("rejects unavailable Focus: " .. type(unavailable), function()
    for _, mapping in ipairs(mappings) do
      local context = fixture({})
      if unavailable == "absent" then
        context.environment.focus = nil
      else
        context.environment.focus = unavailable
      end
      local original = context.environment.focus
      local output = context.bridge.run(mapping.id)
      assert(output:find('"ok":false,"status":"error"', 1, true), "Focus is unavailable")
      assert(output:find("Focus is not available", 1, true), "Explain missing Focus")
      same(context.environment.focus, original, "Do not replace unavailable Focus")
    end
  end)
end

local invalidIds = {
  "", "unknown", "toggleProof", "previewCountdown", "test_grace_countdown_extra",
  "proof_window ", "PROOF_WINDOW", "proof_window\0", "focus.toggleProof()",
  "proof_window'); os.execute('arbitrary input')", false, true, 42, {}, function() end,
  setmetatable({}, { __tostring = function() error("Do not coerce IDs", 0) end }),
}

for index, id in ipairs(invalidIds) do
  test("rejects unknown or malformed ID " .. index .. " before accessing Focus", function()
    local calls = 0
    local context = fixture({
      toggleProof = function() calls = calls + 1 end,
      previewCountdown = function() calls = calls + 1 end,
    })
    context.run(id, "error")
    same(calls, 0, "Rejected input must not invoke anything")
    context.environment.focus = setmetatable({}, {
      __index = function() error("Rejected input must not inspect Focus", 0) end,
    })
    local output = context.bridge.run(id)
    assert(output:find("Unknown Hammerspoon action.", 1, true))
  end)
end

test("rejects a missing ID", function()
  local context = fixture({})
  context.run(nil, "error")
end)

local function shortcutFixture()
  local context = fixture({
    toggleProof = function() error("Installation must not dispatch actions", 0) end,
    previewCountdown = function() error("Installation must not dispatch actions", 0) end,
  })
  local deletions = {}
  local hotkeys, labels = {}, {}
  local engine, watchers = readOnly({ active = true }), readOnly({ active = true })
  local dictation = context.environment.dictation
  local dictationHotkey = readOnly({ delete = function() error("Dictation hotkey must not be deleted", 0) end })
  local cachedDictation = readOnly({ hotkey = dictationHotkey })
  context.environment.package.loaded["whisper-dictation"] = cachedDictation
  context.focusValues.engine = engine
  context.focusValues.watchers = watchers
  for _, id in ipairs({ "proof_window", "test_grace_countdown", "unknown", "dictation" }) do
    deletions[id] = 0
    local handle = {}
    handle.delete = function(self, ...)
      same(self, handle, "Delete with the handle as self")
      same(select("#", ...), 0, "Delete without extra arguments")
      deletions[id] = deletions[id] + 1
    end
    hotkeys[id] = handle
    labels[id] = id .. " label"
  end
  context.focusValues.hotkeys = hotkeys
  context.focusValues.shortcutLabels = labels

  local function preserved()
    same(context.environment.focus, context.originalFocus, "Preserve the loaded Focus instance")
    same(context.originalFocus.hotkeys, hotkeys, "Do not replace the hotkeys table")
    same(context.originalFocus.shortcutLabels, labels, "Do not replace the labels table")
    same(context.originalFocus.engine, engine, "Do not replace the active engine")
    same(context.originalFocus.watchers, watchers, "Do not replace watchers")
    same(engine.active, true, "Do not stop the engine")
    same(watchers.active, true, "Do not stop watchers")
    for _, id in ipairs({ "test_grace_countdown", "unknown", "dictation" }) do
      same(deletions[id], 0, "Only the allowlisted shortcut may be deleted")
      assert(hotkeys[id], "Keep unrelated handles")
      same(labels[id], id .. " label", "Keep unrelated labels")
    end
    same(context.environment.dictation, dictation, "Do not replace dictation")
    same(dictation.active, true, "Do not stop dictation")
    same(context.environment.package.loaded["whisper-dictation"], cachedDictation, "Do not replace cached dictation")
    same(cachedDictation.hotkey, dictationHotkey, "Do not touch its hotkey")
  end

  return context, hotkeys, labels, deletions, preserved
end

test("import does not delete shortcuts or install automatically", function()
  local context, hotkeys, labels, deletions, preserved = shortcutFixture()
  local environment = context.environment
  local bridge = assert(loadfile("actions.lua", "t", environment))()
  same(type(bridge.install), "function")
  for _, mapping in ipairs(shortcutMappings) do
    same(deletions[mapping.id], 0)
    assert(hotkeys[mapping.id])
    same(labels[mapping.id], mapping.id .. " label")
  end
  preserved()
end)

test("install deletes exactly the legacy shortcut and is idempotent", function()
  local context, hotkeys, labels, deletions, preserved = shortcutFixture()
  context.install("executed")
  for _, mapping in ipairs(shortcutMappings) do
    same(deletions[mapping.id], 1, "Delete each shortcut exactly once")
    same(hotkeys[mapping.id], nil, "Clear successfully deleted handles")
    same(labels[mapping.id], nil, "Clear labels after successful deletion")
  end
  context.install("unchanged")
  for _, mapping in ipairs(shortcutMappings) do same(deletions[mapping.id], 1, "Do not delete again") end
  preserved()
end)

for _, mapping in ipairs(shortcutMappings) do
  for _, failure in ipairs({ "exception", "false", "missing method" }) do
    test("install preserves " .. mapping.id .. " on delete " .. failure, function()
      local context, hotkeys, labels, deletions, preserved = shortcutFixture()
      local failedHandle = hotkeys[mapping.id]
      failedHandle.delete = nil
      if failure ~= "missing method" then
        failedHandle.delete = function()
          deletions[mapping.id] = deletions[mapping.id] + 1
          if failure == "exception" then error("PRIVATE token=123", 0) end
          return false
        end
      end
      local message = context.install("error")
      same(deletions[mapping.id], failure == "missing method" and 0 or 1, "No automatic retry")
      same(hotkeys[mapping.id], failedHandle, "Retain failed handle")
      same(labels[mapping.id], mapping.id .. " label", "Retain failed label")
      assert(not message:find("PRIVATE", 1, true), "Hide deletion exception details")
      preserved()
    end)
  end
end

test("install is unchanged when the handle is absent", function()
  local context, hotkeys, labels, deletions, preserved = shortcutFixture()
  for _, mapping in ipairs(shortcutMappings) do hotkeys[mapping.id] = nil end
  context.install("unchanged")
  for _, mapping in ipairs(shortcutMappings) do
    same(deletions[mapping.id], 0)
    same(labels[mapping.id], mapping.id .. " label")
  end
  preserved()
end)

test("install tolerates an absent hotkeys table without creating state", function()
  local context = fixture({})
  context.install("unchanged")
  same(context.originalFocus.hotkeys, nil)
  same(context.originalFocus.shortcutLabels, nil)
end)

test("install can delete handles when the labels table is absent", function()
  local context, hotkeys, _, deletions = shortcutFixture()
  context.focusValues.shortcutLabels = nil
  context.install("executed")
  for _, mapping in ipairs(shortcutMappings) do
    same(deletions[mapping.id], 1)
    same(hotkeys[mapping.id], nil)
  end
  same(context.originalFocus.shortcutLabels, nil)
end)

test("install resolves current Focus after load", function()
  local context, hotkeys, labels, deletions = shortcutFixture()
  local replacement = readOnly({
    state = context.originalFocus.state,
    settings = context.originalFocus.settings,
    schedules = context.originalFocus.schedules,
    hotkeys = { proof_window = hotkeys.proof_window },
    shortcutLabels = { proof_window = labels.proof_window },
  })
  context.environment.focus = replacement
  context.install("executed")
  same(context.environment.focus, replacement)
  same(replacement.hotkeys.proof_window, nil)
  same(replacement.shortcutLabels.proof_window, nil)
  assert(hotkeys.proof_window, "Do not mutate the old Focus shortcut table")
  same(deletions.proof_window, 1)
end)

test("install reports unavailable Focus without loading it", function()
  local context = fixture({})
  context.environment.focus = nil
  local output = context.bridge.install()
  assert(output:find('"ok":false,"status":"error"', 1, true))
  same(context.environment.focus, nil)
end)

for _, field in ipairs({ "hotkeys", "shortcutLabels" }) do
  test("install rejects malformed " .. field .. " before deleting handles", function()
    local context, _, _, deletions = shortcutFixture()
    context.focusValues[field] = false
    context.install("error")
    for _, mapping in ipairs(shortcutMappings) do same(deletions[mapping.id], 0) end
  end)
end

print(string.format("%d fake Lua tests passed", passed))
