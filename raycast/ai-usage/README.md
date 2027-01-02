# AI Usage for Raycast

A private macOS Root Search widget for Codex, Blob, and Claude. It uses Raycast's native ring gauges, in this order: Codex today, Blob's daily window, the Codex weekly window, and Claude. At quarter width, Raycast shows one gauge per page; press ⌘⇧↑ or ⌘⇧↓ to page through them. Larger widget widths show more gauges per page. **Show AI Usage** lists the other windows, reset times, and when each provider was last read.

A provider's rings are hidden when its CLI is missing, or when it is signed out or lacks Keychain access. The detail command still lists it so you can diagnose setup.

## Daily allowance

- **Allowance** (budget − weekly % used at local midnight) ÷ max(1, days from that midnight to the weekly reset, fractions included). **Weekly Budget (%)** sets the budget, 75 by default.
- **Ring** The share of today's allowance left. Past it, the ring shows how far over; with no budget left, **Budget spent**. The subtitle is the allowance as a percentage of the weekly limit.
- **Start of day** Usage at midnight is interpolated in time between the last stored reading before it and the first one after it, so a gap is split evenly. With no stored reading from before midnight, such as on a first run, the ring reads **No baseline yet**. A window that starts today begins at 0%.
- **Estimates** A `~` marks a midnight value that was not measured: the readings around midnight differ, however close together, or the newest reading is from before midnight. Equal readings on both sides count as measured.
- **Limits of the estimate** Use during a gap can land on the wrong side of midnight. Earlier readings are capped at the current one, so after an early reset with the same reset date, use counts from the reset, without a \`~\`. Midnight follows the Mac's current time zone.

**Percentages** switches every ring and the detail list between **% left** (default) and **% used**. Colors always track how close a limit is to running out.

## Setup

Requires Raycast 2.18.1 or newer, Node.js 24 for local development, and the signed-in CLI for each provider you want to see.

```bash
npm ci
npm run install:local
```

Open Raycast’s **Manage Widgets**, select **Codex, Claude & Blob Usage**, and click **Done**. The name distinguishes this extension from Raycast’s built-in AI Usage widget. If Raycast cannot find a CLI, set its absolute executable path in **Configure Extension**. The default search includes `~/.local/bin`, Homebrew, `/usr/local/bin`, and Raycast's `PATH`.

## Refresh and authentication

- **Automatic refresh** Runs every five minutes through Raycast, including while the widget is hidden. Open views update reset countdowns every minute. **Refresh Usage** requests a fresh reading and respects provider cooldowns.
- **Codex** Reads account rate limits through the Codex app server. Window durations and reset times come from the provider.
- **Claude** Reads the selected Claude Code credentials from the matching file or macOS Keychain service. Automatic reads forbid Keychain interaction. An explicit refresh can present the macOS authentication dialog. If your login has expired, sign in using Claude Code and refresh again.
- **Blob** Reads current quota through the signed-in Blob CLI. The widget can show daily or metered quota, or an unlimited allowance.
- **Stale readings** Temporary failures retain the last successful snapshot and its timestamp. A passed reset displays **Awaiting refresh**. Rejected credentials clear the old reading.
- **Storage** Raycast stores normalized usage metadata and retry deadlines locally. Claude tokens stay in memory and go only to the Anthropic usage endpoint. The extension leaves CLI credentials and token rotation to their providers.

Claude's consumer usage endpoint is undocumented and may change. The widget handles missing data and honors retry delays returned by the endpoint.

## Checks

```bash
npm test
npm run typecheck
npm run build
npm run smoke
```

The smoke check prints availability only. The bundled icon is an authored PNG.
