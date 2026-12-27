# Focus · triggers and actions

> Current configuration direction (2026-12-17): use `distraction_trigger = { trigger, actions }` and `time_trigger = { on, at, days, actions }`, with independent action booleans for each trigger. See `PLAN-trigger-action-maps.md`; older sections describing a top-level `trigger`/`actions` or one clock action are historical.

> Current proof UI (2026-12-17): only `action_require_progress_proof` remains. The old two-stage five-question action was retired; older phases below are historical and must not be used to restore it. Saved legacy requirements migrate to the one-stage action. See `PLAN-remove-legacy-proof.md`.

This is the shared reference for the restructure. Every helper reads this file first, then the plan for its own part:

| Phase | Part | Plan | Owns (may edit) |
| --- | --- | --- | --- |
| 1, in parallel | Trigger and wiring | `trigger/PLAN.md` | `trigger/` (except `tests/integration.lua`, `tests/live_*`), `main.lua` |
| 1, in parallel | Proof action on the new contract | `action_require_progress_proof/PLAN-contract.md` | `action_require_progress_proof/` except `view.lua`, `clover.html` |
| 1, in parallel | The three smaller actions | `action_remove_distraction/PLAN.md`, `action_lock_input_temporarily/PLAN.md`, `action_require_five_question_plan/PLAN.md` | those three folders |
| 2 | Integration and acceptance | `trigger/PLAN-integration.md` | `trigger/tests/integration.lua`, `trigger/tests/live_smoke.*`, plus small contract fixes anywhere (each one reported) |
| 3 | Proof window that never shows | `action_require_progress_proof/PLAN-proof-window.md` | listed in that plan |

Phase 1 helpers work at the same time in this one folder. **Stay inside what you own.** If another part's file looks wrong to you, do not edit it: say so in your report. The contracts in section 4 are what lets the parts fit together, so implement them exactly and do not extend them.

## 0. Ground rules (all helpers)

1. Work only inside `/Users/kevinboriboonsomsin/Github/scripts/focus`. Never edit anything under `~/.hammerspoon/`. The planner repoints the loader at the end.
2. Never run `defaults write` or `defaults delete` for `org.hammerspoon.Hammerspoon`, and never let a live run call the real `hs.settings`.
3. Never launch Hammerspoon with Kevin's real configuration. Only phases 2 and 3 launch Hammerspoon at all, and only the isolated way their plans describe. Phase 1 helpers never launch it.
4. Never send AppleScript to Dia or Safari, never open the camera, never start a real input tap, never run `codex`. Tests use fakes.
5. Do not stage or commit anything (`git add`, `git mv`, `git commit`, `git stash` are all off limits). Leave the work as plain uncommitted files.
6. Lua 5.4 as shipped in Hammerspoon 1.1.1. No new dependencies. Keep every behaviour these plans do not mention.
7. Do not edit `camera.m`, `build_camera.sh`, `native/main.swift` or `native/build.sh`. An edit changes their modification time, forces a rebuild of the signed helper apps, and makes macOS ask for camera permission again.
8. Never add a reset-to-default control anywhere.
9. Run only the suites for the code you changed: `sh run_tests.sh <folder>`. No Lua is installed on this Mac; `run_tests.sh` builds a small runner with clang against Hammerspoon's headers. It runs every `*.lua` in `<folder>/tests/` except `console.lua` and `live_*.lua`, from the repository root, so tests use paths relative to the root.
10. The disk has under 4 GB free. Create no large files, and remove scratch files you make under `/tmp`.
11. Every Lua file starts with a one- or two-line comment saying what it is for. Prefer small files that read top to bottom. Replace every `[diaFolder]` log prefix you meet in a file you own with `[focus]`.

**The originals.** The files were already moved into the new layout (see section 2), so several files you own currently hold the *old* code under a new name, as raw material. An untouched copy of everything as it was before the move is at `/tmp/focus-backup-604674ce/original/focus/` (`blocker/`, `specific_block/`, `scratch_pad/`). Read the originals from there, because another helper may be rewriting the moved copy while you read. Do not delete that folder.

## 1. Decisions Kevin made

| # | Decision |
| --- | --- |
| D1 | The proof window stays on top until he presses a **Hide** button. It comes back when he hits a distraction, presses ⌃⌥⌘T, or picks it from the menu bar. (Phase 3.) |
| D2 | `grace_trigger` allows **7 minutes in total across all listed sites**. The allowance starts over each time the actions it started have been completed. |
| D3 | The two older actions stay, as action folders, **off by default**: the 90-second input lock (`lock_input_temporarily`) and the earlier five-question proof (`require_five_question_plan`). |
| D4 | One `config.lua` at the top of the folder, **applied automatically when he saves it**. |
| D5 | The proof left pending from before is **cleared**. The planner already removed it from Hammerspoon's settings. The new code never reads the old key. |

Also from his request: Blob is not a distraction; only what `config.lua`'s `rules` list is one; a configuration must name a trigger and switch on at least one action.

## 2. Layout

```
focus/
├── config.lua                          ← the file Kevin edits: trigger, actions, rules   (written, final)
├── main.lua                            ← entry point Hammerspoon loads; reads config, wires trigger and actions
├── run_tests.sh                        ← runs the Lua suites (written, final)
├── PLAN.md
├── trigger/
│   ├── immediate_trigger.lua           ← fires the moment a listed distraction is seen
│   ├── grace_trigger.lua               ← fires after 7 minutes of listed distractions in total
│   ├── grace_countdown.lua             ← small top-right window showing the time left of the allowance
│   ├── engine.lua                      ← the loop: look → ask the trigger → activate actions → lock down
│   ├── distractions.lua                ← what is a distraction right now: rules, reading Dia/Safari, removing a tab
│   ├── active_actions.lua              ← which actions are active, saved in Hammerspoon settings
│   ├── lockdown.lua                    ← while any action is active: remove distractions on sight, block input to them
│   ├── input_guard.lua                 ← keyboard and mouse interception
│   ├── config_check.lua                ← validates config.lua
│   └── tests/
├── action_remove_distraction/          ← close the listed tabs, switch Dia to its 2nd profile, open the work page
├── action_require_progress_proof/      ← keep distractions blocked until Codex verifies proof of progress
├── action_lock_input_temporarily/      ← lock keyboard and mouse for 90 seconds and suggest other things to do
└── action_require_five_question_plan/  ← the earlier proof: five planning questions, then evidence
```

Each action folder has `action.lua` and `tests/`. Where the moved files came from:

| Now | Was | State |
| --- | --- | --- |
| `main.lua` | `blocker/blocker.lua` | old code, to be rewritten |
| `trigger/distractions.lua` | `blocker/triggers.lua` | old code, to be rewritten |
| `trigger/lockdown.lua` | `blocker/proof_guard.lua` | old code, to be rewritten |
| `trigger/input_guard.lua` | `blocker/input_guard.lua` | keep; log prefix only |
| `trigger/tests/integration.lua` | `specific_block/tests/integration.lua` | old test, rewritten in phase 2 |
| `action_remove_distraction/action.lua` | `blocker/dia_action.lua` | old code, to be rewritten |
| `action_lock_input_temporarily/action.lua` | `blocker/timed_action.lua` | old code, to be adapted |
| `action_require_five_question_plan/action.lua`, `codex_answer_schema.json` | `scratch_pad/prompt_action.lua`, `scratch_pad/codex_answer_schema.json` | old code, to be adapted |
| `action_require_progress_proof/*` | `specific_block/*` | old code; `PLAN.md` there is now `PLAN-clover-soft.md` |
| `action_require_progress_proof/evidence_file.lua`, `codex_solution_schema.json` | `scratch_pad/` | moved, final |
| `action_require_progress_proof/photo_camera/` | `scratch_pad/camera_capture.lua`, `camera.m`, `build_camera.sh`, `.gitignore`, `.build/` | moved, final, do not edit |
| `run_tests.sh` | `specific_block/tests/run.sh` | adapted, final |

## 3. The model

```
            ┌──────────────── trigger/ ────────────────┐
 Dia tab →  distractions.look()  →  <chosen trigger>.observe()  → fire
                                                              │
                              for each action switched on in config.lua
                                                              ▼
                                  action.activate(sighting, release)
                                                              │
        active_actions remembers it ◄───────────────────────┘
                 │
     any action still active?  ── yes ──►  lockdown: every listed distraction is
                 │                         removed on sight, with no grace, and the
                 no                        active actions are told (onDistractionBlocked)
                 ▼
     trigger.reset(), normal watching ◄── an action calls release() when the user
                                          has done what it requires
```

- An action is **active** from `activate` until it calls `release()`. `remove_distraction` releases straight away, so by itself it never causes a lockdown. The other three hold it until the user has done what they require.
- What is active is saved in Hammerspoon's settings. On reload or restart, an action resumes only if a currently enabled trigger can still start it; otherwise its saved activation is cleared, even if it was waiting for user input or background work. If clearing the saved state fails, the block remains active while the engine retries the save.
- A distraction is only what `rules` lists. There is no list of blocked apps anywhere. Blob is never blocked, minimised or redirected.
- An action that is switched off and not active is **not loaded at all**.

## 4. Contracts (implement exactly)

### 4.1 `config.lua` (already written; do not change)

```lua
return {
  trigger = "grace_trigger",              -- or "immediate_trigger"
  actions = {
    remove_distraction = true,
    require_progress_proof = true,
    lock_input_temporarily = false,
    require_five_question_plan = false,
  },
  rules = { { domain = "yahoo.com" }, { domain = "youtube.com" }, { domain = "instagram.com" }, { domain = "webtoons.com" } },
}
```

The known names, in the order actions run when the trigger fires:

```lua
local TRIGGERS = { "immediate_trigger", "grace_trigger" }
local ACTIONS  = { "remove_distraction", "lock_input_temporarily", "require_five_question_plan", "require_progress_proof" }
```

An action's name is its folder name without `action_`.

`config.lua` may also hold `shortcuts = { test_proof_window = { "ctrl", "alt", "cmd", "p" }, … }`: the hotkeys for trying the interfaces (see `trigger/PLAN-shortcuts.md`).

### 4.2 Sighting

Every place that passes "the distraction that was seen" uses this plain table:

```lua
{ rule = <the rule table from config>, url = "https://…", host = "www.youtube.com",
  tabID = "…" or nil, browser = "dia" | "safari", pid = <browser pid> }
```

### 4.3 A trigger: `trigger/<name>.lua`

Returns `function(memory) -> trigger`. A trigger owns timing and nothing else, and makes no Hammerspoon calls (the engine passes the clock), so it is trivially testable. `memory` is `{ load = function() -> number|nil, save = function(number) end }`, or `nil`; a trigger may use it to keep a number across reloads.

| Member | Meaning |
| --- | --- |
| `trigger.name` | The file name without `.lua`. |
| `trigger.observe(sighting, nowNs) -> boolean` | Called on every look. `sighting` is the table from 4.2, or `nil` when no listed distraction is in front or watching is paused (preview open, Mac asleep, Dia not in front). Return `true` to fire now. |
| `trigger.unconfirmed()` | Called instead of `observe` when the browser could not be read this time. That stretch must not count for or against the user. |
| `trigger.reset()` | The actions this trigger started have all been completed. Start over. |
| `trigger.remaining()` | Optional. Nanoseconds of allowance left, for the countdown window. Only `grace_trigger` has it. |

### 4.4 An action: `action_<name>/action.lua`

Returns `function(host) -> action` (the proof action also takes a second, test-only `deps` argument).

`host` is `{ distractions = <trigger/distractions.lua, 4.5>, inputGuard = <trigger/input_guard.lua>, log = function(fmt, ...) end, view = <injected view or nil> }`.

| Member | Required | Meaning |
| --- | --- | --- |
| `action.name` | yes | For example `"remove_distraction"`. |
| `action.activate(sighting, release)` | yes | The trigger fired. Start doing what the action does. Call `release()` once the user has done what the action requires, or straight away if nothing is required or the action could not start. |
| `action.resume(release)` | no | Hammerspoon restarted while this action was active. Without it, the engine releases the action at once. |
| `action.onDistractionBlocked(sighting)` | no | This action is active and lockdown just blocked a distraction. `sighting` is `nil` when a browser could not be read. |
| `action.setNotice(text)` | no | Lockdown or saving has a problem (`text`), or it cleared (`nil`). |
| `action.stop()` | no | Hammerspoon is shutting down or reloading: close windows, stop timers and helpers. **Must not release.** |
| `action.preview()`, `action.isPreviewing()` | no | A harmless trial of the action's interface. While any loaded action is previewing, the trigger does not fire. |

`release() -> boolean` is made by the engine, one per activation. It is idempotent. `true`: the trigger has recorded the action as no longer active. `false`: that could not be saved; the action is still active, and the engine keeps retrying the save by itself every 2 seconds. An action with an interface may tell the user and let them try again; an action without one need do nothing.

### 4.5 `trigger/distractions.lua`

Returns `function(rules, log) -> distractions`.

| Member | Notes |
| --- | --- |
| `rules`, `bundleID` (`"company.thebrowser.dia"`), `safariBundleID` (`"com.apple.Safari"`) | `rules` is the list from config. |
| `hostOf(url)`, `matches(host, domain)`, `findRule(host)` | As in the original `triggers.lua`. |
| `readDia() -> ok, url, raw, tabID`, `readSafari() -> ok, url` | The original AppleScripts. |
| `look() -> sighting, status` | Looks only when Dia is the frontmost app. `status` is `"distraction"` (with a sighting), `"clear"` or `"unconfirmed"`. |
| `lookAt(app) -> sighting, status` | For lockdown: `app` is the frontmost `hs.application`; handles Dia and Safari; any other app is `nil, "clear"`. |
| `remove(sighting) -> boolean` | Dia: close every listed tab. Safari: blank the tab. |
| `closeAllDiaTabs() -> boolean` | Close every listed tab in every Dia window and profile. `true` when at least one closed. |
| `closeTab(url, tabID)`, `asString(s)` | As in the original `dia_action.lua`. |

### 4.6 `trigger/input_guard.lua`

Unchanged from the original: `Guard.start(shouldBlock) -> tap | nil, message` and `Guard.isHealthy(tap)`. `shouldBlock(event, kind)` returns `true` to swallow the event.

### 4.7 Settings keys

| Key | Owner | Shape |
| --- | --- | --- |
| `focus.activeActions.v1` | `trigger/active_actions.lua` | `{ version = 1, names = { "require_progress_proof" } }` (sorted array) |
| `focus.graceUsed.v1` | `main.lua`, for `grace_trigger`'s `memory` | a number of nanoseconds |
| `focus.pendingProof` | `action_require_five_question_plan` only | its saved plan, as today |
| `focus.countdownPosition.v1` | `trigger/grace_countdown.lua` | `{ x = …, y = … }`, where the countdown window was dragged to |

Nothing reads or writes `specific_block.pendingProof.v1` any more.

### 4.8 The console handle

`main.lua` publishes the global `focus` (and `diaFolder = focus` for old habits): `focus.config`, `focus.engine`, `focus.trigger`, `focus.actions` (name → loaded action), `focus.distractions`, `focus.debug`, `focus.status()`, `focus.fire(url)`, `focus.preview()`, `focus.testOpen()`, `focus.test()`, `focus.testLive(delay)`. Details in `trigger/PLAN.md`.
