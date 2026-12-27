# remove_distraction · plan

Read `../PLAN.md` first: its ground rules, model and contracts apply here. This is phase 1, done by the same helper as `../action_lock_input_temporarily/PLAN.md` and `../action_require_five_question_plan/PLAN.md`.

**You own:** this folder. **Original:** `/tmp/focus-backup-604674ce/original/focus/blocker/dia_action.lua` (`action.lua` here currently holds that old code).

## What it does

When the trigger fires: close the listed tabs in Dia, switch Dia to its 2nd profile, and open the work page. Nothing is asked of the user, so it releases straight away and never holds a lockdown by itself.

## `action.lua`

Replace the contents. The tab-closing code (`asString`, `closeTab`, `listTabsScript`, `closeTabsScript`, `closeMatchingTabs`) is **not** in this file any more: the trigger owns it as `host.distractions.closeAllDiaTabs()`. `minimizeBlob` is deleted for good: Blob is not a distraction.

```lua
-- Close the listed tabs, switch Dia to its 2nd profile, and open the work page.
local WORK_PAGE = "<the same URL as in the original>"

return function(host)
  local action = { name = "remove_distraction" }

  local focusSecondProfileScript = string.format([[ …the original script, unchanged… ]], host.distractions.bundleID)

  function action.focusSecondProfile()
    -- the original body; its two log lines use the "[focus]" prefix and host.log
  end

  function action.activate(_sighting, release)
    local closed = host.distractions.closeAllDiaTabs()
    local focused = action.focusSecondProfile()
    if closed and not hs.urlevent.openURL((WORK_PAGE:gsub("^https:", "notion:"))) then
      if not hs.urlevent.openURLWithBundle(WORK_PAGE, host.distractions.bundleID) then
        host.log("could not open the Notion work page")
      end
    end
    release()                      -- nothing more is required of the user
    return focused or closed
  end

  return action
end
```

Wrap the work before `release()` in `pcall` so that `release()` is called even if an AppleScript call raises; print the error with the `[focus]` prefix. No `resume`, `stop`, `preview` or `setNotice`.

## `tests/action.lua` (fake `hs` and a fake `host`)

- `activate` calls `host.distractions.closeAllDiaTabs()` once, runs the profile script with Dia's bundle id, and calls `release` exactly once.
- The work page is opened only when a tab was actually closed; when the `notion:` open fails it falls back to `openURLWithBundle`; when nothing closed, neither is called.
- `release` is still called when `closeAllDiaTabs` raises.
- Return value is `focused or closed` for the four combinations.
- The file contains no `cloud.blob`, `minimizeBlob`, `closeMatchingTabs` or `diaFolder`, and never calls `hs.application.get`.

## Acceptance

`sh run_tests.sh action_remove_distraction` passes. `grep -n "Blob\|blob\|diaFolder" action_remove_distraction/action.lua` prints nothing.
