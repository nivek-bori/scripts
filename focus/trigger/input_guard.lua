-- Shared keyboard and mouse interception for focus actions.
local Guard = {}
local types = hs.eventtap.event.types
local blockedEvents = {}
for _, name in ipairs({
  "keyDown", "keyUp", "flagsChanged", "systemDefined",
  "mouseMoved", "scrollWheel", "gesture", "quickLook",
  "leftMouseDown", "leftMouseUp", "leftMouseDragged",
  "rightMouseDown", "rightMouseUp", "rightMouseDragged",
  "otherMouseDown", "otherMouseUp", "otherMouseDragged",
  "tabletPointer", "tabletProximity",
}) do
  if types[name] then blockedEvents[#blockedEvents + 1] = types[name] end
end

function Guard.start(shouldBlock)
  if hs.eventtap.isSecureInputEnabled() then
    return nil, "Focus · Secure Input is active. The lock could not start."
  end

  local tap
  local ok, enabled = pcall(function()
    tap = hs.eventtap.new(blockedEvents, function(event)
      local kind = event:getType()
      if kind == types.systemDefined and event:systemKey().keyCode == nil then return false end
      return shouldBlock(event, kind)
    end)
    if not tap then return false end
    return tap:start():isEnabled()
  end)
  if ok and enabled then return tap end
  if tap then tap:stop() end
  if not ok then print("[focus] " .. tostring(enabled)) end
  return nil, "Focus · Input lock could not start. Check Hammerspoon’s Accessibility access."
end

function Guard.isHealthy(tap)
  return tap:isEnabled() and not hs.eventtap.isSecureInputEnabled()
end

return Guard
