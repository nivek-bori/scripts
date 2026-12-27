import assert from "node:assert/strict";
import { test } from "node:test";
import { createActionRunner, runActionWithFeedback } from "../src/runner";
import { BridgeResult } from "../src/transport";

const executed: BridgeResult = { ok: true, status: "executed", message: "Window toggled." };

test("dispatch waits for Raycast to finish closing and suppresses rapid double dispatch", async () => {
  const events: string[] = [];
  let finishClose!: () => void;
  let finishDispatch!: (result: BridgeResult) => void;
  const closed = new Promise<void>((resolve) => { finishClose = resolve; });
  const dispatched = new Promise<BridgeResult>((resolve) => { finishDispatch = resolve; });
  const run = createActionRunner({
    closeWindow: () => { events.push("close"); return closed; },
    dispatch: (id) => { events.push(id); return dispatched; },
    onBusyChange: (busy) => events.push(`busy:${busy}`),
  });
  const first = run("proof_window");
  assert.deepEqual(events, ["busy:true", "close"]);
  assert.equal(await run("dictation"), undefined);
  finishClose();
  await closed;
  assert.deepEqual(events, ["busy:true", "close", "proof_window"]);
  assert.equal(await run("proof_window"), undefined);
  finishDispatch(executed);
  assert.deepEqual(await first, executed);
  assert.deepEqual(events, ["busy:true", "close", "proof_window", "busy:false"]);
  assert.deepEqual(await run("test_proof_ui"), executed);
  assert.deepEqual(events.slice(4), ["busy:true", "close", "test_proof_ui", "busy:false"]);
  assert.deepEqual(await run("dictation"), executed);
  assert.deepEqual(events.slice(8), ["busy:true", "close", "dictation", "busy:false"]);
});

test("unknown IDs are rejected without closing Raycast", async () => {
  const events: string[] = [];
  const run = createActionRunner({
    closeWindow: async () => { events.push("close"); },
    dispatch: async () => { events.push("dispatch"); return executed; },
    onBusyChange: (busy) => events.push(`busy:${busy}`),
  });
  await assert.rejects(run("unknown"), /Unknown Hammerspoon action/);
  assert.deepEqual(events, []);
});

test("failed close prevents dispatch, resets busy state and is not retried", async () => {
  const events: string[] = [];
  let closes = 0;
  const run = createActionRunner({
    closeWindow: async () => { closes++; if (closes === 1) throw new Error("Raycast close failed"); },
    dispatch: async () => { events.push("dispatch"); return executed; },
    onBusyChange: (busy) => events.push(`busy:${busy}`),
  });
  await assert.rejects(run("proof_window"), /Raycast close failed/);
  assert.equal(closes, 1);
  assert.deepEqual(events, ["busy:true", "busy:false"]);
  assert.deepEqual(await run("proof_window"), executed);
});

test("failed dispatch resets busy state but only an explicit subsequent call runs again", async () => {
  let dispatches = 0;
  const busyStates: boolean[] = [];
  const run = createActionRunner({
    closeWindow: async () => undefined,
    dispatch: async () => { dispatches++; if (dispatches === 1) throw new Error("Action failed"); return executed; },
    onBusyChange: (busy) => busyStates.push(busy),
  });
  await assert.rejects(run("proof_window"), /Action failed/);
  assert.equal(dispatches, 1);
  assert.deepEqual(busyStates, [true, false]);
  assert.deepEqual(await run("proof_window"), executed);
  assert.equal(dispatches, 2);
  assert.deepEqual(busyStates, [true, false, true, false]);
});

test("an action error is reported through the HUD after closing, with no retry", async () => {
  const events: string[] = [];
  const run = createActionRunner({
    closeWindow: async () => { events.push("closed"); },
    dispatch: async () => { events.push("dispatch"); throw new Error("Automation access was denied."); },
    onBusyChange: () => undefined,
  });
  await runActionWithFeedback("proof_window", run, async (message) => { events.push(message); });
  assert.deepEqual(events, ["closed", "dispatch", "Hammerspoon Action Failed: Automation access was denied."]);
});

test("unchanged is informational and successful execution has no decorative feedback", async () => {
  const messages: string[] = [];
  const hud = async (message: string) => { messages.push(message); };
  const unchanged: BridgeResult = { ok: true, status: "unchanged", message: "Busy or already focused." };
  await runActionWithFeedback("proof_window", async () => unchanged, hud);
  assert.deepEqual(messages, ["Busy or already focused."]);
  await runActionWithFeedback("proof_window", async () => executed, hud);
  await runActionWithFeedback("proof_window", async () => undefined, hud);
  assert.deepEqual(messages, ["Busy or already focused."]);
});
