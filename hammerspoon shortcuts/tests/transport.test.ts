import assert from "node:assert/strict";
import { test } from "node:test";
import { APPLESCRIPT, parseBridgeResult, PROCESS_OPTIONS, ProcessRunner, runHammerspoonAction } from "../src/transport";

const executed = { ok: true, status: "executed", message: "Window toggled." } as const;

test("all actions use the fixed osascript program, allowlisted Lua and no shell", async () => {
  for (const id of ["proof_window", "show_focus_proof", "test_proof_ui", "preview_verified_notification", "test_grace_countdown", "dictation"] as const) {
    let calls = 0;
    const execute: ProcessRunner = async (file, args, options) => {
      calls++;
      assert.equal(file, "/usr/bin/osascript");
      assert.equal(args.length, 3);
      assert.deepEqual(args.slice(0, 2), ["-e", APPLESCRIPT]);
      assert.equal(args[2], `if type(hammerspoonActions) ~= "table" or type(hammerspoonActions.run) ~= "function" then return hs.json.encode({ok=false,status="error",message="Hammerspoon Actions bridge is not loaded. Load hammerspoon-actions.lua after Focus in your Hammerspoon configuration."}) end; return hammerspoonActions.run("${id}")`);
      assert.deepEqual(options, { encoding: "utf8", timeout: 10_000, maxBuffer: 65_536, shell: false });
      assert.equal(options, PROCESS_OPTIONS);
      return { stdout: `${JSON.stringify(executed)}\n`, stderr: "" };
    };
    assert.deepEqual(await runHammerspoonAction(id, execute), executed);
    assert.equal(calls, 1);
  }
  assert.equal(APPLESCRIPT, `on run argv
  if not (application "Hammerspoon" is running) then
    error "Hammerspoon is not running. Open Hammerspoon before running an action." number -600
  end if
  tell application "Hammerspoon"
    return execute lua code (item 1 of argv)
  end tell
end run`);
});

test("unknown IDs are rejected before any process invocation", async () => {
  let calls = 0;
  const execute: ProcessRunner = async () => {
    calls++;
    return { stdout: JSON.stringify(executed), stderr: "" };
  };
  for (const id of ["dictation ", "__proto__", "constructor", 'proof_window"); error("bad")']) {
    await assert.rejects(runHammerspoonAction(id, execute), /Unknown Hammerspoon action/);
  }
  assert.equal(calls, 0);
});

test("unchanged or busy results are informational, not hard failures", async () => {
  const unchanged = { ok: true, status: "unchanged", message: "No change; the action is unavailable or already active." } as const;
  for (const id of ["show_focus_proof", "test_grace_countdown"] as const) {
    assert.deepEqual(await runHammerspoonAction(id, async () => ({
      stdout: JSON.stringify(unchanged), stderr: "",
    })), unchanged);
  }
});

test("malformed output and inconsistent envelopes fail without retry", async () => {
  const outputs = [
    "", "not JSON", '"JSON encoded twice"', "null", "[]", "{}",
    JSON.stringify({ ok: true, status: "executed" }),
    JSON.stringify({ ok: true, status: "executed", message: "  " }),
    JSON.stringify({ ok: "true", status: "executed", message: "Done" }),
    JSON.stringify({ ok: true, status: "error", message: "Failed" }),
    JSON.stringify({ ok: false, status: "unchanged", message: "Busy" }),
    JSON.stringify({ ok: true, status: "unknown", message: "Done" }),
    `${JSON.stringify(executed)}\nextra output`,
  ];
  for (const stdout of outputs) {
    let calls = 0;
    await assert.rejects(runHammerspoonAction("proof_window", async () => {
      calls++;
      return { stdout, stderr: "" };
    }), /invalid (JSON|action response)/);
    assert.equal(calls, 1);
  }
});

test("bridge failure and missing-bridge messages are preserved with no retry", async () => {
  for (const message of ["Focus is not loaded.", "Hammerspoon Actions bridge is not loaded.", "Action failed: test exception."]) {
    let calls = 0;
    const result = { ok: false, status: "error", message } as const;
    assert.deepEqual(parseBridgeResult(JSON.stringify(result)), result);
    await assert.rejects(runHammerspoonAction("proof_window", async () => {
      calls++;
      return { stdout: JSON.stringify(result), stderr: "" };
    }), (error: Error) => error.message === message);
    assert.equal(calls, 1);
  }
});

test("process errors are readable, and neither launch nor retry is attempted", async () => {
  const failures = [
    { error: Object.assign(new Error("Command failed"), { stderr: "Not authorized to send Apple events to Hammerspoon. (-1743)" }), expected: /Automation.*denied.*System Settings/ },
    { error: new Error("Hammerspoon is not running. (-600)"), expected: /Hammerspoon is not running or is unavailable/ },
    { error: new Error('Can\'t get application "Hammerspoon". (-10814)'), expected: /Hammerspoon is not running or is unavailable/ },
    { error: new Error("attempt to index a nil value (global 'hammerspoonActions')"), expected: /bridge is unavailable.*after Focus/ },
    { error: Object.assign(new Error("Process timeout"), { killed: true }), expected: /may still have run; it was not retried/ },
    { error: Object.assign(new Error("Process timeout"), { code: "ETIMEDOUT" }), expected: /may still have run; it was not retried/ },
    { error: Object.assign(new Error(`Command failed: ${APPLESCRIPT}`), { killed: true }), expected: /may still have run; it was not retried/ },
    { error: new Error("Apple event timed out. (-1712)"), expected: /may still have run; it was not retried/ },
    { error: Object.assign(new Error("spawn failed"), { code: "ENOENT" }), expected: /AppleScript transport.*unavailable/ },
    { error: Object.assign(new Error("Command failed"), { stderr: "Hammerspoon connection interrupted" }), expected: /Could not run.*connection interrupted/ },
    { error: null, expected: /Unknown AppleScript transport failure/ },
  ];
  for (const { error, expected } of failures) {
    let calls = 0;
    await assert.rejects(runHammerspoonAction("proof_window", async () => {
      calls++;
      throw error;
    }), expected);
    assert.equal(calls, 1);
  }
});
