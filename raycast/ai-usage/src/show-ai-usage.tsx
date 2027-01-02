import { Action, ActionPanel, Icon, List, openExtensionPreferences } from "@raycast/api";
import { percent, reset, ring, status } from "./presentation.ts";
import { display, useUsage } from "./store.ts";
import { providerNames, providers, remaining } from "./usage.ts";
import type { Provider } from "./usage.ts";

const sources = {
  codex: { source: "Codex CLI", dashboard: "https://chatgpt.com/codex/settings/usage" },
  claude: { source: "Claude Code OAuth", dashboard: "https://claude.ai/settings/usage" },
  blob: { source: "Blob CLI", dashboard: "blob-cloud:page/usage" },
};

export default function ShowAIUsage({ launchContext }: { launchContext?: { provider?: Provider } }) {
  const { snapshot, now, isLoading, reload } = useUsage();

  function actions(provider: Provider) {
    return (
      <ActionPanel>
        <Action title="Refresh Usage" icon={Icon.ArrowClockwise} onAction={reload} />
        {provider === "blob"
          ? <Action.Open title="Open Blob Usage" target={sources.blob.dashboard} />
          : <Action.OpenInBrowser title={`Open ${providerNames[provider]} Usage`} url={sources[provider].dashboard} />}
        <Action title="Configure Extension" icon={Icon.Gear} onAction={openExtensionPreferences} />
      </ActionPanel>
    );
  }

  return (
    <List isLoading={isLoading} navigationTitle="AI Usage" searchBarPlaceholder="Filter providers or windows"
      selectedItemId={launchContext?.provider ? `${launchContext.provider}-status` : undefined}>
      {providers.map((provider) => {
        const record = snapshot[provider];
        const updated = record?.fetchedAt ? new Date(record.fetchedAt).toLocaleString() : undefined;
        return (
          <List.Section key={provider} title={providerNames[provider]} subtitle={sources[provider].source}>
            <List.Item
              id={`${provider}-status`}
              title={record?.issue ? status(record, now) : record?.reading?.unlimited ? "Unlimited" :
                record?.reading?.windows.length ? "Usage available" : status(record, now)}
              icon={ring(provider, display)}
              accessories={updated ? [{ text: `${record?.issue ? "Stale · " : ""}Updated ${updated}` }] : undefined}
              actions={actions(provider)}
            />
            {record?.reading?.windows.map((window) => (
              <List.Item
                key={window.id}
                id={`${provider}-${window.id}`}
                title={percent(window, now, display)}
                subtitle={window.label}
                icon={ring(provider, display, remaining(window, now))}
                accessories={[{ text: reset(window, now) },
                  ...(window.resetsAt ? [{ text: new Date(window.resetsAt).toLocaleString() }] : [])]}
                actions={actions(provider)}
              />
            ))}
          </List.Section>
        );
      })}
    </List>
  );
}
