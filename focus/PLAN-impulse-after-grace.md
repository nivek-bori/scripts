# Impulse buffer after grace expiry

## Required behavior

- Grace expiry immediately runs the configured proof/removal consequences.
- A new `name_the_impulse` requirement is suppressed at expiry and for elapsed time `<= 5 seconds`; it becomes eligible only for `> 5 seconds`.
- Visits while grace remains retain the existing impulse behavior. Other actions, pending impulse sessions, review state, and manual UI raising are unchanged.
- The buffer is measured from grace exhaustion, not each lockdown sighting, a paused observation, or a new browser stretch. Resetting grace clears it.
- With exhausted grace restored on reload, begin a conservative five-second buffer at construction; the old monotonic expiration timestamp is not persisted.

## Implementation

1. `action_grace_period/action.lua` owns a private exhaustion timestamp and the fixed five-second constant.
   - Accept `host.now` for initialization when restoring exhausted use; main supplies `hs.timer.absoluteTime`.
   - Set the timestamp once when an observation reaches exhausted use, before persistence/expiry callbacks, so synchronous callbacks see the buffer.
   - Keep the timestamp across clear/unconfirmed observations, pauses, new stretches, and dispatch retries. Clear it on reset.
   - Expose `grace.allowsImpulse(now)` as a public policy query. It returns true in immediate mode and during unexpired grace; after exhaustion it requires `now - exhaustedAt > 5e9`.
   - Because entry actions run before grace observations, if a live stretch would exhaust its remaining allowance at `now`, the query must return false so the observation can expire grace on that same tick. Do not mutate use or fire consequences in this query. For restored exhaustion without a supplied clock (unit callers), initialize the timestamp on first observation/query.
2. `main.lua` gates only new `name_the_impulse` activations inside its existing registered action definition, using `grace.allowsImpulse(hs.timer.absoluteTime())`.
   - Forward-declare `grace` before registering definitions, assign its instance later, and pass the clock.
   - Existing active impulse sessions bypass this new-activation guard.
   - This one guard covers detector entry, lockdown callbacks, configured consequences and direct runtime calls. No new dispatcher or generic policy framework.
3. Regression tests:
   - Grace unit tests: before expiry, expiry, 4.999 s, exactly 5 s, 5 s + 1 ns; repeated sightings/pauses do not restart the buffer; reset removes it; reload with exhausted use; immediate mode; dispatch callback sees suppression; projected exhaustion before entry dispatch.
   - Main integration tests: natural expiry still starts proof/removal, same-tick and <=5 s lockdown sightings do not activate impulse, >5 s sighting does; other immediate actions are unaffected; active gates aren't restarted; a new detector entry on the exhaustion tick cannot postpone proof by opening impulse. Adapt the existing resumed-proof case to wait beyond its startup buffer.
4. `ARCHITECTURE.md`: document the buffer and class-style object boundaries: module factories create instances, returned methods are public APIs, closure-local functions/state are private, triggers/actions may call each other's public functions through injected references. The registry is the named external/configured action interface, not a prohibition on object-to-object calls. No Java emulation or unrelated refactor.

## Validation and scope

- Run only grace-action and affected trigger/main tests, plus detector tests if implementation changes it.
- Use mocked Hammerspoon; do not invoke Codex reviews or real browser blocking for tests.
- Preserve the substantial unrelated dirty/untracked workspace. Do not commit, delete, or revert it.
- Parent handles architecture documentation, review, and applying the validated code to the running instance if available.
