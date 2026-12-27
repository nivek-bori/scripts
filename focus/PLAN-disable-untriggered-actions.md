# Disable saved actions with no active trigger

## Goal

- Remove the current pending meditation check.
- Make a saved action stop being active on startup/reload when no currently enabled trigger can start it, even if it was waiting for user input or background work.
- Keep actions active when at least one currently enabled trigger still selects them.

## Current behavior

- `config.lua` has the schedule master switch off, but its action map still selects `record_20_minute_meditation`.
- `main.lua` loads any saved active action so `trigger/engine.lua` can resume it.
- `engine.start()` resumes every saved action regardless of whether an enabled trigger can start it.
- Saving `config.lua` causes Hammerspoon to reload, so startup is the point where saved activations must be reconciled against current trigger selections.

## Implementation

1. **Make current meditation selection inactive**
   - In `config.lua`, set `time_trigger.actions.record_20_minute_meditation = false`.
   - Preserve the existing schedule settings and other action selections.
2. **Pass only live time-trigger selections to the engine**
   - In `main.lua`, treat a time action as selectable only when `time_trigger.on == true`.
   - Continue loading active actions temporarily so stale saved entries can be safely removed.
3. **Reconcile saved actions before resuming**
   - In `trigger/engine.lua`, derive current selectable action names from the distraction-enabled actions and the enabled schedule's selected actions.
   - During `engine.start()`, release saved actions with no current selectable trigger before calling `resume`.
   - Use the existing `settle()` path so a failed settings write remains pending, retries on upkeep, and keeps lockdown until persistence succeeds.
   - Preserve existing handling for selected saved actions, unknown saved names, actions without `resume`, release origin, and actions selected by both trigger maps.
4. **Update focused regression coverage**
   - `trigger/tests/engine.lua`: replace the old expectation that an unselected saved action resumes; cover a stale selected-on-disabled-schedule action, plus an action that remains selected by another trigger.
   - `trigger/tests/main.lua`: change the saved meditation / disabled schedule case to expect cleanup without resume or lockdown; confirm enabled schedule selections still load and start normally.

## Acceptance checks

- A saved meditation activation with `time_trigger.on = false` and no distraction selection is cleared at startup, not resumed, and does not hold lockdown.
- A saved action selected by the enabled distraction trigger resumes as before.
- A saved action selected by an enabled schedule resumes as before.
- If the saved-state write fails while removing an orphan, existing retry and lockdown protections remain in force.
- Relevant tests: `sh run_tests.sh trigger`.

## Scope

- Edit only `config.lua`, `main.lua`, `trigger/engine.lua`, `trigger/tests/engine.lua`, and `trigger/tests/main.lua`.
- Do not edit the meditation action implementation or other uncommitted work.
