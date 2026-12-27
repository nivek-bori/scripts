# Focus Codex Latency Plan

## Goal and scope
- Reduce time from Submit/Verify to a valid verdict in both `action_name_the_impulse/review.lua` and `action_require_progress_proof/review.lua`.
- Measure actual elapsed time; report observed improvement without promising 100x or subsecond network inference.
- Preserve rubric, fresh semantic decisions, attachment content, JSON schema, fail-closed validation, cancellation, and timeout behavior.
- Keep changes in this repository; preserve existing uncommitted work. Do not reload Hammerspoon, touch saved gates, or change global Codex configuration.

## Measurement
1. Use synthetic impulse and proof submissions only, through the same CLI arguments and rubrics as production.
2. Capture elapsed seconds, exit status, verdict, token usage when available, and non-sensitive model/config metadata. Do not expose model reasoning or credentials.
3. Compare current launch configuration against explicit low reasoning effort and reduced irrelevant startup context. Keep the current model unless a model change is approved.
4. Include positive, negative, and instruction-injection cases; verify a representative image submission if image handling changes.

## Implementation
1. Inspect installed CLI capabilities, then choose only supported per-invocation options that improve measured latency.
2. Avoid global settings, premium service tiers, result caching, speculative uploads, and approval shortcuts. Do not weaken tool restrictions or evidence requirements.
3. Candidate context tuning is `project_doc_max_bytes=0` and `--enable skip_host_skill_discovery`, both invocation-local. Keep only if the benchmark shows materially reduced context/startup. Apply the same launch tuning to both reviewers; add `--no-subagents` to proof to match impulse. Prefer small explicit argument changes over a persistent process manager unless measurements show startup dominates.
4. Extend existing reviewer tests to enforce required launch isolation and tuning; keep lifecycle and validation coverage.
5. Run only affected action suites plus the connected trigger integration test if launch/response changes affect it.

## Completion
- Review diffs against pre-edit snapshots, preserve other work, and leave files uncommitted.
- Report measured baseline and tuned latency, sample count, verdict results, and whether live Hammerspoon is running the change.

## Measured findings (2026-12-21)
- CLI 0.179.0. Synthetic, ephemeral calls on the existing signed-in account; no live gates touched.
- Pilot impulse specific: baseline 3.904s, low 4.045s; pilot bare-label rejection: 5.166s versus 4.254s. Both verdicts matched. Pilot rubric whitespace differed from production.
- Exact proof lobby rejection: baseline 4.347s, low 6.528s. Exact valid SGF approval: 4.874s versus 4.633s. Both verdicts matched. One sample per variant/case, not a statistical speed claim.
- Low + skipped project/skill context: 5.723s and 8,765 input tokens. No demonstrated gain; do not ship the experimental context flag.
- Task-specific base-instruction trial: 5.352s and 5,264 input tokens. Reduced input size but did not demonstrate a latency improvement; do not ship it.
- Do not switch the model or premium service tier without the user's decision.
- Existing action suites passed before changes; no production reviewer changes have been made.

## Selected implementation: deliver completed streamed reviews
- Measured impulse event times: thread started 0.057s; turn started 0.700s; final verdict 3.314s; successful `turn.completed` 3.322s; process exited 4.077s. Removing shutdown waiting saves 0.755s in this sample (18.5% of total). Network/model time remains.
- Add `--json` to both invocations and `--no-subagents` to proof. Keep model, reasoning effort, rubric, schema, evidence and timeouts unchanged.
- Add a shared bounded JSONL reader at `codex_review/stream.lua` with `new(validate, done)` returning `push(chunk)` and `finish(exitCode, stdout)`. `done(result, kind)` occurs once. `kind` is `failed` or `invalid` on errors.
- Keep up to 128 KiB of streamed output in memory only to distinguish aggregate final stdout from a final remainder. Process complete JSONL lines as they arrive. Cap each accumulated stream at 128 KiB. Invalid JSON, oversized output, turn.failed/error events, missing/invalid final verdict, or exit without successful completion fails closed.
- Accept only an `item.completed` event whose item type is `agent_message`, validated with the existing review's validResult, followed by `turn.completed`. Multiple final messages replace the pending verdict, including invalidation if malformed. No approval from text alone or an unfinished turn.
- The explicit successful protocol event is the completion boundary; after it, process teardown and later duplicate/exit callbacks cannot change the delivered decision. This deliberately replaces process-exit success as the delivery boundary. Do not terminate an already completed process; let cleanup finish naturally.
- Hammerspoon streaming callback signature is `(task, stdout, stderr)`, must return true, and may be called after the exit callback with nil task. The exit callback's stdout may contain aggregate output; skip its already streamed prefix before parsing a remainder. Ignore late stream/exit callbacks after terminal delivery or cancellation.
- Retain existing review lifecycle ownership: completion stops timeout once; timeout/cancel terminate an active process and suppress late callbacks. Launch failures still return nil/error.
- Existing fake task APIs must support `(executable, exitCallback, streamCallback, args)`. Existing callback helpers can deliver successful JSONL through final stdout to exercise fallback; add explicit streaming-before-exit checks for both reviews.
- Tests: shared reader split records/UTF-8; no early approval before turn.completed; malformed/extra-key output via validators; successful streamed delivery before exit; duplicate completion and late error ignored; failed turn and nonzero exit before completion; truncated final output; aggregate vs remainder stdout; oversized output; cancellation and timeout suppress late success.
- Run only `codex_review`, `action_name_the_impulse`, `action_require_progress_proof` suites and connected `trigger/tests/integration.lua` if its fake task needs adaptation. No live reload, no real guards, no settings changes.

### Live Hammerspoon correction: EOF framing
- Initial live smoke timed out at 60/150 seconds: unlike nonstreaming tasks, `hs.task` streaming mode keeps stdin open. `closeInput()` closes immediately and can race the asynchronous input writer, so do not use delayed EOF timers.
- Keep the exact validated prompt on stdin. Launch through a fixed `/bin/bash` script that forwards exactly `#input` bytes with `/usr/bin/head -c`, then sends EOF to Codex through process substitution. The shell `exec`s Codex so cancellation still targets its PID. Pass the byte length, executable, and every existing argument separately; never interpolate user text into shell source or write it to a file.
- Actual local open-pipe check forwarded 120,000 UTF-8 bytes, delivered EOF before closing parent stdin, and exited successfully in 0.017s. Add a regression test for open stdin, exact hostile-text bytes, argv separation, and exec PID preservation.
- Repeat the synthetic production-review smoke in the already running Hammerspoon using isolated module environments and task wrappers only. No active Focus action, saved state, input guard, window, or reload is touched.

## Final verification
- `sh run_tests.sh codex_review action_name_the_impulse action_require_progress_proof /tmp/focus-4d4f6de0/integration` passed. The temporary integration wrapper invokes only `trigger/tests/integration.lua`: 2,580 checks passed.
- `python3 codex_review/tests/stdin.py` passed after correcting the test to wait for child exit while the parent input pipe remains open (`communicate` would close it and hide the regression). Covers a large UTF-8 payload, literal shell metacharacters/arguments, exact digest, and unchanged PID across exec.
- Isolated production-review checks in running Hammerspoon passed with one callback each: Go proof approved at 3.982s, CLI exited at 4.514s (0.532s saved); impulse injection rejected at 4.028s, CLI exited at 4.596s (0.568s saved).
- No model change, reasoning reduction, premium tier, rubric change, approval cache, speculative upload, or persistent daemon was introduced. Smaller-model choice remains pending.
- No reload performed: a real `require_progress_proof` action is pending. Saved code applies on the next normal Hammerspoon reload; avoid losing in-memory proof evidence through an unsolicited reload.
- No 100x or subsecond claim: observed completed reviews remain about four seconds. Results demonstrate earlier delivery, not a reduction in network inference latency.

## Faster-model selection (authorized follow-up, 2026-12-21)
Kevin confirmed both Focus checks and authorized "Use the fastest model that passes the checks."

### Benchmark and decision
1. Compare available fast candidates `gpt-6-luna`, `gpt-5.6-luna`, and `gpt-6.2-sol`, all at supported low reasoning effort, against the unchanged reviewer rubrics/schemas. Use no premium service tier or new credentials.
2. Add an explicitly invoked benchmark runner and synthetic fixture cases under `codex_review/tests/`. It must never run as part of ordinary fake unit tests, never inspect user evidence, and never call the real Focus release callbacks.
3. Exercise 14 cases: impulse avoidance/social/short-specific approvals, bare-label/bypass/unrelated rejections; proof valid Go record, lobby rejection, Go-board-image approval, blank-image rejection, trivial-work rejection, completed-whole-short-task approval, shallow journal rejection, instruction-injection evidence rejection. Generate only synthetic test images; keep original artifact paths out of prompts.
4. Interleave models on the same cases. Use current CLI isolation/tool restrictions, `--json`, `--output-schema`, explicit candidate model and low reasoning. Record time to successful `turn.completed`, process wall time, expected/actual verdict, schema validity and token counts. Never print reasoning, credentials or raw stderr. Per-call timeout 60 seconds; no retries that hide failures.
5. A candidate must pass every required case, including image evidence, before selection. Compare passing candidates by median completed-verdict latency; repeat representative cases for the best two if the observed difference is small. If no candidate passes, retain the current model and report it.
6. Store sanitized benchmark results and sample counts in this plan. These are a regression sample, not a proof of general accuracy or a latency guarantee.

### Implementation and activation
1. Pin the selected model and low effort in BOTH review invocations with explicit CLI flags. Do not change prompt/evidence limits, approval criteria, streaming, validation, cancellation, or fallback semantics.
2. Extend the two reviewer tests to assert the chosen model and effort alongside existing isolation flags.
3. Run only the two affected action suites. Reuse prior shared stream/stdin coverage unless those files change.
4. Run isolated synthetic Hammerspoon reviews with the selected model to confirm actual app timings and valid/rejected handling.
5. Preserve pending proof evidence and other sessions' edits. Inspect current runtime state before deciding activation; do not force a full reload while a gate or in-memory attachments are pending.

### Screening result and chosen candidate
All three candidates passed all 14 cases (42/42 overall) with successful process exits. Median time to completed verdict: GPT-6 Luna 2.875s, GPT-6.2 Sol 3.383s, GPT-5.6 Luna 3.620s. GPT-5.6 Luna also had a 51.422s outlier; its slower tail makes it unsuitable for the immediate gate.

Pin `--model gpt-6-luna -c model_reasoning_effort="low"` in both reviewers, immediately after `--ignore-user-config`. Add exact adjacent-argument assertions to both reviewer tests (finding `--model` then its value, and `-c` then the low-effort setting). Preserve all other arguments and logic. Run `sh run_tests.sh action_name_the_impulse action_require_progress_proof`. A matched 4-case confirmation against GPT-6.2 Sol and the current default runs independently; revise the choice only if it exposes a correctness problem or reverses the latency ranking across the combined sample.

### Faster-model final verification
- Matched four-case confirmation (short reflection, bypass attempt, board image, trivial work): all 12 verdicts passed. Completed-verdict medians: Luna 2.627s, Sol 3.053s, current default 4.389s. Luna reduces median waiting by 40.1% in that matched subset; this is a small sample, not a latency guarantee.
- Both reviewers now explicitly select `gpt-6-luna` and `model_reasoning_effort="low"`. Exact argument tests and both affected action suites passed.
- Isolated real Hammerspoon runs all passed, confirmed the actual model argument, and completed once each: short reflection approved at 2.284s, bypass rejected at 2.836s, Go-board image approved at 2.494s, trivial work rejected at 6.442s. All processes exited successfully.
- Selected-model total: 22/22 benchmark/live verdicts matched (14 initial cases + 4 repeated confirmation cases + 4 live cases). This supports the tested cases; it does not establish general accuracy, instant responses, or a 100x gain.
- Existing active proof remains untouched. No full Hammerspoon reload is performed while that requirement is pending; code changes take effect on its next normal reload.
