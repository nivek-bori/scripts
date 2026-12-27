# Focus proof window · make it show up, with Hide (phase 3)

Read `../PLAN.md` first: its ground rules, model and contracts apply here. Phases 1 and 2 (the restructure and its integration) are finished and accepted when you start.

**You own (may edit):** in this folder `view.lua`, `clover.html`, `action.lua`, `tests/view.lua`, `tests/action.lua`, `tests/clover.swift`, and the two new files `tests/live_window.sh` and `tests/live_window.lua`; outside it, **only** the menu-bar part of `../main.lua` and the matching checks in `../trigger/tests/integration.lua` and `../trigger/tests/main.lua`. Everything else is read-only.

## 1. What Kevin decided

The proof window **stays on top until he presses a Hide button**. It comes back when he hits a distraction, presses ⌃⌥⌘T (or ⌃⌥⌘F), or picks it from the menu bar.

## 2. Why the window never shows (measured on this Mac: Hammerspoon 1.1.1, macOS 15.7.4)

The panel is not broken. It is created, loads, and renders correctly every time. It is simply **underneath the app Kevin is using**, and the code meant to bring it forward cannot do so.

Measured in an isolated Hammerspoon running the real blocker (settings, Dia and input stubbed):

| Observation | Evidence |
| --- | --- |
| The live panel is on screen but covered. | `visible=true`, page loaded, heading rendered. Window order front to back: `Notion (level 0) │ Hammerspoon: Focus proof (level 0) │ Dia │ Blob`. |
| The test shortcut did nothing visible while a proof was live. | With a live proof, `preview()` returns `false` and only tries to focus the live panel, which stays behind as above. |
| Activating Hammerspoon before the window is visible does not bring it forward. | `view.lua` calls `app:activate(true)` and only then `window:show()`. Hammerspoon is a background (accessory) app with no visible window at that moment; it does not become frontmost, and a normal-level window is ordered in behind the active app. |
| `hs.application.open("Hammerspoon", 1)` (the preview path) is harmful. | It, and `launchOrFocusByBundleID`, open the **Hammerspoon Console**, which takes keyboard focus instead of the panel (`document.hasFocus()` false, console open). |
| `webview:hswindow()` freezes Hammerspoon. | 1571 ms per call (an accessibility call into its own process). `focusWindow` calls it on every focus, so opening took 4–5 s and every redirect blocked the main thread, and with it the input tap. |
| What works. | Window at **floating** level + `show()`: on top of every app in 8 ms, with no activation needed. Then `hs.focus()`: 10 ms, Hammerspoon becomes frontmost and the page has keyboard focus (`document.hasFocus()` true). No console. |

## 3. `view.lua`

1. Delete `focusWindow` and everything it uses: `hs.application.get`, `hs.application.open`, `app:activate`, `app:isFrontmost`, `window:hswindow()`, `native:focus()`, `native:raise()`, the `waitForActivation` parameter, the 0.2 s timer. When you are done `view.lua` contains **no** `hswindow`, and its only use of `hs.application` is `frontmostApplication()` (item 3).

2. Add:

   ```lua
   -- Hammerspoon is a background app: a normal-level window opens underneath the app in use, and
   -- activating Hammerspoon before its window is visible does nothing. So float first, then focus.
   -- Never use hs.application.open/launchOrFocus (they open the Hammerspoon Console) or hswindow()
   -- (it freezes Hammerspoon for about 1.5 s) here.
   local function present(window)
     window:level(hs.drawing.windowLevels.floating)
     window:show()
     hs.focus()
   end
   ```

3. `open()`:
   - `:level(hs.drawing.windowLevels.floating)` for **both** preview and live (live uses `normal` today);
   - after `window:html(html)`, unless a capture is using another window (item 5): `tucked = false; present(window)`;
   - then one re-assert timer in `instance.focusTimer`: `hs.timer.doAfter(0.8, …)`. When it fires, and only if `current == instance`, the panel is not tucked away (item 6), no capture is using another window, and `hs.application.frontmostApplication()` is not Hammerspoon (compare its `pid()` with `hs.processInfo.processID`; this call is cheap), call `present(window)` once more. This covers the work page or a closing menu taking focus a moment after the panel opens. It runs once per window, never repeats, and is stopped wherever `instance.focusTimer` is stopped today (`discard`, the `closing` callback).

4. `view.focus()` keeps its guards and the frame re-centring, then sets `tucked = false` and calls `present(current.window)`. No timer. The trigger calls this each time it blocks a distraction, and the test shortcut and the menu call it while a proof is live, so it must stay cheap: no blocking calls.

5. Captures that put another window in front. Today only `screenshot` hides the panel. A floating panel would also cover the file picker and the photo window, which are normal-level windows of the helper apps. So for `busy` in `screenshot`, `photo`, `upload` (`captureUsesOtherWindow`):
   - on entering any of them: `instance.window:hide()`;
   - on leaving, to any state that is not one of the three: `present(instance.window)` unless the panel is tucked away;
   - `view.focus()` and the re-assert timer do nothing while one is in progress (as `view.focus()` already does).

   `record` keeps the panel visible (it holds the Finish and Cancel buttons). Leave the existing `flush` rule for `screenshot` as it is.

6. **Hide.** Keep a module-level `tucked` flag (false at start, reset to false by `view.close()` and by a fresh `open()`).
   - New `view.hide()`: when there is a current window, `current.window:hide()`, `tucked = true`, and stop the re-assert timer. Safe to call before the first render and when already hidden.
   - While tucked: `view.render` keeps sending snapshots to the page (so it is up to date when it returns) but never shows the window; only `view.focus()` brings it back.
   - `validMessage`: accept `{ action = "hide" }` (no other keys) **only when the window is not a preview**. Pass it to `dispatch` like the other simple actions.

7. Nothing else changes: the bridge, the policy and navigation callbacks, `closeOnEscape(preview)`, the `closing` handling, `view.close()`, and the lazy creation all stay.

## 4. `clover.html`

Add a Hide button to the live title bar, inside `#blocked` after the text, so it is hidden together with it in preview (the preview keeps its close button):

```html
<span class="window-status" id="blocked" hidden>
  <svg class="icon" aria-hidden="true"><use href="#shield"/></svg>Distractions blocked
  <button class="hide-button" id="hide" type="button"
          title="Hide this window. It comes back when you open a distraction, press ⌃⌥⌘T, or pick it from the menu bar.">Hide</button>
</span>
```

- Style it in the Clover Soft language already in the file: a small text button, `height: 28px`, `padding: 0 10px`, `margin-left: 4px`, `border: 1px solid #bacdb9`, `border-radius: 7px`, `background: var(--surface)`, `color: var(--accent)`, `font-size: 12px`, `font-weight: 650`; hover `#edf5eb`; it gets the page's existing `:focus-visible` outline. It must not change the title bar's height (47px) or push the other items around at 642px wide; at the narrow breakpoints it may wrap nothing: let the `Distractions blocked` text shrink away (`@media (max-width: 400px)` hide the text, keep the shield and the button).
- Script: `get("hide").addEventListener("click", () => { if (bridge && state && state.preview !== true) bridge.postMessage({action: "hide"}); });`. Post it **directly**, not through `send()`: `send()` locks the controls until the next render, and no render follows a hide.
- The button is never disabled, including while Codex is checking or a recording is running.
- No other change to the page. In particular add no reset control.

## 5. `action.lua`

- The view must now also have `hide`: add it to the required view methods.
- `dispatch`: add `hide = { action = true }` to the allowlist and handle it **before** the busy check, next to `closePreview`: for a live session, `pcall(view.hide)` and return `true`; for a preview session return `false`. Hiding changes nothing else: the session, its stage, any running review, capture or recording carry on.
- New `action.show()`: when a live session exists, `pcall(view.focus)` and return `true`; otherwise `false`.
- Leave `activate` and `resume` exactly as they are. In particular an open session must keep taking over the new `release` (a fix from the integration phase).
- `onDistractionBlocked` and `preview()` already call `view.focus()` for a live session, which now brings a hidden panel back. Check that they do, and change nothing there.
- Reword the message a preview opens with, which still speaks of a "pending marker" that no longer exists: `Preview · nothing is blocked or saved. Real blocks pause while this window is open.` Update the tests that match the old wording.

## 6. `../main.lua` (menu bar only)

Phase 1 left the menu construction in one small local function. Change only that part:

- Build the menu each time it is opened (`menu:setMenu(function() … end)`):
  - while a proof is live (`focus.actions.require_progress_proof` exists and its `isActive()` is true): first item `{ title = "Show Focus proof", fn = <focus.showProof> }`, then the existing `Test Focus proof UI` item with `disabled = true`;
  - otherwise the existing single item, unchanged.
- Title and tooltip: `Focus proof` / `Proof of progress is pending. Click to show it.` while a proof is live; `Focus Test` / the existing tooltip otherwise. Update them from `focus.engine.onChange` (the hook phase 1 provides; set it before `engine.start()` so the title is right after a restart with a live proof) and once at start.
- Add `focus.showProof()`: returns the proof action's `show()`, or `false` when the action is not loaded.
- The hotkeys stay as they are: while a proof is live, `focus.preview()` returns `false` and brings the live panel forward.

## 7. Tests

`tests/view.lua`: update the fake `hs` so the suite enforces the fix.

- `hs.application` exposes only `frontmostApplication` (returning an object whose `pid()` the test controls); any other key raises: `setmetatable({ frontmostApplication = … }, { __index = function(_, key) error("view must not use hs.application." .. key) end })`.
- The fake window's `hswindow` raises `error("view must not call hswindow()")`.
- `hs.focus` counts calls; the fake window records every `level`, and counts `show` and `hide`.
- The timer fake accepts delays `0` and `0.8` only.

Checks (keep every existing check that still applies):

1. Live open and preview open: level `floating`, `show()` once, `hs.focus()` once, one 0.8 s timer pending.
2. Re-assert: firing the timer with another app frontmost presents again; with Hammerspoon frontmost it does nothing; after `view.close()` or an OS close it is stopped and firing it does nothing; it does nothing while tucked or during a capture.
3. `view.focus()`: re-centres, floating, `show()`, `hs.focus()`, no timer; safe before the first render; does nothing during `screenshot`, `photo`, `upload`.
4. Captures: entering `screenshot`, `photo` or `upload` hides; leaving presents (show + focus); `record` never hides; opening while one of the three is already busy does not present.
5. Hide: a `hide` message from a live page reaches `dispatch`; from a preview page it is rejected; a `hide` message with extra keys is rejected; `view.hide()` hides, sets no level, and stops the timer; renders while tucked still reach the page (`evaluateJavaScript` called) but call neither `show` nor `hs.focus`; `view.focus()` brings it back; `view.close()` then a new render opens presented, not tucked.

`tests/action.lua`: the fake view gains `hide`. Add: `dispatch({action="hide"})` on a live session calls `view.hide` once, returns `true`, and changes nothing in the session, including while `busy` is `review` and `record`; on a preview it returns `false`; `hide` with an extra key is rejected; `show()` focuses the view for a live session and returns `false` otherwise; `onDistractionBlocked` after a hide focuses the view; a view without `hide` is rejected.

`tests/clover.swift` (it loads the real page in an off-screen WebKit view; nothing appears on screen; run it with `swift action_require_progress_proof/tests/clover.swift` from the repository root): add checks that in a live snapshot `#hide` is visible inside the title bar, the title bar is still 47px high, and clicking it posts exactly `{action: "hide"}` and leaves the form controls enabled; in a preview snapshot `#hide` is not visible. Keep its existing checks passing.

`../trigger/tests/integration.lua` and `../trigger/tests/main.lua`: the fake views gain `hide`; update the menu checks for the dynamic menu (idle: one item, title `Focus Test`; with a live proof: `Show Focus proof` first and the test item disabled, title `Focus proof`; after release: back to idle), and check that `Show Focus proof` and `focus.showProof()` call the view's `focus`.

Run: `sh run_tests.sh action_require_progress_proof trigger`.

## 8. Live check (isolated, required)

The unit tests cannot see a real window. Add `tests/live_window.sh` and `tests/live_window.lua`, built exactly like `../trigger/tests/live_smoke.sh` and `.lua` from phase 2 (read them first and reuse their structure: refuse to run when Hammerspoon is running; private `mktemp -d /tmp/focus-live-XXXXXX` directory; `-MJConfigFile` override; `SENTINEL` and kill switch; in-memory `hs.settings`; fake `hs.osascript.applescript`, `hs.urlevent`, `hs.eventtap.new`, `hs.reload`; log file; watchdog; `EXIT` and `os.exit()`; directory removed afterwards). If `pgrep -x Hammerspoon` prints something, skip and report; do not stop it.

Kevin is using this Mac while you work, and each run puts the panel on his screen for a few seconds. Run the script **at most five times in total**, each under 40 seconds. Take no full-screen screenshots.

`live_window.lua` wraps `hs.webview.new` before loading `main.lua` and keeps the object it returns, so it can evaluate JavaScript in the page. It never calls `hswindow()`.

| Scenario (script argument) | Steps |
| --- | --- |
| `preview-live` | Empty in-memory settings; load `main.lua` with the default config through `options.config`. After 1.5 s: time `focus.preview()`; 1.5 s later run the checks (expect the `Preview` label). Close it by evaluating `document.getElementById('close').click()`. 1 s later: time `focus.fire("https://www.youtube.com/watch?v=x")`; 1.5 s later run the checks (expect `Distractions blocked`). Then the Hide steps below. |
| `resumed` | In-memory settings start with `focus.activeActions.v1 = { version = 1, names = { "require_progress_proof" } }`. Time the loading of `main.lua`. 2 s later run the checks (expect the feedback `Please describe the activity again to resume verification.`, and the menu title `Focus proof`). Then `focus.preview()` must return `false`; 1 s later run the checks again. |

Hide steps (in `preview-live`, after the live checks), each followed 0.6 s later by its check:

1. Evaluate `document.getElementById('hide').click()` → the panel is **not** on screen (no on-screen `Focus proof` window owned by Hammerspoon in `hs.window.list()`), the proof is still active in the in-memory settings, and the lockdown is still on.
2. Call `focus.actions.require_progress_proof.onDistractionBlocked()` → on top again.
3. Hide again, then `focus.showProof()` → on top again.
4. Hide again, then `focus.preview()` → returns `false`, on top again.

The checks, logged as `PASS`/`FAIL` lines:

1. **On top.** In `hs.window.list()` (front to back), the first entry whose `kCGWindowLayer` is 0 or 3 is owned by Hammerspoon, is named `Focus proof`, and has layer 3. Log the first five such entries either way.
2. **Rendered.** `evaluateJavaScript` returns `document.readyState == "complete"`, the heading `Choose your focus`, and the label or feedback the scenario expects.
3. **No freeze.** The timed call took under 500 ms.
4. **No console.** `hs.console.hswindow() == nil`.
5. **Keyboard focus** (report only, do not fail: Kevin may click elsewhere mid-run): `document.hasFocus()`.
6. **Looks right** (once per scenario, for the live panel): find the panel's `kCGWindowNumber` in `hs.window.list()`, save `hs.window.snapshotForID(id)` as a PNG in the private directory, and copy it out to `/tmp/focus-proof-window-<scenario>.png` before the directory is removed. Then **look at the image yourself**: the pale-green Clover Soft panel, fully drawn, with `Distractions blocked` and the `Hide` button in the title bar, nothing clipped or overlapping. Capture that window only. Leave the two PNGs in `/tmp` for the planner and name them in your report.

## 9. Acceptance

1. `sh run_tests.sh action_require_progress_proof trigger` passes, with the new checks.
2. `swift action_require_progress_proof/tests/clover.swift` passes.
3. `grep -n "hs.application.open\|launchOrFocus\|hswindow\|:activate(" action_require_progress_proof/view.lua` prints nothing.
4. The live check passes checks 1 to 4 in both scenarios and all four Hide steps; check 6 looked right to you. Report check 5 as observed.
5. `pgrep -x Hammerspoon` prints nothing when you finish (unless it was already running when you started), and no `/tmp/focus-live-*` directory is left.
6. You edited only the files this plan allows.

## 10. Report back

Reply with: the diffs of `view.lua`, `action.lua` and the menu part of `main.lua`; the changed part of `clover.html`; the output of acceptance checks 1 to 3; the `PASS`/`FAIL` lines and the window-order lines from each live run; what you saw in each window snapshot and their paths; every deviation from this plan and why; anything you could not verify.
