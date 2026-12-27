import assert from "node:assert/strict";
import { test } from "node:test";
import { ACTIONS, filterActions, getAction } from "../src/catalog";

const IDS = [
  "proof_window",
  "show_focus_proof",
  "test_proof_ui",
  "preview_verified_notification",
  "test_grace_countdown",
  "dictation",
] as const;

test("catalog has every migrated Focus menu action in fixed order", () => {
  assert.deepEqual(ACTIONS.map(({ id, title }) => ({ id, title })), [
    { id: "proof_window", title: "Proof Window" },
    { id: "show_focus_proof", title: "Show Focus proof" },
    { id: "test_proof_ui", title: "Test Focus proof UI" },
    { id: "preview_verified_notification", title: "Preview verified notification" },
    { id: "test_grace_countdown", title: "Test grace countdown" },
    { id: "dictation", title: "Dictation" },
  ]);
  assert.ok(Object.isFrozen(ACTIONS));
  assert.ok(ACTIONS.every((action) => Object.isFrozen(action) && Object.isFrozen(action.keywords)));
});

test("empty and shared-term searches keep catalog order across repeated calls", () => {
  for (const query of ["", "  \t ", "focus", "window", "proof", "", "focus"]) {
    assert.deepEqual(filterActions(query).map((action) => action.id),
      query === "window" ? ["proof_window", "show_focus_proof"]
        : query === "proof" ? ["proof_window", "show_focus_proof", "test_proof_ui", "preview_verified_notification"]
          : query === "focus" ? ["proof_window", "show_focus_proof", "test_proof_ui", "preview_verified_notification", "test_grace_countdown"]
            : [...IDS]);
  }
});

test("search matches titles, descriptions and keywords, ignoring case and extra whitespace", () => {
  assert.deepEqual(filterActions("PROOF window").map((action) => action.id), ["proof_window", "show_focus_proof"]);
  assert.deepEqual(filterActions("verified checkmark").map((action) => action.id), ["preview_verified_notification"]);
  assert.deepEqual(filterActions("progress").map((action) => action.id), ["proof_window", "show_focus_proof"]);
  assert.deepEqual(filterActions("toggle").map((action) => action.id), ["proof_window"]);
  assert.deepEqual(filterActions("grace countdown").map((action) => action.id), ["test_grace_countdown"]);
  assert.deepEqual(filterActions("TEST check").map((action) => action.id), ["preview_verified_notification"]);
  assert.deepEqual(filterActions("DICTATION").map((action) => action.id), ["dictation"]);
  assert.deepEqual(filterActions("whisper record").map((action) => action.id), ["dictation"]);
  assert.deepEqual(filterActions("control+option+l").map((action) => action.id), ["dictation"]);
  assert.deepEqual(filterActions("proof dictation"), []);
  assert.deepEqual(filterActions("nonexistent"), []);
});

test("lookup rejects unknown IDs, including object keys and Lua injection", () => {
  IDS.forEach((id, index) => assert.equal(getAction(id), ACTIONS[index]));
  for (const id of ["", "dictation ", "__proto__", "constructor", 'proof_window"); os.execute("bad")']) {
    assert.throws(() => getAction(id), /Unknown Hammerspoon action/);
  }
});
