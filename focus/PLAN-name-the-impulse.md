# Name the impulse gate

Follow-up: Codex now checks reflection substance and relevance before release; see PLAN-impulse-codex-review.md.

## Requested behavior
- A confirmed distracting rule opens one question, exactly `name the impulse`, immediately (on Focus's next one-second detection tick).
- Require one nonblank text answer; no evaluation, uploads, or saved answer history.
- While pending, prevent interaction with other apps and bring the question forward; answering releases only this gate.
- Extend accumulated distraction grace from 420 to 600 seconds. Existing proof and removal consequences stay selected after grace expiry; answering the impulse question does not refill grace.
- Repeat timing: every return to a distracting site, explicitly confirmed by Kevin on 2026-12-21.

## Implementation
1. Add standalone `action_name_the_impulse/` with action, webview, HTML and focused tests. Match existing soft green UI; accessible labelled input, Continue, Enter submission, inline failure feedback. No hide/close/escape bypass for a pending gate.
2. Use shared input guard plus app activation watcher and health timer. Allow text input and click submission only within question window; swallow app switching/hide/minimize/quit shortcuts, outside clicks, input targeting other processes. Restore focus on app switching. Clean up every owned tap/watcher/timer/window on completion, stop and failed startup. Pending action resumes on reload.
3. Add separate immediate selection to existing configuration/normalization. Load/register action with other lifecycle actions. Distinguish impulse-only pending state from existing distraction-removing lockdown: the gate must not close the tab or start proof before grace expires.
4. Run immediate entry detection before grace observation. Pause grace while question is pending. Preserve an acknowledged entry across its own Hammerspoon focus changes. Trigger repetition follows user's answer. Failed activation retries; unknown observations never masquerade as a confirmed exit.
5. Update allowance constant and timing tests/fixtures coherently to 600 seconds. Preserve saved accumulated use and proof-only reset semantics.
6. Cover blank/nonblank answers, duplicate/stale callbacks, cleanup/resume/failure, input policy, entry detection and no early proof/removal. Run only gate, detector, grace and affected trigger suites.
7. Update architecture docs; change watched config last after checks. Verify actual Hammerspoon startup/runtime if available without killing or replacing unrelated processes. Use isolated webview check rather than locking user's apps as a test.

## Ownership and constraints
- Existing working tree has extensive unrelated changes: do not revert, commit, or clean it.
- Grace helper owns allowance and grace timing tests only, not config.lua or main.lua.
- Primary agent owns gate, composition, detector, lifecycle/config support, documentation and activation.
- No new dependencies, no changes to listed distracting domains or unrelated actions.
