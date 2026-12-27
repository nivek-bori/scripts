-- Isolated fake-canvas checks: no actual desktop windows or blocker state.
local makeNotice = dofile("action_require_progress_proof/success_notice.lua")
local passed, failed = 0, 0
local function check(name, value)
  if value then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL " .. name .. "\n") end
end
local canvases, timers, failAt = {}, {}, nil
local main = { frame = function() return { x = -1440, y = 30, w = 1440, h = 870 } end }
local primary = { frame = function() return { x = 0, y = 24, w = 1000, h = 700 } end }
hs = nil
local notice = makeNotice()
check("construction does not need Hammerspoon", type(notice.show) == "function")
check("missing Hammerspoon is harmless", notice.show() == false)
hs = {
  screen = { mainScreen = function() return main end, primaryScreen = function() return primary end },
  canvas = { windowLevels = { status = 25 }, new = function(frame)
    if failAt == "new" then error("canvas unavailable") end
    local c = { frame = frame, deleted = 0 }
    function c:appendElements(...)
      if failAt == "append" then error("append unavailable") end
      self.elements = { ... }; return self
    end
    function c:level(value) self.windowLevel = value; return self end
    function c:behavior(value) self.behaviors = value; return self end
    function c:clickActivating(value) self.activates = value; return self end
    function c:show() self.visible = true; return self end
    function c:delete() self.deleted = self.deleted + 1; self.visible = false end
    canvases[#canvases + 1] = c
    return c
  end },
  timer = { doAfter = function(delay, fn)
    if failAt == "timer" then error("timer unavailable") end
    local t = { delay = delay, fire = fn, stopped = false }
    function t:stop() self.stopped = true end
    timers[#timers + 1] = t
    return t
  end },
}
check("show succeeds", notice.show())
local c, t = canvases[1], timers[1]
check("top-right placement uses nonzero screen origin", c.frame.x == -92 and c.frame.y == 42)
check("reference dimensions", c.frame.w == 80 and c.frame.h == 66)
check("status level", c.windowLevel == 25)
check("does not activate", c.activates == false)
check("all Spaces and fullscreen", table.concat(c.behaviors, ",") == "canJoinAllSpaces,fullScreenAuxiliary,ignoresCycle")
check("check only, without text", #c.elements == 2 and c.elements[2].type == "segments")
check("black background", c.elements[1].fillColor.hex == "#0A0A0A")
check("border and rounded corners", c.elements[1].strokeColor.hex == "#3D3D3D"
  and c.elements[1].strokeWidth == 1 and c.elements[1].roundedRectRadii.xRadius == 14)
check("green checkmark", c.elements[2].strokeColor.hex == "#8FD5A6" and c.elements[2].strokeWidth == 3)
check("three-second lifetime", t.delay == 3 and c.visible)
t.fire()
check("expiry deletes canvas", c.deleted == 1 and not c.visible)
check("expiry cleans timer", t.stopped)
t.fire()
check("duplicate expiry harmless", c.deleted == 1)
notice.show()
local old, oldTimer = canvases[2], timers[2]
notice.show()
local current, currentTimer = canvases[3], timers[3]
check("replacement cleans previous notice", old.deleted == 1 and oldTimer.stopped)
oldTimer.fire()
check("stale timer cannot dismiss replacement", current.visible and current.deleted == 0)
notice.hide()
check("hide cleans canvas and timer", current.deleted == 1 and currentTimer.stopped)
notice.hide()
check("hide is idempotent", current.deleted == 1)
main = nil
notice.show()
check("fallback primary screen", canvases[4].frame.x == 908 and canvases[4].frame.y == 36)
notice.hide()
for _, point in ipairs({ "new", "append", "timer" }) do
  failAt = point
  local before = #canvases
  check(point .. " failure is harmless", notice.show() == false)
  if #canvases > before then check(point .. " failure cleans partial canvas", canvases[#canvases].deleted == 1) end
end
failAt = nil
primary = nil
check("no screen is harmless", notice.show() == false)
print(string.format("success_notice.lua: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
