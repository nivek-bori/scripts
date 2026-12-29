# Raycast AI Usage implementation plan

## Confirmed requirements

- Private Root Search widget, not desktop/menu bar. Codex, Claude, Blob, in that order.
- Match the reference's percentage left, circular progress, provider name, and reset countdown; compact list.
- All providers refresh live while idle. A passive Claude status-line feed was explicitly rejected.
- Assume signed-in CLIs in the target environment. This Mac has Codex and Blob, but no Claude; report live verification honestly.
- Five-minute automatic refresh plus manual refresh. No model calls, separate daemon, or Blob automation needed.
- No source comments, credential logs, CLI credential mutations, unrelated changes, or merging without approval.
- Single PR-sized extension: lead plan, smaller implementation agent, review and independent audit.

## Research

### Codex

- https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt
- https://github.com/openai/codex/tree/main/codex-rs/app-server-protocol/schema/typescript/v2
- Spawn `codex app-server --stdio`. JSON lines: initialize with clientInfo; wait for id; notify initialized; request account/rateLimits/read with excludeResetCreditDetails:true.
- Prefer rateLimitsByLimitId.codex, else rateLimits. primary/secondary are nullable. usedPercent is percentage; resetsAt is epoch seconds. Derive label from windowDurationMins, never primary=5h.
- Live proof: CLI 0.180.0 returned a weekly-only primary (10080 minutes) and secondary null. No model request or credential reading.
- Clean up only owned app-server on completion/timeout. Ignore other IDs and notifications; bound buffers and timeout.

### Blob

- `blob platform getBilling --json '{}'` verified outside session with BLOB/AGENT environment removed.
- Daily schema: dailyUsedPercent, unlimited, configured, resetsAt milliseconds, creditsBalanceUsd separately.
- Alternate schema: meters[{name:interactive|weekly,usedPercent,resetsAt milliseconds}].
- Live proof: signed-in CLI returned current daily percentage and reset time. Missing percentages are unknown, not free quota. Never derive allowances from token/cost history.

### Claude

- https://code.claude.com/docs/en/authentication#credential-management
- https://code.claude.com/docs/en/cli-reference
- https://code.claude.com/docs/en/statusline#rate-limit-usage documents a passive feed, rejected for this request.
- Maintained implementation: https://github.com/steipete/CodexBar/blob/main/docs/claude.md and Sources/CodexBarCore/Providers/Claude/ClaudeOAuth/ClaudeOAuthUsageFetcher.swift in that repository.
- GET https://api.anthropic.com/api/oauth/usage; Authorization Bearer, Accept application/json, anthropic-beta oauth-2025-04-20, User-Agent claude-code/<installed-version>.
- Undocumented consumer endpoint; document compatibility risk. Never follow redirects with credentials.
- Select the literal profile directory using CLAUDE_SECURESTORAGE_CONFIG_DIR when defined, otherwise CLAUDE_CONFIG_DIR. Read .credentials.json under that selected directory, or ~/.claude if the selected value is absent/empty. File and Keychain must use the same profile. Parse claudeAiOauth.accessToken, expiresAt milliseconds, scopes (require user:profile when scopes provided). Only valid nonempty tokens.
- macOS fallback: capture privately `security find-generic-password -s <service> -w`; default Claude Code-credentials. Selected service dir is CLAUDE_SECURESTORAGE_CONFIG_DIR if defined, else CLAUDE_CONFIG_DIR; empty/default means no suffix, otherwise suffix first eight SHA256 hex of NFC-normalized literal directory string. No path resolution before hashing. Never fall back from custom profile to unrelated default.
- No agent/tool output or logs may contain credentials. Tokens stay in process memory; no token persistence or arguments. No raw child errors/stdout, HTTP bodies, or headers in UI/errors.
- Automatic Keychain reads use JXA Security SecItemCopyMatching with LAContext.interactionNotAllowed and kSecUseAuthenticationUIFail, not security -w. This was verified with a task-created synthetic item (read matched; item deleted) and nonexistent item (-25300), without reading real credentials. Use literal CF constant values verified in Apple's SecItemConstants.c because JXA doesn't bridge those constants. Capture returned credential JSON privately. A manual action alone may enable UI on this same helper identity for authorization recovery. Never mutate ACLs. Expired login becomes sign-in needed; CLI owns token rotation. No refresh-token exchange/writes.
- five_hour/seven_day: utilization percentage, resets_at ISO timestamp. seven_day_oauth_apps fallback weekly; known model-specific weekly buckets may appear in detail but not general-purpose selection.
- 401/403 clears cached reading; 429 honors Retry-After seconds/date and persists cooldown, including manual refresh. Default cooldown at least five minutes. Network/5xx retains stale last-known reading with original timestamp.

### Raycast

- Installed 2.18.1.0 and @raycast/api 2.18.1 support widgets.
- https://developers.raycast.com/api-reference/widget
- https://developers.raycast.com/widgets/lifecycle
- https://developers.raycast.com/information/manifest#widget-properties
- widgets[] -> src/widgets/<name>.tsx; interval 5m. isLoading must stay true until reads settle, then false even on errors. Finish all work under 25 seconds (Raycast deadline 30).
- `ray build -e dist -o dist` builds; `ray build -e dist` installs actual ~/.config/raycast/extensions/<slug> copy. Inspect installed artifacts.

## Files and implementation

- Own only raycast/ai-usage: package/lock/tsconfig/assets/src/test/README/PRODUCT.md/DESIGN.md. Keep dependencies to Raycast and TypeScript tooling; Node 24 can run strip-types tests. No native compilation.
- Separate testable provider/normalization logic from Raycast UI imports. Expose sanitized collector for live smoke check.
- Spawn executables using argument arrays. Resolve optional preference path then common ~/.local/bin, /opt/homebrew/bin, /usr/local/bin, PATH. Respect selected config environment.
- Concurrent providers, independent failures. Per-provider IO bounded to 10-15 seconds, process buffer limits, cleanup on success/error/timeout. One refresh in flight.
- Normalized windows: stable id, label, percent used, reset milliseconds; provider status/fetchedAt/error/cooldown. finite number validation; clamp valid percentage to 0..100; null/string/NaN != zero.
- Main row chooses most constrained GENERAL window (lowest remaining). Show selected duration and all returned windows in detail command. No averaging, blending, or confusing context capacity with subscription quota.
- Cache only sanitized usage and cooldowns. Cached on temporary failure -> visible stale with original age. Passed reset with no successful refresh -> awaiting refresh, never invented 100%. Clear on auth failure. Fresh fetch replaces old values.
- Visible UI refresh every five minutes, countdown tick every minute; background refresh manifest interval; cleanup effects. Manual refresh respects server cooldown.
- Widget.List layout rows: title percentage left, subtitle provider + window, reset accessory; small SVG progress ring with provider initial centered. Native colors/themes; green healthy/orange low/red exhausted/neutral unknown; stale text and tooltips.
- Main action Show AI Usage: normal List command with provider/windows/reset absolute time/last update/source/error and dashboard actions. Refresh and Configure Extension actions. No automatic UI popups.
- Unknown/sign-in-needed provider remains visible with no percentage/fraction. Blob unlimited says Unlimited. No fake sample data in production.
- Authored functional ring PNG >=512x512 as manifest icon. No bitmap-generation dependency needed.

## Verification and delivery

- Relevant tests: weekly-only/dual Codex; missing/null/invalid percentages; daily/meters/unlimited/unconfigured Blob; Claude windows/ISO resets; primary selection; elapsed reset; stale/auth invalidation; Retry-After and persistent cooldown; error redaction/redirect rejection; process failure/timeout with mocked IO; independent provider failures.
- Typecheck + production build. Live sanitized collector for Codex and Blob outside session; Claude missing must display clear error, not invented reading.
- Install actual copy and inspect manifest/bundles. User dismissed Mac app access card: do not re-ask or claim native screenshot verification. Give Manage Widgets -> AI Usage instruction if adding requires UI.
- Commit task branch feat/raycast-ai-usage, open PR, do not merge.

## Direction contract

- THESIS: Remaining allowance and reset time immediately visible on opening Raycast.
- OWN-WORLD: Native compact rows and typography with colored circular progress icons.
- STORY: Pick provider, read remaining allowance, see reset, open detail for other windows.
- FIRST VIEWPORT: Three rows; percentage primary; provider/window/reset secondary.
- FORM: seed: none (pinned); user supplied circular usage reference and requested a list.
- FINISH: Verify types/build/installed artifact, audit implementation, document native visual verification limits.
