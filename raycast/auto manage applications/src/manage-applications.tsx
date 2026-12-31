import { Action, ActionPanel, Application, Color, Detail, getApplications, Icon, List, showToast, Toast, useNavigation } from "@raycast/api";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import {
  appSettings, Config, formatDuration, formatSummary, intervalChoices, readConfig, ResolvedAppSettings, resolveAppSettings,
  RuleName, sameAppSettings, setRuleInterval, TimedRuleName, toggleRule, writeConfig,
} from "./config";
import { ensureInstalled, getAccessibilityStatus, requestAccessibility } from "./service";

type IdentifiedApplication = Application & { bundleId: string };

const rules = [
  { name: "quit", title: "Auto Quit" },
  { name: "minimize", title: "Auto Minimize" },
  { name: "open", title: "Auto Open" },
  { name: "maximize", title: "Auto Maximize" },
] as const;

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function createConfigStore() {
  let config: Config = { apps: {} };
  const listeners = new Set<() => void>();
  return {
    getSnapshot: () => config,
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
    publish(next: Config) {
      config = next;
      for (const listener of listeners) listener();
    },
  };
}

function identifiedApplications(applications: Application[]): IdentifiedApplication[] {
  const identified = new Map<string, IdentifiedApplication>();
  for (const application of applications) {
    if (application.bundleId && !identified.has(application.bundleId)) {
      identified.set(application.bundleId, { ...application, bundleId: application.bundleId });
    }
  }
  return [...identified.values()].sort((first, second) =>
    (first.localizedName || first.name).localeCompare(second.localizedName || second.name, undefined, { sensitivity: "base" }),
  );
}

type SettingsViewProps = {
  application: IdentifiedApplication;
  store: ReturnType<typeof createConfigStore>;
};

type IntervalProps = SettingsViewProps & {
  rule: TimedRuleName;
  ruleTitle: string;
  onSave: (minutes: number) => Promise<boolean>;
};

function IntervalList({ application, store, rule, ruleTitle, onSave }: IntervalProps) {
  const { pop } = useNavigation();
  const config = useSyncExternalStore(store.subscribe, store.getSnapshot);
  const current = resolveAppSettings(config, application)[rule].minutes;

  async function choose(minutes: number) {
    if (await onSave(minutes)) pop();
  }

  return (
    <List navigationTitle={`Change Interval: ${application.localizedName || application.name} — ${ruleTitle}`}
      searchBarPlaceholder="Choose an interval...">
      {intervalChoices(current).map((minutes) => (
        <List.Item key={minutes} title={formatDuration(minutes, "long")}
          accessories={minutes === current ? [{ text: "Current" }] : []}
          actions={<ActionPanel><Action title="Set Interval" onAction={() => choose(minutes)} /></ActionPanel>} />
      ))}
    </List>
  );
}

type RuleListProps = SettingsViewProps & {
  onToggle: (rule: RuleName) => Promise<void>;
  onSetInterval: (rule: TimedRuleName, minutes: number) => Promise<boolean>;
};

function RuleList({ application, store, onToggle, onSetInterval }: RuleListProps) {
  const config = useSyncExternalStore(store.subscribe, store.getSnapshot);
  const settings = resolveAppSettings(config, application);
  return (
    <List navigationTitle={application.localizedName || application.name}>
      {rules.map(({ name, title }) => {
        const enabled = settings[name].enabled;
        const accessories = enabled
          ? [name === "maximize" ? { icon: { source: Icon.Checkmark, tintColor: Color.Green } } : { text: formatDuration(settings[name].minutes) }]
          : [];
        return (
          <List.Item
            key={name}
            id={name}
            title={title}
            accessories={accessories}
            actions={
              <ActionPanel>
                <Action title={enabled ? `Disable ${title}` : `Enable ${title}`} onAction={() => onToggle(name)} />
                {name !== "maximize" && (
                  <Action.Push title="Change Interval" shortcut={{ modifiers: ["cmd"], key: "return" }}
                    target={<IntervalList application={application} store={store} rule={name} ruleTitle={title}
                      onSave={(minutes) => onSetInterval(name, minutes)} />} />
                )}
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}

export default function ManageApplications() {
  const [applications, setApplications] = useState<IdentifiedApplication[]>([]);
  const [store] = useState(createConfigStore);
  const config = useSyncExternalStore(store.subscribe, store.getSnapshot);
  const [loading, setLoading] = useState(true);
  const [failure, setFailure] = useState<string>();
  const [accessibilityGranted, setAccessibilityGranted] = useState<boolean>();
  const busy = useRef(false);
  const mounted = useRef(false);
  const serviceReady = useRef(false);
  const permissionCheck = useRef<Promise<boolean> | null>(null);
  const permissionRequest = useRef<Promise<boolean> | null>(null);

  function refreshAccessibilityStatus(): Promise<boolean> {
    if (permissionRequest.current) return permissionRequest.current;
    if (permissionCheck.current) return permissionCheck.current;
    const check = getAccessibilityStatus()
      .then((granted) => {
        if (mounted.current) setAccessibilityGranted(granted);
        return granted;
      })
      .catch((error: unknown) => {
        if (mounted.current) setAccessibilityGranted(undefined);
        throw error;
      })
      .finally(() => {
        permissionCheck.current = null;
      });
    permissionCheck.current = check;
    return check;
  }

  async function requestAccessibilityStatus(): Promise<boolean> {
    if (permissionRequest.current) return permissionRequest.current;
    const request = (async () => {
      if (permissionCheck.current) await permissionCheck.current.catch(() => undefined);
      try {
        const granted = await requestAccessibility();
        if (mounted.current) setAccessibilityGranted(granted);
        return granted;
      } catch (error) {
        if (mounted.current) setAccessibilityGranted(undefined);
        throw error;
      }
    })();
    permissionRequest.current = request;
    try {
      return await request;
    } finally {
      permissionRequest.current = null;
    }
  }

  async function load() {
    setLoading(true);
    setFailure(undefined);
    const installation = ensureInstalled();
    const status = installation.then(() => {
      if (!mounted.current) return undefined;
      serviceReady.current = true;
      return refreshAccessibilityStatus();
    });
    const [installed, appResult, configResult, statusResult] = await Promise.allSettled([
      installation,
      getApplications(),
      readConfig(),
      status,
    ]);
    if (!mounted.current) return;
    if (installed.status === "rejected") {
      setFailure(`Could not start the background service: ${errorMessage(installed.reason)}`);
    } else if (appResult.status === "rejected") {
      setFailure(`Could not load applications: ${errorMessage(appResult.reason)}`);
    } else if (configResult.status === "rejected") {
      setFailure(errorMessage(configResult.reason));
    } else {
      setApplications(identifiedApplications(appResult.value));
      store.publish(configResult.value);
      if (Object.values(configResult.value.apps).some((settings) => settings.minimize.enabled)) {
        if (statusResult.status === "rejected") {
          await showToast({ style: Toast.Style.Failure, title: "Could Not Check Accessibility", message: errorMessage(statusResult.reason) });
        } else if (statusResult.value === false) {
          await showToast({
            style: Toast.Style.Failure,
            title: "Accessibility Permission Required",
            message: "Auto Minimize cannot work until permission is granted.",
          });
        }
      }
    }
    if (mounted.current) setLoading(false);
  }

  useEffect(() => {
    mounted.current = true;
    void load();
    const interval = setInterval(() => {
      if (serviceReady.current) void refreshAccessibilityStatus().catch(() => undefined);
    }, 5000);
    return () => {
      mounted.current = false;
      serviceReady.current = false;
      clearInterval(interval);
    };
  }, []);

  async function updateSettings(
    application: IdentifiedApplication,
    change: (current: ResolvedAppSettings) => Promise<ResolvedAppSettings>,
  ): Promise<boolean> {
    if (busy.current) return false;
    busy.current = true;
    const { bundleId } = application;
    try {
      const initial = await readConfig();
      const updated = await change(resolveAppSettings(initial, application));
      const latest = await readConfig();
      if (!sameAppSettings(appSettings(initial, bundleId), appSettings(latest, bundleId))) {
        throw new Error("This application's settings changed. Retry your action.");
      }
      const next = { apps: { ...latest.apps, [bundleId]: updated } };
      await writeConfig(next);
      if (mounted.current) store.publish(next);
      return true;
    } catch (error) {
      if (mounted.current) {
        await showToast({ style: Toast.Style.Failure, title: "Could Not Update Settings", message: errorMessage(error) });
      }
      return false;
    } finally {
      busy.current = false;
    }
  }

  async function toggle(application: IdentifiedApplication, rule: RuleName) {
    await updateSettings(application, async (current) => {
      const updated = toggleRule(current, rule);
      if (rule === "minimize" && updated.minimize.enabled && !(await requestAccessibilityStatus()) && mounted.current) {
        await showToast({
          style: Toast.Style.Failure,
          title: "Accessibility Permission Required",
          message: "Auto Minimize is selected, but needs permission to work.",
        });
      }
      return updated;
    });
  }

  function setDuration(application: IdentifiedApplication, rule: TimedRuleName, minutes: number): Promise<boolean> {
    return updateSettings(application, async (current) => setRuleInterval(current, rule, minutes));
  }

  async function askForAccessibility() {
    try {
      const granted = await requestAccessibilityStatus();
      if (!mounted.current) return;
      await showToast({
        style: granted ? Toast.Style.Success : Toast.Style.Failure,
        title: granted ? "Accessibility Permission Granted" : "Accessibility Permission Required",
        message: granted ? undefined : "Grant permission to use Auto Minimize.",
      });
    } catch (error) {
      if (mounted.current) await showToast({ style: Toast.Style.Failure, title: "Could Not Request Accessibility", message: errorMessage(error) });
    }
  }

  if (failure) {
    return (
      <Detail
        markdown={`# Auto Manage Application\n\n${failure.replace(/[<>]/g, "")}\n\nFix the issue and retry. Existing settings have not been replaced.`}
        actions={<ActionPanel><Action title="Retry" onAction={load} /></ActionPanel>}
      />
    );
  }

  return (
    <List isLoading={loading} searchBarPlaceholder="Search applications...">
      {applications.map((application) => {
        const summary = formatSummary(resolveAppSettings(config, application));
        return (
          <List.Item
            key={application.bundleId}
            id={application.bundleId}
            title={application.localizedName || application.name}
            keywords={[application.name, application.bundleId]}
            icon={{ fileIcon: application.path }}
            accessories={summary ? [{ text: summary }] : []}
            actions={
              <ActionPanel>
                <Action.Push title="Manage Application" target={<RuleList application={application} store={store}
                  onToggle={(rule) => toggle(application, rule)}
                  onSetInterval={(rule, minutes) => setDuration(application, rule, minutes)} />} />
                {accessibilityGranted !== true && <Action title="Request Accessibility Permission" onAction={askForAccessibility} />}
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
