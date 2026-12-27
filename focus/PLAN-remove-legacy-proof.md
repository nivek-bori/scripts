# Keep only the one-stage progress proof UI

## Scope
Remove action_require_five_question_plan (old two-stage planning/proof UI), its registry/menu/config support, and tests specifically exercising it. Keep action_require_progress_proof and its success notification unchanged. Preserve meditation, distraction removal, input lock, shortcuts, and unrelated work.

## Implementation
1. main.lua: only require_progress_proof is a proof action; remove legacy registry/menu entries, selection loop and no-show legacy fallback. Simplify proof functions while preserving behavior when proof is disabled. Show saved resumed proof through same one-stage action.
2. trigger/config_check.lua: remove two-proof mutual-exclusion rule. Unknown retired action should fail like any unknown action.
3. Delete old action folder's source/schema/tests/plan. Update trigger tests to remove old feature scenarios and replace failure-path use of old action with a retained action. Keep failure coverage. Add checks that legacy config is rejected and only one proof UI is selected.
4. trigger/active_actions.lua: on reading valid saved names migrate require_five_question_plan to require_progress_proof, deduplicate if both present, preserve all other pending actions. Persist with existing write/read confirmation; failed write must leave new name active in memory and inSync false so upkeep retries. Test migration, deduplication, save failure/retry, restart. This minimal legacy-name migration is the only production compatibility reference retained.
5. config.lua edited LAST after tests pass against config without retired key: remove retired false switch and adjust comments to describe one proof UI. Saving reloads Hammerspoon. Runtime refresh is needed to remove already-loaded old UI and install current one-stage implementation. Before save, inspect ongoing capture/review and dictation; do not interrupt those operations. Keep persisted pending blocks, never clear proof/meditation requirements.
6. Run relevant trigger and progress-proof tests, inspect live state after reload, confirm one proof action and current implementation loaded. Do not commit or alter unrelated files.

## Ownership
Worker: main.lua, trigger/config_check.lua, trigger/tests/main.lua, config_check.lua, integration.lua, live_smoke.lua; old action folder deletion.
Parent: active_actions.lua and its tests, final config change/runtime activation, this plan.
