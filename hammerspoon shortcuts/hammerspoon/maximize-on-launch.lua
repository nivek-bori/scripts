-- Maximize new windows from selected applications without entering macOS
-- fullscreen. Add application names exactly as macOS reports them.
--
-- To use from ~/.hammerspoon/init.lua:
--   require("maximize-on-launch")
-- require caches modules; reload this module after editing the app list.

local maximizeApps = {
  "Blob",
  "Notion",
  "Dia",
  "Whiteboard",
  "Grok Build"
}

local windowFilter = hs.window.filter.new(maximizeApps)

windowFilter:subscribe(hs.window.filter.windowCreated, function(win)
  if not win or not win:isStandard() or win:isFullScreen() then
    return
  end

  local id = win:id()
  if not id then return end

  -- Resolve it again after layout settles in case the window was closed.
  hs.timer.doAfter(0.3, function()
    local current = hs.window.get(id)
    if current and current:isStandard() and current:isVisible()
        and not current:isFullScreen() and current:screen() then
      current:maximize()
    end
  end)
end, true) -- Also process matching windows already open when the module loads.

return windowFilter
