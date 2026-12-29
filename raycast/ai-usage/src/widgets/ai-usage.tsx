import { Action, ActionPanel, Icon, LaunchType, Widget, launchCommand, openExtensionPreferences } from "@raycast/api";
import { countdown, percent, reset, status, usageColor } from "../presentation.ts";
import { useUsage } from "../store.ts";
import { mainWindow, providerNames, providers, remaining } from "../usage.ts";

function showUsage(provider?: string) {
  return launchCommand({
    name: "show-ai-usage",
    type: LaunchType.UserInitiated,
    context: provider ? { provider } : undefined,
  });
}

export default function AIUsageWidget() {
  const { snapshot, now, isLoading, reload } = useUsage();
  const icons = { codex: "openai.svg", blob: "blob-letter.png", claude: "anthropic.svg" };

  return (
    <Widget.Gauges
      variant={Widget.Gauges.Variant.Ring}
      isLoading={isLoading}
      actions={
        <ActionPanel>
          <Action title="Show AI Usage" icon={Icon.List} onAction={() => showUsage()} />
          <Action title="Refresh Usage" icon={Icon.ArrowClockwise} onAction={reload} />
          <Action title="Configure Extension" icon={Icon.Gear} onAction={openExtensionPreferences} />
        </ActionPanel>
      }
    >
      <Widget.EmptyState title="No provider CLIs found" subtitle="Install and sign in to Codex, Claude, or Blob" />
      {providers.filter((provider) => snapshot[provider]?.issue !== "missing-cli").map((provider) => {
        const record = snapshot[provider];
        const window = mainWindow(record?.reading);
        const left = window ? remaining(window, now) : undefined;
        const stale = Boolean(record?.reading && record.issue);
        const resetText = window?.resetsAt && window.resetsAt > now ? countdown(window.resetsAt, now) : window ? reset(window, now) : undefined;
        const updated = record?.fetchedAt ? new Date(record.fetchedAt).toLocaleString() : undefined;
        const tooltip = [window?.resetsAt ? `Resets at ${new Date(window.resetsAt).toLocaleString()}` : resetText,
          updated ? `Updated ${updated}` : undefined, stale ? status(record, now) : undefined].filter(Boolean).join(" · ");
        return (
          <Widget.Gauges.Item
            key={provider}
            id={provider}
            title={providerNames[provider]}
            value={window ? percent(window, now) : record?.reading?.unlimited ? "Unlimited" : status(record, now)}
            subtitle={[providerNames[provider], resetText, stale ? "Stale" : undefined].filter(Boolean).join(" · ")}
            fraction={left === undefined ? undefined : left / 100}
            color={usageColor(left)}
            icon={provider === "blob" ? icons.blob : { source: icons[provider], tintColor: usageColor(left) }}
            isStale={stale}
            tooltip={tooltip || providerNames[provider]}
            actions={
              <ActionPanel>
                <Action title="Show AI Usage" icon={Icon.List} onAction={() => showUsage(provider)} />
                <Action title="Refresh Usage" icon={Icon.ArrowClockwise} onAction={reload} />
                <Action title="Configure Extension" icon={Icon.Gear} onAction={openExtensionPreferences} />
              </ActionPanel>
            }
          />
        );
      })}
    </Widget.Gauges>
  );
}
