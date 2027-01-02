import { LocalStorage, environment, getPreferenceValues } from "@raycast/api";
import { createHash } from "node:crypto";
import { join } from "node:path";
import { useEffect, useRef, useState } from "react";
import { readProvider } from "./providers.ts";
import type { Paths } from "./providers.ts";
import { parseBudget, providers, refresh, refreshInterval, restoreSnapshot } from "./usage.ts";
import type { Display, Snapshot } from "./usage.ts";

const preferences = getPreferenceValues<Paths & { weeklyBudget?: string; percentDisplay?: Display }>();
const paths: Paths = preferences;
export const budget = parseBudget(preferences.weeklyBudget);
export const display: Display = preferences.percentDisplay === "used" ? "used" : "left";
const profile = [
  paths.codexPath, paths.claudePath, paths.blobPath,
  process.env.PATH, process.env.CODEX_HOME, process.env.CLAUDE_CONFIG_DIR,
  process.env.CLAUDE_SECURESTORAGE_CONFIG_DIR, process.env.XDG_CONFIG_HOME,
];
const key = "usage-v1-" + createHash("sha256").update(JSON.stringify(profile)).digest("hex");
const script = join(environment.assetsPath, "keychain-read.js");
let inFlight: { task: Promise<Snapshot>; manual: boolean } | undefined;
let queuedManual: Promise<Snapshot> | undefined;

function update(manual: boolean, onCached: (snapshot: Snapshot) => void): Promise<Snapshot> {
  if (inFlight) {
    if (!manual || inFlight.manual) return inFlight.task;
    queuedManual ??= inFlight.task.then(() => update(true, onCached)).finally(() => { queuedManual = undefined; });
    return queuedManual;
  }
  const task = (async () => {
    let previous: Snapshot = {};
    try {
      const data = await LocalStorage.getItem<string>(key);
      if (data) previous = restoreSnapshot(JSON.parse(data));
    } catch {
      previous = {};
    }
    onCached(previous);
    const latest = await refresh(previous, (provider) => readProvider(provider, script, paths, manual), Date.now, manual);
    try {
      await LocalStorage.setItem(key, JSON.stringify(latest));
    } catch {
      return latest;
    }
    return latest;
  })().finally(() => { inFlight = undefined; });
  inFlight = { task, manual };
  return task;
}

export function useUsage() {
  const [snapshot, setSnapshot] = useState<Snapshot>({});
  const [now, setNow] = useState(Date.now);
  const [isLoading, setLoading] = useState(true);
  const alive = useRef(false);
  const pending = useRef(0);

  async function reload(manual = false) {
    pending.current++;
    if (alive.current) setLoading(true);
    try {
      const latest = await update(manual, (cached) => {
        if (alive.current && Object.keys(cached).length) setSnapshot(cached);
      });
      if (alive.current) {
        setSnapshot(latest);
        setNow(Date.now());
      }
      return latest;
    } catch {
      const latest = { codex: { issue: "unavailable" }, claude: { issue: "unavailable" }, blob: { issue: "unavailable" } } as const;
      if (alive.current) setSnapshot(latest);
      return latest as Snapshot;
    } finally {
      pending.current--;
      if (alive.current && pending.current === 0) setLoading(false);
    }
  }

  useEffect(() => {
    alive.current = true;
    let refreshing: ReturnType<typeof setTimeout> | undefined;
    const tick = async () => {
      const latest = await reload();
      if (!alive.current) return;
      const now = Date.now();
      const next = Math.min(...providers.map((provider) => {
        const record = latest[provider];
        return Math.max((record?.attemptedAt ?? now) + refreshInterval, record?.cooldownUntil ?? 0);
      }));
      refreshing = setTimeout(() => void tick(), Math.max(1000, Math.min(refreshInterval, next - now)));
    };
    void tick();
    const ticking = setInterval(() => setNow(Date.now()), 60_000);
    return () => {
      alive.current = false;
      clearInterval(ticking);
      clearTimeout(refreshing);
    };
  }, []);

  return { snapshot, now, isLoading, reload: () => reload(true) };
}
