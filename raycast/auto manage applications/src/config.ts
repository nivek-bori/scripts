import { randomUUID } from "node:crypto";
import { mkdir, readFile, rename, unlink, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

export const durations = [...Array.from({ length: 15 }, (_, index) => index + 1), 30, 60, 120, 180, 300, 1440];
const timedRules = ["quit", "minimize", "open"] as const;
const legacyMaximizeNames = new Set(["Blob", "Notion", "Dia", "Whiteboard", "Grok Build"]);

export type TimedRuleName = (typeof timedRules)[number];
export type RuleName = TimedRuleName | "maximize";
type Rule = { enabled: boolean };
type TimedRule = Rule & { minutes: number };
export type AppSettings = Record<TimedRuleName, TimedRule> & { maximize?: Rule };
export type ResolvedAppSettings = AppSettings & { maximize: Rule };
export type Config = { apps: Record<string, AppSettings> };

type ApplicationIdentity = { bundleId: string; name: string; localizedName?: string };

function timedSettings(minutes: number, enabledMode?: TimedRuleName): Record<TimedRuleName, TimedRule> {
  return {
    quit: { enabled: enabledMode === "quit", minutes },
    minimize: { enabled: enabledMode === "minimize", minutes },
    open: { enabled: enabledMode === "open", minutes },
  };
}

export function appSettings(config: Config, bundleId: string): AppSettings | undefined {
  return Object.hasOwn(config.apps, bundleId) ? config.apps[bundleId] : undefined;
}

export function resolveAppSettings(config: Config, application: ApplicationIdentity): ResolvedAppSettings {
  const settings = appSettings(config, application.bundleId);
  const name = application.name || application.localizedName || "";
  return {
    ...(settings ?? timedSettings(15)),
    maximize: settings?.maximize ?? { enabled: legacyMaximizeNames.has(name) },
  };
}

export function sameAppSettings(first: AppSettings | undefined, second: AppSettings | undefined): boolean {
  if (!first || !second) return first === second;
  return first.maximize?.enabled === second.maximize?.enabled && timedRules.every((rule) =>
    first[rule].enabled === second[rule].enabled && first[rule].minutes === second[rule].minutes
  );
}

export function toggleRule(settings: ResolvedAppSettings, rule: RuleName): ResolvedAppSettings {
  const enabled = !settings[rule].enabled;
  const updated = { ...settings, [rule]: { ...settings[rule], enabled } };
  if (enabled && rule === "quit") updated.open = { ...settings.open, enabled: false };
  if (enabled && rule === "open") updated.quit = { ...settings.quit, enabled: false };
  return updated;
}

export function setRuleInterval(settings: ResolvedAppSettings, rule: TimedRuleName, minutes: number): ResolvedAppSettings {
  return { ...settings, [rule]: { ...settings[rule], minutes } };
}

export function intervalChoices(current: number): number[] {
  return durations.includes(current) ? durations : [...durations, current].sort((first, second) => first - second);
}

export function formatDuration(minutes: number, style: "short" | "long" = "short"): string {
  const wholeHours = minutes % 60 === 0;
  const value = wholeHours ? minutes / 60 : minutes;
  if (style === "short") return `${value} ${wholeHours ? "hr" : "min"}`;
  const unit = wholeHours ? "hour" : "minute";
  return `${value} ${unit}${value === 1 ? "" : "s"}`;
}

export function formatSummary(settings: ResolvedAppSettings): string {
  const labels = { minimize: "Minimize", quit: "Quit", open: "Open", maximize: "Maximize" };
  const enabled: string[] = [];
  if (settings.maximize.enabled) enabled.push(labels.maximize);
  for (const rule of ["minimize", "quit", "open"] as const) {
    if (settings[rule].enabled) enabled.push(`${labels[rule]} ${formatDuration(settings[rule].minutes)}`);
  }
  return enabled.length ? `Auto ${enabled.join("  ·  ")}` : "";
}

export function isValidDuration(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 && value <= Number.MAX_VALUE / 60;
}

const directory = join(homedir(), "Library", "Application Support", "Auto Manage Applications");
const configPath = join(directory, "config.json");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isTimedRule(value: unknown): value is TimedRule {
  return isRecord(value) && typeof value.enabled === "boolean" && isValidDuration(value.minutes);
}

function parseAppSettings(value: unknown): AppSettings | undefined {
  if (!isRecord(value)) return;
  let maximize: Rule | undefined;
  if (Object.hasOwn(value, "maximize")) {
    if (!isRecord(value.maximize) || typeof value.maximize.enabled !== "boolean") return;
    maximize = { enabled: value.maximize.enabled };
  }

  let settings: AppSettings;
  if (timedRules.some((rule) => Object.hasOwn(value, rule))) {
    if (Object.hasOwn(value, "mode") || Object.hasOwn(value, "minutes")) return;
    const { quit, minimize, open } = value;
    if (!isTimedRule(quit) || !isTimedRule(minimize) || !isTimedRule(open) || (quit.enabled && open.enabled)) return;
    settings = { quit, minimize, open };
  } else {
    const { mode, minutes } = value;
    if ((mode !== "none" && mode !== "quit" && mode !== "minimize" && mode !== "open") || !isValidDuration(minutes)) return;
    settings = timedSettings(minutes, mode === "none" ? undefined : mode);
  }
  return maximize ? { ...settings, maximize } : settings;
}

function parseConfig(contents: string): Config {
  const value: unknown = JSON.parse(contents);
  if (!isRecord(value) || !isRecord(value.apps)) throw new Error("The configuration must contain an apps object.");

  const apps = Object.entries(value.apps).map(([bundleId, value]) => {
    const settings = parseAppSettings(value);
    if (!bundleId || !settings) throw new Error(`Invalid settings for application ${bundleId || "(empty bundle ID)"}.`);
    return [bundleId, settings] as const;
  });
  return { apps: Object.fromEntries(apps) };
}

export async function readConfig(): Promise<Config> {
  try {
    return parseConfig(await readFile(configPath, "utf8"));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return { apps: {} };
    throw new Error(`Could not read ${configPath}: ${error instanceof Error ? error.message : String(error)}`);
  }
}

export async function writeConfig(config: Config): Promise<void> {
  await mkdir(directory, { recursive: true, mode: 0o700 });
  const temporary = join(directory, `.config.${randomUUID()}.tmp`);
  try {
    await writeFile(temporary, `${JSON.stringify(config, null, 2)}\n`, { encoding: "utf8", mode: 0o600, flag: "wx" });
    await rename(temporary, configPath);
  } finally {
    await unlink(temporary).catch((error: NodeJS.ErrnoException) => {
      if (error.code !== "ENOENT") throw error;
    });
  }
}
