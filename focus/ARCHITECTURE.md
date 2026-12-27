# Focus action architecture

## Production call path

```text
One-second interval trigger
└── call("rule_detector")
    ├── Read the active Dia tab when Dia is frontmost
    ├── On a new distracting visit after grace is used up, call("name_the_impulse")
    │   └── Codex accepts a specific, relevant reflection → release the app gate
    └── call("grace_period", observation)
        └── On expiry, call each selected consequence
            ├── remove_distraction
            │   └── Close matching Dia tabs, focus profile 2, open Notion Just Work
            └── require_proof_blocker
                └── Verified live proof → persist release → call("reset_grace_period")

Daily calendar check
└── call("check_clock") → call("fire_clock") → call each daily selection
```

- **Composition** lives in [main.lua](main.lua). The action runtime executes named definitions. Each action receives its dependencies explicitly.
- **Scheduling** lives in [interval_trigger.lua](trigger/interval_trigger.lua). It starts and stops timers and rejects queued callbacks from stopped timers. [engine.lua](trigger/engine.lua) wires suspension, power events and app switching to the scheduler and grace state.
- **Immediate entry actions** are selected in `distraction_trigger.immediate_actions` (or `actions.rule_detector.consequences`). A confirmed new tab/domain or a return after leaving the browser triggers them on the next one-second observation, except that `name_the_impulse` never starts while grace remains. The question pauses grace while pending; answering does not reset accumulated use. Unreadable observations and the question's own focus changes do not create a new visit. A pending question resumes after reload. During proof lockdown, confirmed distraction sightings also dispatch immediate entry actions; an already-active impulse gate is raised without restarting its draft or Codex review. The impulse window stays at floating level above the normal proof window.
- **Detection** lives in [action_rule_detector/action.lua](action_rule_detector/action.lua). Every one-second tick forwards an observation. Outside Dia, the browser adapter checks the frontmost app and returns clear without reading tabs. During a preview, suspension, or lockdown, the detector forwards false without consulting the browser.
- **Grace** lives in [action_grace_period/action.lua](action_grace_period/action.lua). It owns elapsed use, the last confirmed timestamp, expiry dispatch, the countdown, and grace persistence. Consecutive true observations contribute their elapsed interval. False or unreadable observations, action previews, app switches, and sleep interrupt the stretch and preserve the accumulated total.
- **Pending actions** live in [action_lifecycle.lua](trigger/action_lifecycle.lua) and [active_actions.lua](trigger/active_actions.lua). The lifecycle owns activation, resume, release, persistence retry, and lockdown. It forwards explicit results from current activations. The proof-to-grace completion callback lives in the composition root.

## Object boundaries: public and private functions

- **Class-style modules** are supported. A module factory creates an instance, like a Java constructor; its returned table exposes public methods, and closure-local variables/functions hold private state and helpers. Lua enforces this through lexical scope rather than Java access modifiers.
- **Public calls between objects** are allowed in either direction: triggers may call actions, actions may call triggers, and actions may call other actions through their public functions. Pass the required instance or callback explicitly from `main.lua`; do not reach into another object's private state.
- **Ownership** stays with the object that owns the behavior. Grace owns its timing and exposes `allowsImpulse(now)`; the impulse activation path asks that public method instead of duplicating grace calculations.
- **Named action definitions** remain the interface for configuration, console calls, and scheduled dispatch. Internal object-to-object calls do not need a registry wrapper merely to call a public function.
- **Private helpers** remain local until another object actually needs a stable public operation. Avoid inheritance, Java-style boilerplate, or broad rewrites solely to imitate Java syntax.

```text
Grace instance
├── Public: observation.code(parameters), resetAction.code()
├── Public: remaining(), allowsImpulse(now), breakStretch(), stop()
└── Private: used time, current stretch, first-dispatch timestamp, save helper

Trigger / action instance
└── Calls an injected object's public method; private state stays with its owner
```

## Action contracts

- **Registry** [action_registry.lua](action_registry.lua) validates named inputs before executing `code(parameters)`. Each definition has a `parameters` map of `{ type = "…", optional = true }` descriptors and optional `outputs` documentation.
- **Call API** `focus.call(name, values)` executes a definition and returns its result. Omitting `values` supplies an empty table. Unknown actions, undeclared fields, missing required fields, and invalid types raise errors.
- **Inspection** `focus.definitions` contains the callable definitions. Existing console helpers and shortcuts still use their prior names. `focus.actions` and `focus.trigger.remaining()` remain available for legacy callers.

| Action | Parameters | Result |
| --- | --- | --- |
| `rule_detector` | None | Table with `status` and boolean `fired` |
| `grace_period` | `is_distraction_open` boolean, `observed_at_ns` number in monotonic nanoseconds, optional `sighting` table and `status` string | Boolean indicating that consequences were dispatched |
| `reset_grace_period` | None | Boolean indicating that the refill was saved |
| `require_proof_blocker`, `remove_distraction`, `lock_input_temporarily`, `name_the_impulse` | Optional `sighting` table | Boolean indicating successful activation |
| `check_clock`, `fire_clock` | None | Boolean indicating that daily actions were dispatched |
| `fire_distraction` | `url` string | Boolean indicating that the URL matched and its consequences were dispatched |
| `preview_proof`, `toggle_proof`, `show_proof`, `preview_success_notice`, `preview_countdown` | None | Panel result or false when unavailable |

- **Sighting** is the browser adapter's record with `rule`, `url`, `host`, `browser` and, when available, `tabID` and `pid`. Manual or scheduled consequences can omit this context.
- **Completion** uses `release(result)`. A current verified live proof supplies `{ verified = true }`. The lifecycle forwards it once, after the pending action is durably removed. If that write fails, lockdown stays in effect and the lifecycle retries with the same result. A startup failure, stale callback, rejected or preview proof, redirect completion, or unrelated daily action does not refill grace.

## State and timing

| Setting | Owner | Persisted state |
| --- | --- | --- |
| `focus.graceUsed.v1` | Grace action | Nanoseconds used, capped at 600 seconds. Saved periodically, at expiry and when a stretch ends. Failed saves retry on subsequent observations. |
| `focus.launchedPID.v1` | Main | The Hammerspoon process that last loaded Focus, to tell a launch from a reload. |
| `focus.activeActions.v1` | Pending-action store | Active action names, including the storage identity `require_progress_proof` for `require_proof_blocker`. Selected resumable actions survive reload. |
| `focus.timeTrigger.lastDay.v1` | Daily calendar trigger | The last local calendar day the schedule fired. |

- **Exhaustion** persists until reset. A successful activation runs once per uninterrupted confirmed stretch. A failed activation can retry on the next confirmed tick, while a held proof prevents duplicate activation. A new confirmed stretch with zero remaining allowance dispatches immediately. Immediate mode dispatches on every matching observation, with no allowance or countdown.
- **Impulse and grace**: a new impulse requirement never starts while any grace remains; visits then only use grace. The five-second buffer starts when the expiry consequences are first dispatched, and includes exactly five seconds; only a later sighting may start the question. So it never comes before proof or removal. Other immediate entry actions still run once per visit while it is suppressed. Repeated sightings, pauses, retries and new stretches do not restart the buffer; a grace reset clears it. Existing impulse sessions remain active. No timer opens a prompt when the buffer ends.
- **Buffer after reload** starts at construction when grace is used up and an action is still pending. With nothing pending, the question waits for the first visit's consequences.
- **Launch** means a new Hammerspoon process, told from a config reload by the process ID saved in `focus.launchedPID.v1`. A launch uses grace up and saves that. It then reads Dia's active tab once even when another app is in front (Hammerspoon may have opened over it), without ever opening Dia: a listed site dispatches the expiry consequences at once. A read that times out is tried twice more, a second apart. Otherwise the first visit to a listed site dispatches them. A reload changes none of this.
- **Proof window** has two steps, both in [clover.html](action_require_progress_proof/clover.html). Step 1 picks the activity and what it needs; step 2 takes the evidence, with Back in the title bar. Answers and the step live in the page; attachments and the recording live in the action. On step 2, except for Meditation, Cmd+V attaches the copied file or image as evidence, and the window stays up. A live session is locked until Continue first succeeds: [focus_lock.lua](trigger/focus_lock.lua), shared with the impulse question, swallows input outside the window and brings it back when another app takes focus, and Hide and the shortcut do nothing. Going Back does not lock it again; a reload does. The lock is suspended while the impulse question is pending and while the Mac sleeps or is locked, and never blocks input when the page is not usable: a page silent for 5 seconds is reopened. Without Accessibility permission the window still returns to the front, but input is not blocked. For Meditation, [meditation.lua](action_require_progress_proof/meditation.lua) runs the pickers and the eye check in `action_require_progress_proof/meditation/`. Passing it releases proof exactly as Codex's approval does, and saves the recording's end in `focus.meditation.usedUntil.v1` so it cannot be used twice. Hammerspoon stays in the background with no Dock icon. Once step 1 is complete, Cmd+Q, Cmd+W, Cmd+M and Cmd+H in the window hide it and the proof stays pending; they always close a preview. Hiding the window returns to the previous app.
- **Pending gates** pause the detector while held. Ordinary pending actions also enable the distraction-removing lockdown in frontmost Dia or Safari. `name_the_impulse` declares `blocksDistractions = false`: its own input guard blocks switching/interacting with other apps without closing the distracting tab. It sends the reflection and optional distracting host (never the full URL) to the signed-in Codex CLI for semantic review. Only an explicit valid approval releases it; rejection, timeout or review error preserves the draft and allows retry while the gate remains active. Short concrete reflections can pass; bare labels, filler and unrelated content do not. It retries failed completion saves and cancels any outstanding review on stop/reload. Focus does not write reflection text to settings or files; the review uses an ephemeral Codex session. As with other Hammerspoon guards, enforcement depends on Hammerspoon running with Accessibility permission and macOS allowing input interception. Existing proof requirements remain pending until verified. Meditation is an activity inside the proof window: the eye check checks it on this Mac, and Codex never does.
- **Codex completion** uses GPT-6 Luna (low reasoning for impulse, medium for proof) and the bounded JSONL reader in `codex_review/stream.lua` for both impulse and proof reviews. A schema-validated final message followed by `turn.completed` delivers the verdict immediately, before CLI shutdown; a message alone cannot approve. Malformed or incomplete output, failed turns, and nonzero exits before completion fail closed. Cancellation and timeout ignore late events. After successful protocol completion, duplicate events and process cleanup cannot deliver another verdict. The rubrics, attachment content, and review timeouts are unchanged; both invocations disable subagents. The model was selected from three candidates using synthetic text/image approval and rejection checks; `codex_review/tests/benchmark.py --run` explicitly invokes those network tests (ordinary unit suites do not).
- **Proof review standard** for Work: evidence must plausibly show at least 10 minutes of productive work. The work can be on any task; it does not need to match or complete the task named in the proof. For Read, Journal and Learn, evidence must support at least 10 minutes of the named activity; Art and Go have no time minimum.
- **Reload** restores saved use without counting the elapsed time between processes. Shutdown clears timers and invalidates pending callbacks. A verified release waiting for a settings write remains a saved proof requirement on reload and can be verified in the resumed session.

## Configuration and extension

[config.lua](config.lua) still works with its original `distraction_trigger` and `time_trigger` maps. The normalization boundary also accepts this equivalent explicit layout for the core default actions and one-second detector.

```lua
return {
  actions = {
    grace_period = {
      mode = "grace",
      consequences = {
        remove_distraction = true,
        require_proof_blocker = true,
      },
    },
  },
  time_triggers = {
    intervals = { { interval = 1, action = "rule_detector" } },
    daily = {
      on = false,
      at = "14:45",
      days = "weekdays",
      actions = { require_proof_blocker = true },
    },
  },
  rules = {
    { domain = "yahoo.com" },
    { domain = "youtube.com" },
    { domain = "instagram.com" },
    { domain = "webtoons.com" },
  },
}
```

- **Add a stateless action** by registering its definition in `main.lua` before interval validation. For an interactive console experiment, use `focus.registerAction(name, definition)`.
- **Add a pending action** by adding its implementation in `action_<name>/action.lua`, including its name in the composition root and recognized action names, and selecting it in the appropriate map. Implement `activate(sighting, release)`, plus `resume(release)` if it can survive reload. Pass an explicit result only for a meaningful completion.
- **Add an interval** under `time_triggers.intervals` with positive seconds in `interval`, a registered `action`, and optional named `parameters`. The one-second detector is inserted when no detector entry is supplied. An interval may select a consequence independently of the grace or daily maps.
- **Add a daily selection** under `time_triggers.daily`. Set `on = true`, choose `at` and `days`, and enable its action names. The calendar check runs at startup, every 30 seconds by default, and on wake. `fire_clock` dispatches the selection without marking the calendar day.
