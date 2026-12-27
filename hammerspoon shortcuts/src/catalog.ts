export const ACTIONS = Object.freeze([
  Object.freeze({
    id: "proof_window",
    title: "Proof Window",
    description: "Show or hide the existing Focus progress proof window.",
    keywords: Object.freeze(["proof", "progress", "focus", "window", "toggle"]),
  } as const),
  Object.freeze({
    id: "show_focus_proof",
    title: "Show Focus proof",
    description: "Bring the active Focus proof window forward.",
    keywords: Object.freeze(["proof", "progress", "focus", "show", "window"]),
  } as const),
  Object.freeze({
    id: "test_proof_ui",
    title: "Test Focus proof UI",
    description: "Open the proof preview without blocking or releasing Focus.",
    keywords: Object.freeze(["proof", "preview", "test", "focus", "ui"]),
  } as const),
  Object.freeze({
    id: "preview_verified_notification",
    title: "Preview verified notification",
    description: "Show the verified checkmark for three seconds without releasing Focus.",
    keywords: Object.freeze(["proof", "verified", "success", "checkmark", "notification", "preview", "test"]),
  } as const),
  Object.freeze({
    id: "test_grace_countdown",
    title: "Test grace countdown",
    description: "Preview the grace countdown without changing its saved time.",
    keywords: Object.freeze(["grace", "countdown", "timer", "preview", "test", "focus"]),
  } as const),
  Object.freeze({
    id: "dictation",
    title: "Dictation",
    description: "Start or stop Whisper dictation; Control+Option+L still works.",
    keywords: Object.freeze(["dictation", "whisper", "record", "transcribe"]),
  } as const),
] as const);

export type HammerspoonAction = (typeof ACTIONS)[number];
export type ActionId = HammerspoonAction["id"];

export function getAction(id: string): HammerspoonAction {
  const action = ACTIONS.find((candidate) => candidate.id === id);
  if (!action) throw new Error(`Unknown Hammerspoon action: ${id}`);
  return action;
}

export function filterActions(searchText: string): HammerspoonAction[] {
  const terms = searchText.trim().toLowerCase().split(/\s+/).filter(Boolean);
  return ACTIONS.filter((action) => {
    const searchable = [action.title, action.description, ...action.keywords].join(" ").toLowerCase();
    return terms.every((term) => searchable.includes(term));
  });
}
