# Per-trigger action maps

## Requested configuration
Replace the current top-level `trigger` and `actions` fields with `distraction_trigger`, containing the selected trigger kind and a boolean action map. Keep the time schedule, but replace its single `action` name with a boolean action map containing every action:

```lua
distraction_trigger = {
  trigger = "grace_trigger",
  actions = { remove_distraction = true, require_progress_proof = true,
    lock_input_temporarily = false, record_20_minute_meditation = false },
},
time_trigger = {
  on = false, at = "14:45", days = "weekdays",
  actions = { remove_distraction = false, require_progress_proof = false,
    lock_input_temporarily = false, record_20_minute_meditation = true },
},
```

The time trigger's `on` remains the schedule master switch; each action map independently chooses what that trigger starts. Preserve existing defaults: the distraction trigger remains grace based with its same enabled actions, the time schedule remains off at 14:45 weekdays, and meditation remains the selected action when that schedule is switched on. Missing known action keys mean false. Unknown names and non-boolean values fail validation. Require at least one action enabled across the two maps so a valid config does something.

## Implementation plan
1. **Config shape and validation** (`config.lua`, `trigger/config_check.lua`, `trigger/tests/config_check.lua`): allow only `distraction_trigger`, `time_trigger`, `shortcuts`, `rules`; validate the distraction trigger dictionary (`trigger` + `actions`) and time trigger dictionary (`on`, `at`, `days`, `actions`); validate each map against the shared known action list; recognize all actions for either trigger; preserve validation order and clear actionable errors. Validate real config. Do not migrate a stale top-level config silently.
2. **Shared registry and wiring** (`main.lua`, `trigger/tests/main.lua`): use one `ACTIONS` list. Load the union of actions enabled by either trigger plus previously active actions. Pass the selected distraction actions to `engine.enabled`, the selected time actions as `engine.clockActions`, and the schedule separately as `engine.clock`. Existing shortcut/menu behavior for proof and meditation must continue based on whether each action is loaded, including when loaded only by one trigger. `focus.status()` reports distraction trigger kind and enabled actions; clock status remains.
3. **Engine behavior** (`trigger/engine.lua`, `trigger/tests/engine.lua`, `trigger/tests/integration.lua`): schedule firing marks the day once, then activates every selected time action with no sighting. Manual `fireClock()` starts that same set without marking the day. A disabled schedule creates no clock. Preserve action deduplication, lockdown, retries, resume, and grace refill semantics: an action activated by the distraction trigger contributes to grace reset after the final release; a clock-only action does not. When the same action is selected by both sources and one activation is already active, preserve the source of its original activation. Wake/start polling and timer behavior remain.
4. **Schedule module** (`trigger/time_trigger.lua`, `trigger/tests/time_trigger.lua`): keep it concerned with date/time only. Remove or replace its singular `action` member so no API implies one selected action. Tests should confirm weekday/time behavior is unchanged.
5. **Documentation and plan notes**: update active config docs/examples that currently describe one top-level trigger/action map and one clock action. Historical plan files may remain historical; add a clear note at the top of `PLAN.md` linking to this plan so later work follows the new shape.
6. **Validation**: run focused config, main, engine, integration, and time-trigger tests, then the trigger suite once. Inspect `config.lua`, diffs, and `git diff --check`. The configuration is watched by live Hammerspoon, so make the final config edit only after code and tests pass; saving applies the new configuration. Preserve active proof/meditation state.

## Ownership
Worker: `trigger/config_check.lua`, `trigger/engine.lua`, `trigger/time_trigger.lua`, `main.lua`, relevant `trigger/tests/*.lua`, and active documentation outside `config.lua`. Do not edit `config.lua` or `PLAN.md`.
Parent: plan, `config.lua` after worker completion, final focused tests/review, safe activation if live state allows. Do not stage or commit.

## Acceptance
- Both trigger maps can independently select any supported action, including meditation under distractions and proof/removal/lock actions on the clock.
- The time trigger can activate multiple configured actions together.
- The checked-in config retains current behavior and validates.
- Relevant and trigger test suites pass; runtime loads the new config without losing pending blocks.
