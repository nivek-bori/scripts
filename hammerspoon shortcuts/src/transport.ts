import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { ActionId, getAction } from "./catalog";

export type BridgeResult =
  | { ok: true; status: "executed" | "unchanged"; message: string }
  | { ok: false; status: "error"; message: string };

export const APPLESCRIPT = `on run argv
  if not (application "Hammerspoon" is running) then
    error "Hammerspoon is not running. Open Hammerspoon before running an action." number -600
  end if
  tell application "Hammerspoon"
    return execute lua code (item 1 of argv)
  end tell
end run`;

const BRIDGE_CHECK = `if type(hammerspoonActions) ~= "table" or type(hammerspoonActions.run) ~= "function" then return hs.json.encode({ok=false,status="error",message="Hammerspoon Actions bridge is not loaded. Load hammerspoon-actions.lua after Focus in your Hammerspoon configuration."}) end; `;

const LUA_CALLS: Readonly<Record<ActionId, string>> = Object.freeze({
  proof_window: `${BRIDGE_CHECK}return hammerspoonActions.run("proof_window")`,
  show_focus_proof: `${BRIDGE_CHECK}return hammerspoonActions.run("show_focus_proof")`,
  test_proof_ui: `${BRIDGE_CHECK}return hammerspoonActions.run("test_proof_ui")`,
  preview_verified_notification: `${BRIDGE_CHECK}return hammerspoonActions.run("preview_verified_notification")`,
  test_grace_countdown: `${BRIDGE_CHECK}return hammerspoonActions.run("test_grace_countdown")`,
  dictation: `${BRIDGE_CHECK}return hammerspoonActions.run("dictation")`,
});

export const PROCESS_OPTIONS = Object.freeze({
  encoding: "utf8" as const,
  timeout: 10_000,
  maxBuffer: 64 * 1024,
  shell: false as const,
});

export type ProcessRunner = (
  file: string,
  args: readonly string[],
  options: typeof PROCESS_OPTIONS,
) => Promise<{ stdout: string; stderr: string }>;

const executeFile = promisify(execFile);
const runProcess: ProcessRunner = (file, args, options) => executeFile(file, [...args], options);

export function parseBridgeResult(stdout: string): BridgeResult {
  let value: unknown;
  try {
    value = JSON.parse(stdout.trim());
  } catch {
    throw new Error("Hammerspoon returned invalid JSON. Check that the Hammerspoon Actions bridge is loaded.");
  }

  if (typeof value !== "object" || value === null) {
    throw new Error("Hammerspoon returned an invalid action response.");
  }
  const result = value as Record<string, unknown>;
  if (typeof result.message !== "string" || !result.message.trim()) {
    throw new Error("Hammerspoon returned an invalid action response: a message is required.");
  }
  if (result.ok === true && (result.status === "executed" || result.status === "unchanged")) {
    return { ok: true, status: result.status, message: result.message };
  }
  if (result.ok === false && result.status === "error") {
    return { ok: false, status: "error", message: result.message };
  }
  throw new Error("Hammerspoon returned an invalid action response: ok and status must agree.");
}

function transportError(error: unknown): Error {
  const failure = error as { message?: unknown; stderr?: unknown; code?: unknown; killed?: unknown } | null;
  const detail = typeof failure?.stderr === "string" && failure.stderr.trim()
    ? failure.stderr.trim()
    : error instanceof Error ? error.message : "Unknown AppleScript transport failure.";
  if (failure?.killed || failure?.code === "ETIMEDOUT" || /(-1712|timed out)/i.test(detail)) {
    return new Error("Hammerspoon did not respond in time. The action may still have run; it was not retried. Check Hammerspoon before running it again.");
  }
  if (failure?.code === "ENOENT") {
    return new Error("The macOS AppleScript transport (/usr/bin/osascript) is unavailable.");
  }
  if (/(-1743|not authorized|not permitted|not allowed to send|automation)/i.test(detail)) {
    return new Error("Automation access to Hammerspoon was denied. Allow Raycast to control Hammerspoon in System Settings > Privacy & Security > Automation.");
  }
  if (/(-600|-10814|hammerspoon is not running|application (isn't|is not) running|can't get application "hammerspoon")/i.test(detail)) {
    return new Error("Hammerspoon is not running or is unavailable. Open Hammerspoon before running an action.");
  }
  if (/hammerspoonActions|hammerspoon-actions/i.test(detail)) {
    return new Error("Hammerspoon Actions bridge is unavailable. Load hammerspoon-actions.lua after Focus in your Hammerspoon configuration.");
  }
  return new Error(`Could not run the Hammerspoon action: ${detail}`);
}

export async function runHammerspoonAction(id: string, execute: ProcessRunner = runProcess): Promise<BridgeResult> {
  const action = getAction(id);
  let stdout: string;
  try {
    ({ stdout } = await execute("/usr/bin/osascript", ["-e", APPLESCRIPT, LUA_CALLS[action.id]], PROCESS_OPTIONS));
  } catch (error) {
    throw transportError(error);
  }
  const result = parseBridgeResult(stdout);
  if (!result.ok) throw new Error(result.message);
  return result;
}
