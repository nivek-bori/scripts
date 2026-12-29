export const providers = ["codex", "blob", "claude"] as const;
export type Provider = (typeof providers)[number];

export const providerNames = { codex: "Codex", claude: "Claude", blob: "Blob" };
export const refreshInterval = 5 * 60_000;

export type Window = {
  id: string;
  label: string;
  usedPercent: number;
  resetsAt?: number;
  detailOnly?: true;
};

export type Reading = { windows: Window[]; unlimited?: true };
const issues = ["missing-cli", "sign-in", "keychain", "cooldown", "unavailable", "timeout"] as const;
export type Issue = (typeof issues)[number];
export type Record = {
  reading?: Reading;
  fetchedAt?: number;
  attemptedAt?: number;
  issue?: Issue;
  cooldownUntil?: number;
};
export type Snapshot = { [P in Provider]?: Record };

export class UsageError extends Error {
  readonly issue: Issue;
  readonly cooldownUntil?: number;

  constructor(issue: Issue, cooldownUntil?: number) {
    super(issue);
    this.issue = issue;
    this.cooldownUntil = cooldownUntil;
  }
}

export function object(value: unknown): { [key: string]: unknown } {
  return value !== null && typeof value === "object" ? (value as { [key: string]: unknown }) : {};
}

function number(value: unknown): number | undefined {
  return typeof value === "number" && Number.isFinite(value) ? value : undefined;
}

function timestamp(value: unknown): number | undefined {
  const time = number(value);
  return time !== undefined && time > 0 && time <= 8.64e15 ? time : undefined;
}

function window(
  id: string,
  label: string,
  used: unknown,
  resetsAt: unknown,
  detailOnly?: true,
): Window[] {
  const usedPercent = number(used);
  if (usedPercent === undefined) return [];
  return [{ id, label, usedPercent: Math.min(100, Math.max(0, usedPercent)), resetsAt: timestamp(resetsAt), detailOnly }];
}

export function restoreSnapshot(value: unknown): Snapshot {
  const snapshot: Snapshot = {};
  for (const provider of providers) {
    const raw = object(object(value)[provider]);
    const issue = issues.find((item) => item === raw.issue);
    const attemptedAt = timestamp(raw.attemptedAt);
    const fetchedAt = timestamp(raw.fetchedAt);
    const cooldownUntil = timestamp(raw.cooldownUntil);
    const cached = object(raw.reading);
    let reading: Reading | undefined;
    if (fetchedAt && Array.isArray(cached.windows)) {
      const entries = cached.windows.map(object);
      const windows = entries.flatMap((entry) =>
        typeof entry.id === "string" && typeof entry.label === "string"
          ? window(entry.id, entry.label, entry.usedPercent, entry.resetsAt, entry.detailOnly === true ? true : undefined)
          : []);
      if (windows.length === entries.length) {
        reading = { windows, unlimited: cached.unlimited === true ? true : undefined };
      }
    }
    if (reading || issue) {
      snapshot[provider] = { reading, issue, attemptedAt, fetchedAt: reading ? fetchedAt : undefined, cooldownUntil };
    }
  }
  return snapshot;
}

function duration(value: unknown): string {
  const minutes = number(value);
  if (!minutes || minutes < 0) return "Usage window";
  if (minutes % 1440 === 0) return `${minutes / 1440}d`;
  if (minutes % 60 === 0) return `${minutes / 60}h`;
  return `${minutes}m`;
}

export function normalizeCodex(value: unknown): Reading {
  const result = object(value);
  const raw = object(result.rateLimitsByLimitId).codex ?? result.rateLimits;
  const limits = object(raw);
  if (!("primary" in limits || "secondary" in limits)) throw new UsageError("unavailable");
  return {
    windows: ["primary", "secondary"].flatMap((key) => {
      const limit = object(limits[key]);
      const seconds = number(limit.resetsAt);
      return window(key, duration(limit.windowDurationMins), limit.usedPercent, seconds === undefined ? undefined : seconds * 1000);
    }),
  };
}

export function normalizeBlob(value: unknown): Reading {
  const billing = object(value);
  if (billing.unlimited === true) return { windows: [], unlimited: true };
  if (billing.configured === false) return { windows: [] };
  if (!("dailyUsedPercent" in billing || Array.isArray(billing.meters))) throw new UsageError("unavailable");
  const meters = Array.isArray(billing.meters) ? billing.meters.map(object) : [];
  return {
    windows: [
      ...window("daily", "Daily", billing.dailyUsedPercent, billing.resetsAt),
      ...(["interactive", "weekly"] as const).flatMap((id) => {
        const meter = meters.find((entry) => entry.name === id);
        return window(id, id === "weekly" ? "Weekly" : "Interactive", meter?.usedPercent, meter?.resetsAt);
      }),
    ],
  };
}

export function normalizeClaude(value: unknown): Reading {
  const usage = object(value);
  const buckets = [
    ["five_hour", "5h", undefined],
    ["seven_day", "7d", undefined],
    ["seven_day_oauth_apps", "7d · OAuth apps", true],
    ["seven_day_sonnet", "7d · Sonnet", true],
    ["seven_day_opus", "7d · Opus", true],
    ["seven_day_cowork", "7d · Cowork", true],
  ] as const;
  if (!buckets.some(([id]) => id in usage)) throw new UsageError("unavailable");
  const windows = buckets.flatMap(([id, label, detailOnly]) => {
    const bucket = object(usage[id]);
    const resetsAt = typeof bucket.resets_at === "string" ? Date.parse(bucket.resets_at) : undefined;
    const appsFallback = id === "seven_day_oauth_apps" && number(object(usage.seven_day).utilization) === undefined;
    return window(id, label, bucket.utilization, resetsAt, appsFallback ? undefined : detailOnly);
  });
  return { windows };
}

export function mainWindow(reading?: Reading): Window | undefined {
  return reading?.windows.reduce<Window | undefined>((selected, candidate) => {
    if (candidate.detailOnly) return selected;
    return !selected || candidate.usedPercent > selected.usedPercent ? candidate : selected;
  }, undefined);
}

export function remaining(window: Window, now: number): number | undefined {
  if (window.resetsAt !== undefined && window.resetsAt <= now) return undefined;
  return 100 - window.usedPercent;
}

export function percentLabel(remaining: number): string {
  if (remaining > 0 && remaining < 1) return "<1%";
  return `${Math.floor(remaining)}%`;
}

export function retryAfter(header: string | null, now: number): number {
  const value = header?.trim();
  if (value && /^\d+$/.test(value)) {
    const deadline = timestamp(now + Number(value) * 1000);
    if (deadline && deadline > now) return deadline;
  } else if (value) {
    const deadline = Date.parse(value);
    if (Number.isFinite(deadline) && deadline > now) return deadline;
  }
  return now + refreshInterval;
}

export async function refresh(
  previous: Snapshot,
  read: (provider: Provider) => Promise<Reading>,
  now = Date.now,
  manual = false,
): Promise<Snapshot> {
  const entries = await Promise.all(providers.map(async (provider) => {
    const old = previous[provider];
    if (old?.cooldownUntil && old.cooldownUntil > now()) return [provider, old] as const;
    if (!manual && old?.attemptedAt !== undefined && now() - old.attemptedAt < refreshInterval) return [provider, old] as const;
    let next: Record;
    try {
      next = { reading: await read(provider), fetchedAt: now() };
    } catch (error) {
      const failure = error instanceof UsageError ? error : new UsageError("unavailable");
      next = { issue: failure.issue, cooldownUntil: failure.cooldownUntil };
      if (failure.issue !== "sign-in" && failure.issue !== "keychain") {
        next.reading = old?.reading;
        next.fetchedAt = old?.fetchedAt;
      }
    }
    next.attemptedAt = now();
    return [provider, next] as const;
  }));
  return Object.fromEntries(entries);
}
