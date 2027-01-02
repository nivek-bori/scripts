import { Action, ActionPanel, Icon, LaunchType, Widget, launchCommand, openExtensionPreferences } from "@raycast/api";
import { countdown, percent, reset, status, usageColor } from "../presentation.ts";
import { budget, display, useUsage } from "../store.ts";
import {
  dailyAllowance, fill, mainWindow, percentLabel, providerNames, remaining, shareLabel, visibleRings, weeklyWindow,
} from "../usage.ts";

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
      {visibleRings(snapshot).map(({ id, provider }) => {
        const record = snapshot[provider];
        const isDaily = id === "codex-daily";
        const daily = isDaily ? dailyAllowance(record, now, budget) : undefined;
        const window = id === "claude" ? mainWindow(record?.reading)
          : id === "blob" ? record?.reading?.windows.find((entry) => entry.id === "daily")
          : weeklyWindow(record?.reading);
        const left = isDaily ? daily?.left : window ? remaining(window, now) : undefined;
        const stale = Boolean(record?.reading && record.issue);
        const resetText = window?.resetsAt && window.resetsAt > now ? countdown(window.resetsAt, now) : window ? reset(window, now) : undefined;
        const updated = record?.fetchedAt ? new Date(record.fetchedAt).toLocaleString() : undefined;
        const value = daily
          ? daily.allowance <= 0 ? "Budget spent"
            : daily.usedToday > daily.allowance ? `${Math.max(1, Math.ceil(-daily.left - 1e-9))}% over`
            : shareLabel(daily.left, display)
          : window ? isDaily && window.resetsAt === undefined ? reset(window, now) : percent(window, now, display)
          : record?.reading?.unlimited ? "Unlimited" : status(record, now);
        const subtitle = isDaily
          ? [providerNames[provider], daily ? percentLabel(Math.max(0, daily.allowance)) : undefined]
          : [providerNames[provider], resetText, stale ? "Stale" : undefined];
        const resets = window?.resetsAt ? `${isDaily ? "Weekly limit resets" : "Resets"} at ${new Date(window.resetsAt).toLocaleString()}` : resetText;
        const tooltip = [
          daily ? `${Math.round(daily.usedToday * 10) / 10}% of the weekly limit used today` : undefined,
          resets, updated ? `Updated ${updated}` : undefined, stale ? status(record, now) : undefined,
        ].filter(Boolean).join(" · ");
        return (
          <Widget.Gauges.Item
            key={id}
            id={id}
            title={isDaily ? `${providerNames[provider]} Daily` : providerNames[provider]}
            value={value}
            subtitle={subtitle.filter(Boolean).join(" · ")}
            fraction={left === undefined ? undefined : fill(left, display)}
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
