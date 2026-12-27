-- Close the listed tabs, switch Dia to its 2nd profile, and open the work page.
local WORK_PAGE = "https://app.notion.com/p/Just-Work-fea353f5c3c8414bbbf3cd178f3f43e4?source=copy_link#2cb95550d2c0804abd57f86b35433b0d"

return function(host)
  local action = { name = "remove_distraction" }

  local function removeAndRedirect()
    local closed = host.distractions.closeAllDiaTabs()
    local focused = host.distractions.focusSecondProfile()
    if closed and not hs.urlevent.openURL((WORK_PAGE:gsub("^https:", "notion:"))) then
      if not hs.urlevent.openURLWithBundle(WORK_PAGE, host.distractions.bundleID) then
        host.log("could not open the Notion work page")
      end
    end
    return focused or closed
  end

  function action.activate(_sighting, release)
    local ok, result = pcall(removeAndRedirect)
    if not ok then print("[focus] remove_distraction failed: " .. tostring(result)) end
    release()                      -- nothing more is required of the user
    return ok and result or false
  end

  return action
end
