# Set the Focus grace period to seven minutes

## Goal
Change `grace_trigger`'s fixed total allowance from 5 to 7 minutes (420 seconds) across all listed distractions. Keep it fixed in code, not configurable. Preserve counting across sites/visits, pause semantics, persistence, and reset-on-completion behavior.

## Implementation
1. `trigger/grace_trigger.lua`: set the limit to `420 * 1e9`, update the module comment and remaining-time example.
2. Update the independent countdown `FULL_NS` preview default in `trigger/grace_countdown.lua` to 420 seconds as well; the live countdown uses `trigger.remaining()`, but the no-argument preview has its own full-duration constant.
3. Update focused tests (`trigger/tests/triggers.lua`, `trigger/tests/integration.lua`, `trigger/tests/main.lua`, `trigger/tests/grace_countdown.lua`, and `trigger/tests/live_countdown.lua` where applicable) so 419 seconds does not fire, 420 fires, `remaining()` begins at 420 seconds, countdown starts at 7:00, and cross-site/persisted/reset cases retain their existing meaning.
4. Update current descriptions in `config.lua`, `PLAN.md`, `trigger/PLAN.md`, and `trigger/PLAN-grace-countdown.md` from five to seven minutes. Leave unrelated 5-minute limits (for example, setup timeouts) unchanged.
5. Run only the relevant trigger tests and `git diff --check`.

## Live activation
A proof action is currently active. Do not reload Hammerspoon while it may contain unsaved answers. The source will use seven minutes after the next safe Hammerspoon reload; report that the running trigger has not been reloaded if the proof remains active.

## Ownership
Worker: `trigger/grace_trigger.lua`, relevant trigger tests and Focus docs/config comment. Parent: review, final suite, memory update, live-state check. Preserve other work; do not stage or commit.
