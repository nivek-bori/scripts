import { environment } from "@raycast/api";
import { fill, remaining, shareLabel } from "./usage.ts";
import type { Display, Provider, Record, Window } from "./usage.ts";

export function countdown(until: number, now: number): string {
  const minutes = Math.max(1, Math.ceil((until - now) / 60_000));
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor(minutes / 60) % 24;
  if (days) return hours ? `${days}d ${hours}h` : `${days}d`;
  if (hours) return minutes % 60 ? `${hours}h ${minutes % 60}m` : `${hours}h`;
  return `${minutes}m`;
}

const issueLabels = {
  "missing-cli": "CLI missing",
  "sign-in": "Sign in needed",
  keychain: "Keychain access needed",
  cooldown: "Rate limited",
  unavailable: "Usage unavailable",
  timeout: "Refresh timed out",
};

export function percent(window: Window, now: number, display: Display): string {
  const left = remaining(window, now);
  return left === undefined ? "Awaiting refresh" : shareLabel(left, display);
}

export function status(record: Record | undefined, now: number): string {
  if (!record) return "Loading…";
  if (record.cooldownUntil && record.cooldownUntil > now) return `Retry in ${countdown(record.cooldownUntil, now)}`;
  return record.issue ? issueLabels[record.issue] : "Usage unavailable";
}

export function reset(window: Window, now: number): string {
  return window.resetsAt === undefined ? "Reset unknown" :
    window.resetsAt <= now ? "Reset passed" : `Resets in ${countdown(window.resetsAt, now)}`;
}

export function usageColor(left?: number): string {
  const dark = environment.theme === "dark";
  return left === undefined ? (dark ? "#a4abb5" : "#68717d")
    : left <= 20 ? (dark ? "#ff6b68" : "#c52f2b")
    : left <= 40 ? (dark ? "#ffc94b" : "#a67700")
    : dark ? "#68d8a3" : "#18764d";
}

export function ring(provider: Provider, display: Display, left?: number): string {
  const dark = environment.theme === "dark";
  const color = usageColor(left);
  const glyph = { codex: "M20 12 Q17 9 14 11 Q10 13 12 18 Q15 23 20 20",
    claude: "M20 12 Q17 9 14 11 Q10 13 12 18 Q15 23 20 20",
    blob: "M13 21 V11 H16.5 Q21 11 20 14 Q19.5 16 13 16 M16.5 16 Q21 16 20.5 19 Q20 21 17 21 Z" };
  const filled = left === undefined ? 0 : fill(left, display);
  const arc = filled ? `<circle cx="16" cy="16" r="12.5" stroke="${color}" stroke-dasharray="${filled * 25 * Math.PI} 79" stroke-linecap="round" transform="rotate(-90 16 16)"/>` : "";
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" width="32" height="32">
    <g fill="none" stroke-width="3"><circle cx="16" cy="16" r="12.5" stroke="${dark ? "#333b3b" : "#d7dada"}"/>${arc}</g>
    <path d="${glyph[provider]}" fill="none" stroke="${color}" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}
