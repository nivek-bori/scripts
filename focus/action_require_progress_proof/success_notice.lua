-- Check-only confirmation after a live proof has been accepted and its block released.
-- Independent of the proof window: closing that window must not dismiss this notice.
local WIDTH, HEIGHT, MARGIN, SECONDS = 80, 66, 12, 3

return function()
  local notice = {}
  local canvas, timer

  function notice.hide()
    local previousCanvas, previousTimer = canvas, timer
    canvas, timer = nil, nil
    if previousTimer then pcall(function() previousTimer:stop() end) end
    if previousCanvas then pcall(function() previousCanvas:delete() end) end
  end

  function notice.show()
    notice.hide()
    local ok = pcall(function()
      local screen = hs.screen.mainScreen() or hs.screen.primaryScreen()
      local frame = screen:frame()
      local c = assert(hs.canvas.new({
        x = frame.x + frame.w - MARGIN - WIDTH, y = frame.y + MARGIN,
        w = WIDTH, h = HEIGHT,
      }))
      canvas = c -- retain immediately, so partial construction failures can be cleaned up
      c:appendElements({
        type = "rectangle", action = "strokeAndFill",
        frame = { x = 0.5, y = 0.5, w = WIDTH - 1, h = HEIGHT - 1 },
        roundedRectRadii = { xRadius = 14, yRadius = 14 },
        fillColor = { hex = "#0A0A0A", alpha = 1 },
        strokeColor = { hex = "#3D3D3D", alpha = 1 }, strokeWidth = 1,
      }, {
        type = "segments", action = "stroke",
        coordinates = { { x = 28, y = 33 }, { x = 36, y = 41 }, { x = 52, y = 25 } },
        strokeColor = { hex = "#8FD5A6", alpha = 1 }, strokeWidth = 3,
        strokeCapStyle = "round", strokeJoinStyle = "round",
      })
      c:level(hs.canvas.windowLevels.status)
        :behavior({ "canJoinAllSpaces", "fullScreenAuxiliary", "ignoresCycle" })
        :clickActivating(false)
        :show()
      timer = assert(hs.timer.doAfter(SECONDS, function()
        if canvas == c then notice.hide() end -- a superseded timer cannot dismiss a newer notice
      end))
    end)
    if not ok then notice.hide() end
    return ok
  end

  return notice
end
