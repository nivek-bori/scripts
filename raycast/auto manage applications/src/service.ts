import { environment } from "@raycast/api";
import { execFile } from "node:child_process";
import { chmod, mkdir, readFile, rename, unlink, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";

const run = promisify(execFile);
const label = "com.nivekbori.raycast.auto-manage-applications";
const supportDirectory = join(homedir(), "Library", "Application Support", "Auto Manage Applications");
const helper = join(supportDirectory, "auto-manage-helper");
const agent = join(homedir(), "Library", "LaunchAgents", `${label}.plist`);

function xmlEscape(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&apos;");
}

async function contentMatches(path: string, expected: Buffer): Promise<boolean> {
  try {
    return (await readFile(path)).equals(expected);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return false;
    throw error;
  }
}

async function replaceFile(path: string, contents: Buffer | string, mode: number): Promise<void> {
  const temporary = `${path}.${process.pid}.${Date.now()}.tmp`;
  try {
    await writeFile(temporary, contents, { mode, flag: "wx" });
    await chmod(temporary, mode);
    await rename(temporary, path);
  } finally {
    await unlink(temporary).catch(() => undefined);
  }
}

export async function ensureInstalled(): Promise<void> {
  const domain = `gui/${process.getuid?.()}`;
  if (domain.endsWith("undefined")) throw new Error("Unable to determine the current user's launchd domain.");
  const service = `${domain}/${label}`;
  const helperContents = await readFile(join(environment.assetsPath, "auto-manage-helper"));
  const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${label}</string>
<key>ProgramArguments</key><array><string>${xmlEscape(helper)}</string></array>
<key>LimitLoadToSessionType</key><string>Aqua</string>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>Umask</key><integer>63</integer>
<key>StandardErrorPath</key><string>${xmlEscape(join(supportDirectory, "monitor.log"))}</string>
</dict></plist>\n`;
  await mkdir(supportDirectory, { recursive: true, mode: 0o700 });
  await mkdir(join(homedir(), "Library", "LaunchAgents"), { recursive: true });
  const helperChanged = !(await contentMatches(helper, helperContents));
  const plistChanged = !(await contentMatches(agent, Buffer.from(plist)));
  let loaded = true;
  try {
    await run("/bin/launchctl", ["print", service]);
  } catch {
    loaded = false;
  }

  if (loaded && (helperChanged || plistChanged)) {
    await run("/bin/launchctl", ["bootout", service]);
    loaded = false;
  }
  if (helperChanged) await replaceFile(helper, helperContents, 0o700);
  if (plistChanged) await replaceFile(agent, plist, 0o600);
  if (!loaded) await run("/bin/launchctl", ["bootstrap", domain, agent]);
}

async function accessibilityCommand(argument: string): Promise<boolean> {
  const { stdout } = await run(helper, [argument]);
  if (stdout.trim() === "true") return true;
  if (stdout.trim() === "false") return false;
  throw new Error("Unable to determine Accessibility permission status.");
}

export async function getAccessibilityStatus(): Promise<boolean> {
  return accessibilityCommand("--accessibility-status");
}

export async function requestAccessibility(): Promise<boolean> {
  return accessibilityCommand("--request-accessibility");
}
