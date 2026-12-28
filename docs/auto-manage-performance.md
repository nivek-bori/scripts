# Auto Manage Applications: background work reduction

## Scope

- Preserve the one-second membership, liveness, foreground and timer observations.
- Reuse successful configuration parses only while path and full file stamp match; force authoritative reads before actions and asynchronous completion validation.
- Cache immutable app metadata using NSObject hash/equality, matching NSRunningApplication identity semantics across wrappers.
- Cache known fields independently; retry missing bundle IDs and needed launch identities. Only enabled Quit or Minimize rules require launch identity.
- Build both timing-engine inputs from one observation. Prune absent apps and invalidate lifecycle events and sleep/wake.

## Deterministic verification

- 101 unchanged valid configuration observations: one actual full-read/decode invocation.
- Forced validation, identical atomic replacement, and same-size timestamp edit each add one full read.
- 100 stable app observations: one identity load, one bundle load, 100 liveness checks.
- 100 observations with missing needed identity: 100 identity attempts, one known-bundle load.
- Open-only or disabled rules: no launch-identity query; enabling begins a fresh interval.
- Synthetic checks cover equality across wrapper instances, PID reuse, pruning, invalidation, partial metadata, invalid/missing configuration resets, and existing timing/retry cases.

## Limits and rollout

These counts measure avoided repeated operations, not eliminated wakeups or a whole-machine speedup. Compile and run the standalone Swift tests without starting the monitor. Live window actions and Accessibility permission are separate checks.

Deployment must preserve a rollback copy and update both the bundled extension helper and installed helper. Restarting the monitor resets active intervals under existing behavior. Roll back if the helper restarts unexpectedly or cannot read configuration.
