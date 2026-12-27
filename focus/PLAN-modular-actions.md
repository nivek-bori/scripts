# Focus: explicit actions and time triggers

## Goal and semantics

- Every callable behavior has an explicit action definition: `parameters`, `code`, and optional `outputs`.
- A generic time trigger runs `rule_detector` every second. The detector calls `grace_period` with `is_distraction_open: boolean`, observation time, and optional sighting/status.
- Grace owns its state and seven-minute cumulative allowance. False observations, unreadable tabs, previews, sleep and app switches break the timing stretch without refilling it.
- Expiry calls the selected consequence actions, by default the proof blocker and remove-distraction action (close distractions, Dia profile 2, Notion Just Work).
- Verified live proof calls the explicit grace reset action through an injected callback. Redirect completion, errors, preview verification, stale callbacks, and unrelated scheduled action completion must not refill grace.
- Preserve persisted grace use, pending proof across reload, storage-failure retries, countdown, shortcuts and console entry points. Existing disabled actions remain disabled.

## Architecture

1. Add a small action registry/runtime. Definitions have named parameter schemas, executable `code(parameters)`, optional output documentation, and a narrow explicit `call(name, parameters)` API. Reject unknown actions and invalid required parameter types. No event bus or automatic dependency discovery.
2. Implement `action_rule_detector/action.lua`: injected rule reader and grace call; no own timer or grace state. Return detection status. Every timer tick reaches the action, even outside Dia; browser adapter may cheaply return clear without reading unrelated apps.
3. Implement `action_grace_period/action.lua`: own persisted timing state, reset and countdown behavior. Expose grace observation and reset as action definitions; reset callback is the sole proof-to-grace upward edge. Retain compatibility accessors only for console callers/tests, with timing logic in this module, not a duplicate implementation.
4. Isolate generic pending-action lifecycle from policy: activation, persistence, resume, release retries, notices, and lockdown remain reusable. It must not infer a grace refill from 'all actions released'. Supply explicit completion/result callbacks for verified proof. Activation failure must not count as successful proof.
5. Give existing consequence actions explicit definitions via a shared adapter if appropriate, preserving their current UI/lifecycle implementations. Proof's successful verification must distinguish success from failed startup or retirement. Expose the proof blocker under a clear action name (`require_proof_blocker`, aliasing the existing implementation/storage identity if needed).
6. Add generic interval-trigger support: configured interval + action name + parameters; scheduler owns start/stop only. Keep existing daily schedule functionality as a time trigger invoking selected action definitions.
7. Make `main.lua` the composition root: load dependencies, register definitions, connect detector → grace → selected consequences and verified proof → grace reset. Expose definitions and call API on `focus` for inspecting/extending actions. Keep working console shortcuts. Put new default configuration in an explicit actions/time-triggers structure if feasible; support current config input via a small normalization boundary so saved configurations and existing tests remain meaningful. Avoid maintaining two runtime paths.
8. Document the exact hierarchy, action parameter/output contracts, state ownership, and how to add a new action/time trigger in `ARCHITECTURE.md`.

## Implementation constraints

- Existing working tree has substantial pre-existing additions/deletions. Preserve all unrelated work. Do not commit, reset, reload Hammerspoon, drive apps, or trigger real blockers.
- Keep helpers (browser adapter, views, settings store, input guard) as implementation details; they do not need separate registry entries for every utility method.
- Prefer direct injected calls over complicated graph engines. Existing aliases are compatibility boundaries, not separate implementations.
- Make lifecycle handling robust against repeated expired ticks, failed starts, stale callbacks, storage retry and reload. Grace must remain exhausted until valid reset, and resumed proof must still be able to reset it.
- If proof is disabled, exhaustion remains exhausted (no automatic refill merely because a redirect finished); immediate mode still fires on matching observations. Preserve optional daily actions without granting grace from unrelated completions.

## Acceptance tests (mock Hammerspoon only)

- One-second scheduler invokes detector; stopped scheduler cannot invoke it.
- Detector passes true/false and handles unreadable observations without counting unknown time.
- Grace accumulates only confirmed distraction time, pauses correctly, expires at 420 seconds, persists/reloads, and does not repeatedly start a pending proof.
- Expiry activates proof and redirect through their explicit action definitions; redirect's existing browser/Notion behavior stays covered by its focused suite.
- Good live proof resets grace once; rejected proof, preview, action-start exception, stale completion, and unrelated clock action do not.
- Pending proof resumes and valid completion resets; failed persistence keeps blocking and retries safely.
- Config validation/normalization, existing shortcuts, countdown, daily schedule, and shutdown remain covered.
- Run relevant Lua suites only: new registry/scheduler/grace/detector suites, trigger integration/main/engine suites where changed, proof action tests, redirect tests; no camera/native/meditation verifier suites unless their implementation changes.

## Review

Inspect the actual production call path, not only schema metadata. Confirm no hidden engine-owned grace reset remains, all public actions have parameters/code/output contracts, and the one-second timer is active outside Dia but performs no irrelevant app access. Record test results and any live verification not performed.
