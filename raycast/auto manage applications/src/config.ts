import { randomUUID } from "node:crypto";
import { mkdir, readFile, rename, unlink, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

export const durations = Array.from({ length: 15 }, (_, index) => index + 1);
export type Mode = "none" | "quit" | "minimize" | "open";
export type AppSettings = { mode: Mode; minutes: number };
export type Config = { apps: Record<string, AppSettings> };

export const defaultSettings: AppSettings = { mode: "none", minutes: 15 };

export function isValidDuration(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 && value <= Number.MAX_VALUE / 60;
}

const directory = join(homedir(), "Library", "Application Support", "Auto Manage Applications");
const configPath = join(directory, "config.json");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parseConfig(contents: string): Config {
  const value: unknown = JSON.parse(contents);
  if (!isRecord(value) || !isRecord(value.apps)) throw new Error("The configuration must contain an apps object.");

  for (const [bundleId, settings] of Object.entries(value.apps)) {
    if (
      !bundleId ||
      !isRecord(settings) ||
      (settings.mode !== "none" && settings.mode !== "quit" && settings.mode !== "minimize" && settings.mode !== "open") ||
      !isValidDuration(settings.minutes)
    ) {
      throw new Error(`Invalid settings for application ${bundleId || "(empty bundle ID)"}.`);
    }
  }

  return value as Config;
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
