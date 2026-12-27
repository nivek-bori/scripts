# Show impulse gate during proof lockdown

## Cause and requested result
The detector skips all reads while any action is pending. Existing proof lockdown separately catches/removes distractions but only notifies already-active actions, so it never starts the new impulse gate. The gate's floating window already sits above normal proof windows, but there is no gate window to raise.

## Scope
- On a confirmed distraction sighting during existing lockdown, invoke the configured immediate entry actions too; never on clear or unreadable observations.
- Do not reset grace, discard/complete proof, or duplicate an active gate/review.
- Notify old active actions before dispatching/raising the immediate gate so it receives keyboard focus last. When an impulse gate is already active, show the existing one without resetting draft or review.
- Retain floating level on every impulse view.show; proof stays normal. Avoid hswindow() access to Hammerspoon-owned windows.

## Implementation
1. Add an optional lifecycle.onDistractionBlocked callback at end of lifecycle's onBlocked handling. Main wires this after dispatch/runtime/detector are ready: if engine.clockUnavailable() false, dispatch only immediateNames not already in activeActions; show existing immediate panel (if it has show) after other notification handling.
2. Hold lockdown.check's existing checking flag through remove AND onBlocked processing. Clear it on all returns. This prevents synchronous lifecycle activation -> restoreLockdown -> check -> activation recursion. Keep error handling and bounded callbacks. No unknown sighting gets forwarded.
3. Set floating level when showing the impulse window, not only constructing it; normal proof stays below. Do not redesign UI.
4. Regression tests: pending proof + confirmed distraction starts one gate, keeps proof pending, no grace refill, repeated sightings keep same gate/review, clear/unconfirmed does not start, nested check cannot recurse. Paused/preview dispatch stays suppressed. Existing immediate fresh-visit path remains.
5. Run affected trigger suites and impulse view/action suites only. Parent reloads after passing, calls live gate once as user requested showing it, confirms both pending and native window layer order. No fake answer or live review to clear user's requirements.

## Ownership
Helper owns main.lua, trigger/action_lifecycle.lua, trigger/lockdown.lua, relevant trigger tests, action_name_the_impulse/view.lua and its view test. Primary owns plan/docs/native checks/reload. Do not revert others' extensive uncommitted changes. No commits, new dependencies, or production reload by helper.
