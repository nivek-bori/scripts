# AI Usage for Raycast

A private macOS Root Search widget for Codex, Blob, and Claude. Each provider uses Raycast's native ring gauge, with the remaining allowance and reset countdown beside it. At quarter width, Raycast shows one gauge per page; press ⌘⇧↑ or ⌘⇧↓ to page through providers. Larger widget widths show more gauges per page. **Show AI Usage** lists the other windows, reset times, and when each provider was last read.

Providers without an installed CLI are omitted from the widget. The detail command still lists them so you can diagnose setup.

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
