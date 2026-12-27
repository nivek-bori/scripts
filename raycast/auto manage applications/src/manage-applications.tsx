import { Action, ActionPanel, Application, Detail, getApplications, List, showToast, Toast, useNavigation } from "@raycast/api";
import { useEffect, useRef, useState } from "react";
import { AppSettings, Config, defaultSettings, durations, Mode, readConfig, writeConfig } from "./config";
import { ensureInstalled, getAccessibilityStatus, requestAccessibility } from "./service";

type IdentifiedApplication = Application & { bundleId: string };

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function nextMode(mode: Mode): Mode {
  if (mode === "none") return "quit";
  if (mode === "quit") return "minimize";
  if (mode === "minimize") return "open";
  return "none";
}

function modeAction(mode: Mode): string {
  if (mode === "none") return "Set Auto Quit";
  if (mode === "quit") return "Set Auto Minimize";
  if (mode === "minimize") return "Set Auto Open";
  return "Turn Off Auto Management";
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

type IntervalProps = { application: string; current: number; onSave: (minutes: number) => Promise<boolean> };

function IntervalList(props: IntervalProps) {
  const { pop } = useNavigation();

  async function choose(minutes: number) {
    if (await props.onSave(minutes)) pop();
  }

  return (
    <List navigationTitle={`Change Interval: ${props.application}`} searchBarPlaceholder="Choose an interval...">
      {durations.map((minutes) => (
        <List.Item key={minutes} title={`${minutes} ${minutes === 1 ? "minute" : "minutes"}`}
          accessories={minutes === props.current ? [{ text: "Current" }] : []}
          actions={<ActionPanel><Action title="Set Interval" onAction={() => choose(minutes)} /></ActionPanel>} />
      ))}
    </List>
  );
}

export default function ManageApplications() {
  const [applications, setApplications] = useState<IdentifiedApplication[]>([]);
  const [config, setConfig] = useState<Config>({ apps: {} });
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
      setConfig(configResult.value);
      if (Object.values(configResult.value.apps).some((settings) => settings.mode === "minimize")) {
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

  async function updateSettings(bundleId: string, change: (current: AppSettings) => Promise<AppSettings | undefined>) {
    if (busy.current) return false;
    busy.current = true;
    try {
      const initial = await readConfig();
      const current = initial.apps[bundleId] || defaultSettings;
      const updated = await change(current);
      if (!updated) return false;
      const latest = await readConfig();
      const latestSettings = latest.apps[bundleId] || defaultSettings;
      if (latestSettings.mode !== current.mode || latestSettings.minutes !== current.minutes) {
        throw new Error("This application's settings changed. Retry your action.");
      }
      latest.apps[bundleId] = updated;
      await writeConfig(latest);
      if (mounted.current) setConfig(latest);
      return true;
    } catch (error) {
      if (mounted.current) {
        setFailure(`Could not update application settings: ${errorMessage(error)}`);
        await showToast({ style: Toast.Style.Failure, title: "Could Not Update Settings", message: errorMessage(error) });
      }
      return false;
    } finally {
      busy.current = false;
    }
  }

  async function cycleMode(bundleId: string) {
    await updateSettings(bundleId, async (current) => {
      const mode = nextMode(current.mode);
      if (mode === "minimize" && !(await requestAccessibilityStatus()) && mounted.current) {
        await showToast({
          style: Toast.Style.Failure,
          title: "Accessibility Permission Required",
          message: "Auto Minimize is selected, but needs permission to work.",
        });
      }
      return { ...current, mode };
    });
  }

  async function setDuration(bundleId: string, minutes: number): Promise<boolean> {
    return updateSettings(bundleId, async (current) => ({ ...current, minutes }));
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
        const settings = config.apps[application.bundleId] || defaultSettings;
        return (
          <List.Item
            key={application.bundleId}
            id={application.bundleId}
            title={application.localizedName || application.name}
            keywords={[application.name, application.bundleId]}
            icon={{ fileIcon: application.path }}
            accessories={settings.mode === "none" ? [] : [
              { text: settings.mode === "quit" ? "Auto Quit" : settings.mode === "minimize" ? "Auto Minimize" : "Auto Open" },
              { text: `${settings.minutes} min` },
            ]}
            actions={
              <ActionPanel>
                <Action title={modeAction(settings.mode)} onAction={() => cycleMode(application.bundleId)} />
                <Action.Push title="Change Interval" target={<IntervalList application={application.localizedName || application.name} current={settings.minutes} onSave={(minutes) => setDuration(application.bundleId, minutes)} />} />
                {accessibilityGranted !== true && <Action title="Request Accessibility Permission" onAction={askForAccessibility} />}
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
