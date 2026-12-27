# Auto Manage Applications: multi-rule implementation plan

## Scope and worker boundaries

- **Implementation location:** `/Users/kevinboriboonsomsin/tmp/blob/auto-manage-6c7bf953/worktree`, branch `feat/auto-manage-multiple-rules`, baseline `118b940`.
- **Source reviewed:** `src/config.ts`, `src/manage-applications.tsx`, `src/service.ts`, Swift configuration/engines/monitor/main, `tests/main.swift`, package/build configuration, README, and the existing Hammerspoon maximize module.
- **TS worker:** configuration, migration, Raycast navigation/actions/reactivity, focused TS tests.
- **Swift worker:** configuration decoding, independent Quit/Minimize states, monitor eligibility/logging, existing Swift tests. Preserve current Auto Open semantics while adapting its data access.
- **Hammerspoon worker:** existing `scripts/hammerspoon shortcuts/hammerspoon/maximize-on-launch.lua`; retain its returned filter and shared JSON configuration. Do not add a second maximize executor to Swift.
- **Integration owner:** review worker changes, documentation, validation, local installation, and copy only changed task files back to the original repository. The original application directory is untracked; preserve unrelated local files. No new code comments.

## Shared JSON contract — final

```json
{
  "apps": {
    "com.example.app": {
      "quit": { "enabled": true, "minutes": 30 },
      "minimize": { "enabled": true, "minutes": 5 },
      "open": { "enabled": false, "minutes": 15 },
      "maximize": { "enabled": true }
    }
  }
}
```

```ts
type TimedRule = { enabled: boolean; minutes: number };
type AppSettings = {
  quit: TimedRule;
  minimize: TimedRule;
  open: TimedRule;
  maximize?: { enabled: boolean };
};
type Config = { apps: Record<string, AppSettings> };
type TimedRuleName = "quit" | "minimize" | "open";
type RuleName = TimedRuleName | "maximize";
```

- **No version or wrapper:** keep the current path and top-level `apps` object.
- **Defaults:** three disabled timed rules, each retaining 15 minutes; omitted Maximize uses the legacy name fallback. Allocate fresh nested objects or update immutably.
- **Validation:** nonempty bundle ID, required timed rule objects, strict boolean `enabled`, finite positive minutes no greater than `Number.MAX_VALUE / 60` / `Double.greatestFiniteMagnitude / 60`. Optional Maximize, when present, requires a boolean. Reject Quit and Open both enabled; both disabled is valid.
- **Duration compatibility:** retain fractional/arbitrary historical intervals, including 30 minutes. Keep the existing 1–15 minute picker; the example does not authorize expanding it.
- **Swift equivalent:** `TimedRule: Decodable, Equatable`; `AppSettings` with three timed rules and optional Maximize rule. Runtime action enums contain only the relevant executable actions, not legacy `none`.

## Migration and persistence

- **Readers support legacy `{mode, minutes}`:** normalize `none`, `quit`, `minimize`, and `open` in memory. Copy the historical minutes to all three timed rules, enabling only the named legacy mode; `none` leaves all three disabled. Leave Maximize omitted unless explicitly supplied.
- **No automatic complement during migration:** disabled/minimize-only apps must not acquire Auto Open or Auto Quit.
- **Legacy Maximize names:** `Blob`, `Notion`, `Dia`, `Whiteboard`, `Grok Build`.
- **Omission is meaningful:** missing app or missing Maximize flag → name fallback; explicit `false` → disabled even for a fallback name.
- **UI resolution:** use `getApplications()` once and `defaultSettingsForApplication`/an equivalent small helper to compute the effective Maximize state. Match names consistently with Hammerspoon; use application name rather than assuming a localized label equals the legacy name. Preserve the original app name alongside display text.
- **Read-only loading:** do not rewrite configuration, install defaults, or turn omitted fields into explicit false merely by opening the UI.
- **Per-app edit:** save a fully specified rule object for that app, resolving its omitted Maximize value from its application name. Other entries retain omitted Maximize semantics; preserve all stored bundle IDs, including uninstalled/unlisted apps and disabled legacy apps.
- **Invalid data:** surface the error and preserve disk contents. Distinguish legacy records from new records; do not repair malformed new rules by defaulting them.
- **Writes:** retain atomic temporary-file replacement and current file permissions. Keep read/change/reread/conflict checking; compare all fields including optional Maximize, not the old `mode/minutes` pair. Rebase onto the latest full file so edits to other apps survive.
- **Concurrency limit:** the current double-read is optimistic, not a filesystem transaction. Do not claim cross-process atomic read/modify/write; avoid adding a locking subsystem for this refactor.

## Toggle and interval operations

| Action | Result |
|---|---|
| Toggle Quit | `quit.enabled = !quit.enabled`; `open.enabled = !quit.enabled` using the new Quit value |
| Toggle Open | `open.enabled = !open.enabled`; `quit.enabled = !open.enabled` using the new Open value |
| Toggle Minimize | Flip only `minimize.enabled` |
| Toggle Maximize | Flip effective Maximize value and persist an explicit flag |
| Set timed interval | Change only that rule's minutes; preserve enabled flags and every other interval |

- **Preserve intervals:** disabling or complementing a rule never resets its minutes.
- **Intentional consequence:** after toggling either Quit/Open, exactly one is enabled. The specified UI cannot return that pair to both disabled; preserve both-disabled legacy/default state until interaction and flag this consequence rather than adding an unrequested action.

## Raycast UI

- **Application Enter:** push a rule list with exactly `Auto Quit`, `Auto Minimize`, `Auto Open`, `Auto Maximize`, in that order. Remove mode cycling.
- **Rule Enter:** toggle in place; keep selection/navigation stable. A leading checked/unchecked icon communicates enabled state without adding disabled-row accessory text.
- **Accessories:** enabled timed rule → its interval, such as `5min`; disabled rule → no accessory; Maximize → no interval.
- **Cmd+Enter:** on Quit/Minimize/Open, push the existing interval picker with `shortcut={{ modifiers: ["cmd"], key: "return" }}`. Also allow changing a disabled rule's saved interval. Maximize has no interval action.
- **Picker:** identify both app and rule in its title, mark the current choice when available, and pop only after a successful save. An out-of-range legacy interval remains stored when the picker is cancelled.
- **Parent summary:** one accessory string with a single `Auto ` prefix; include enabled rules only. Use stable order Minimize, Quit, Open, Maximize to match `Auto minimize 5min, quit 30min, maximize`. All disabled → no summary.
- **Reactivity across pushes:** do not pass a one-time settings snapshot and assume rerendering the parent refreshes an already-pushed target. Give parent/rule/picker views the same stable command-scoped configuration store and subscribe with `useSyncExternalStore` (a small local store, no new dependency). Publish immutable snapshots after writes and load/retry; each view selects by bundle ID/rule. Keep one shared mutation guard. Dispose subscriptions on unmount.
- **Errors:** failed writes keep the visible saved state and show a toast in the active view; do not rely solely on replacing the hidden parent with an error detail. Initial load failures retain the existing retry screen.
- **Accessibility:** preserve existing Minimize request/status behavior. Hammerspoon owns Maximize's permission; do not claim the Swift helper's permission enables Hammerspoon. Any Maximize-specific status integration depends on the integration decision.

## Independent Swift timing

- **Quit/Minimize key:** `(ProcessIdentity, ruleKind)`, where identity remains PID plus launch timestamp. State stores only that rule's settings, background start, completion, and retry deadline; do not compare entire `AppSettings` for timer reuse.
- **Due action:** carries identity, bundle ID, rule kind, and the matching timed settings. Recording completion/retry touches that key only.
- **Synchronization:** create state for each enabled Quit/Minimize rule of each process. Preserve unchanged rule states; enabling/changing one interval restarts only that rule. Disabling drops only its state. Editing Maximize/Open or a disabled interval must not restart an unchanged active sibling.
- **Activation:** reset both background-rule states for the activated process. Preserve current resets for unknown frontmost app, sleep/wake, invalid/missing config, process exit, PID reuse, service restart, and backward clock movement.
- **Monitor revalidation:** retain configuration stamp, current process identity, frontmost, current due-action membership, and pre-window checks. Compare the relevant rule, not full app settings. A file replacement may defer the current batch until the next tick without resetting unchanged timers.
- **Simultaneously due:** deterministic order Minimize then Quit for the same process, with eligibility checked again before each action. Minimize failure must not suppress a due Quit; avoid a dictionary iteration deciding behavior.
- **Failures:** retain one graceful Quit attempt per inactive interval, even when refused; never force quit. Minimize retries at most once per minute. Key failure suppression by process plus rule so one rule's result cannot hide another's failure.
- **Auto Open, current behavior:** continue tracking absence by bundle ID, using only `open.enabled/minutes`; unrelated rule edits do not restart absence. Preserve running-app exclusion, hidden/nonactivating launch options, pending-open deduplication, and retry floor `max(60, minutes * 60)`.
- **Async Open completion:** revalidate its matching rule before recording a result. A stale completion must not overwrite a new absence episode after disable/re-enable; if necessary, give each absence state an internal generation token carried by `DueOpen`, without adding persistent fields.

## Hammerspoon Maximize

- **Reuse existing module:** retain the returned `hs.window.filter` because the user's linked setup unsubscribes it before reload.
- **Subscription:** one `hs.window.filter.new(true)` with `windowCreated`; keep processing existing matching windows on initial module load as the current subscription does.
- **Eligibility:** read the shared JSON on the new-window event and again inside the delayed callback. Resolve bundle ID settings; explicit Maximize flag wins, otherwise use the original five names.
- **Behavior:** preserve the 0.3-second delay, window-ID re-resolution, standard/visible/not-fullscreen/screen guards, and `maximize()` rather than macOS fullscreen. Do not add a polling loop or reload all Hammerspoon for settings edits.
- **Errors:** missing config can use legacy fallback; malformed/unreadable existing config should skip the action rather than accidentally treating an explicit disabled flag as absent. Never write config from this module.
- **Toggle semantics:** disabling before the delayed callback prevents its maximize. Event-only configuration reads apply newly enabled settings on future window events; toggling on does not immediately sweep already-open windows. Only add such a sweep if the pending clarification requires it.

## Focused verification and handoff

1. **TS contract tests:** all four legacy modes; none/minimize do not enable the opposite; saved arbitrary/fractional intervals survive; missing versus false Maximize; malformed fields; legacy/new mixed apps; unlisted apps survive writes; toggle truth table; interval isolation; exact summary strings.
2. **Swift tests:** adapt `tests/main.swift` assertions to action keys, not just process identities. Add simultaneous Minimize 5/Quit 30, independent edits/completion/retries, activation resetting both, unchanged timers across Maximize edits, both-disabled migration, per-rule eligibility, and parity with TS config fixtures. Retain existing numeric boundary, file-stamp, lifecycle, and Open tests.
3. **Lua checks:** all five fallback names, explicit false override, configured app outside the fallback list, disabling during 0.3-second delay, closed/nonstandard/hidden/fullscreen/no-screen windows, invalid JSON, and returned-filter unsubscribe/reload behavior. Verify existing-window handling on module load.
4. **UI check in Raycast:** app → four rows; repeated Enter updates the visible child immediately; Quit/Open complement; Cmd+Enter edits only one rule; pop updates both child and parent; disabled interval retained; failed save does not pop or display unsaved data.
5. **Build checks:** TypeScript typecheck, existing standalone Swift configuration/timing test executable, and `npm run build` in the worktree. Do not launch the live monitor merely to run pure tests. Run actual Quit/Minimize smoke checks only with disposable applications after integration.
6. **Installation:** after agreed behavior is complete, use `npm run install:local`; build alone does not update the installed extension. Review changed task files before copying them back. Keep config support path and LaunchAgent identity stable. Update README/package descriptions to describe independent rules and the Maximize/Hammerspoon dependency.

## Confirmed behavior and important concerns

- **User confirmed:** Auto Maximize runs on app launch; Auto Open has its own interval. Reuse the existing Maximize new-window handling and retain Auto Open's timed absence behavior.
- **Maximize terminology:** the supplied integration target preserves new-window plus initial-existing-window behavior, which is broader than app-launch-only. Immediate effects when toggling on and actual Hammerspoon availability remain integration considerations.
- **Name fallback:** names are the compatibility source, not guessed bundle IDs. UI and Lua must agree for the five existing apps; renamed/localized apps need explicit stored flags once edited.
- **No blanket migration:** enabling a complementary rule on load or replacing omitted Maximize with false would silently change existing behavior.
- **Verification status:** this document is a source-based plan only; no application implementation, build, test run, live configuration edit, installation, or Hammerspoon reload was performed for it.
