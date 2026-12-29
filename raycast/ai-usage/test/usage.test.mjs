import assert from "node:assert/strict";
import { test } from "node:test";
import {
  mainWindow, normalizeBlob, normalizeClaude, normalizeCodex, percentLabel, refresh, refreshInterval,
  remaining, restoreSnapshot, retryAfter, UsageError,
} from "../src/usage.ts";

test("Codex uses the standard limit ID and recognizes weekly-only or dual windows", () => {
  const weekly = { usedPercent: 15, windowDurationMins: 10080, resetsAt: 1234 };
  const hourly = { usedPercent: 87, windowDurationMins: 300, resetsAt: 456 };
  const reading = normalizeCodex({
    rateLimitsByLimitId: { codex: { primary: weekly, secondary: null } },
    rateLimits: { primary: hourly, secondary: null },
  });
  assert.equal(reading.windows.length, 1);
  assert.equal(reading.windows[0].label, "7d");
  assert.equal(reading.windows[0].resetsAt, 1234000);
  const dual = normalizeCodex({ rateLimits: { primary: weekly, secondary: hourly } });
  assert.equal(mainWindow(dual)?.label, "5h");
  assert.throws(() => normalizeCodex({}), { message: "unavailable" });
});

test("Missing and invalid percentages never imply a full allowance", () => {
  for (const usedPercent of [undefined, null, "0", NaN, Infinity]) {
    assert.equal(normalizeCodex({ rateLimits: { primary: { usedPercent } } }).windows.length, 0);
  }
  assert.equal(normalizeBlob({ dailyUsedPercent: -1 }).windows[0].usedPercent, 0);
  assert.equal(normalizeBlob({ dailyUsedPercent: 103 }).windows[0].usedPercent, 100);
  assert.equal(percentLabel(0.4), "<1%");
});

test("Blob reads daily and metered allowances, including unconfigured and unlimited states", () => {
  assert.deepEqual(normalizeBlob({ unlimited: true }), { unlimited: true, windows: [] });
  assert.deepEqual(normalizeBlob({ configured: false }), { windows: [] });
  assert.deepEqual(normalizeBlob({ dailyUsedPercent: 42, resetsAt: 12345 }).windows[0],
    { id: "daily", label: "Daily", usedPercent: 42, resetsAt: 12345, detailOnly: undefined });
  const values = normalizeBlob({ meters: [{ name: "weekly", usedPercent: 80 }, { name: "interactive", usedPercent: 20 }] });
  assert.equal(mainWindow(values)?.id, "weekly");
  assert.throws(() => normalizeBlob({ creditsBalanceUsd: 10 }), { message: "unavailable" });
});

test("Claude selects a general usage window, with OAuth weekly only as a fallback", () => {
  const day = { utilization: 35, resets_at: "2026-12-29T00:00:00Z" };
  const reading = normalizeClaude({
    five_hour: { utilization: 42 },
    seven_day: day,
    seven_day_sonnet: { utilization: 95 },
    seven_day_oauth_apps: { utilization: 99 },
  });
  assert.equal(reading.windows.length, 4);
  assert.equal(reading.windows[1].resetsAt, Date.parse(day.resets_at));
  assert.equal(mainWindow(reading)?.id, "five_hour");
  assert.equal(mainWindow(normalizeClaude({ seven_day: null, seven_day_oauth_apps: day }))?.id, "seven_day_oauth_apps");
  assert.equal(remaining(reading.windows[1], Date.parse(day.resets_at)), undefined);
  assert.throws(() => normalizeClaude({}), { message: "unavailable" });
});

test("Refresh keeps independent results and original stale timestamps, clearing rejected auth", async () => {
  const reading = normalizeBlob({ dailyUsedPercent: 42 });
  const previous = { codex: { reading, fetchedAt: 100 }, claude: { reading, fetchedAt: 200 } };
  const snapshot = await refresh(previous, async (provider) => {
    if (provider === "codex") throw new Error("private details");
    if (provider === "claude") throw new UsageError("sign-in");
    return reading;
  }, () => 1000);
  assert.equal(snapshot.codex.issue, "unavailable");
  assert.equal(snapshot.codex.fetchedAt, 100);
  assert.equal(snapshot.codex.reading, reading);
  assert.equal(snapshot.claude.reading, undefined);
  assert.equal(snapshot.claude.issue, "sign-in");
  assert.equal(snapshot.blob.fetchedAt, 1000);
  assert.doesNotMatch(JSON.stringify(snapshot), /private/);
});

test("Automatic refresh honors TTL and persisted cooldown; manual refresh bypasses only TTL", async () => {
  const now = Date.parse("2026-12-29T00:00:00Z");
  assert.equal(retryAfter("90", now), now + 90_000);
  assert.equal(retryAfter("Tue, 29 Dec 2026 00:10:00 GMT", now), now + 600_000);
  assert.equal(retryAfter("invalid", now), now + refreshInterval);

  const attempted = [];
  const read = async (provider) => {
    attempted.push(provider);
    if (provider === "claude") throw new UsageError("cooldown", now + 600_000);
    return { windows: [] };
  };
  const initial = await refresh({}, read, () => now);
  attempted.length = 0;
  const restored = restoreSnapshot(JSON.parse(JSON.stringify(initial)));
  await refresh(restored, read, () => now + 1_000);
  assert.deepEqual(attempted, []);
  await refresh(restored, read, () => now + 1_000, true);
  assert.deepEqual(attempted.sort(), ["blob", "codex"]);
  attempted.length = 0;
  await refresh(restored, read, () => now + 600_000);
  assert.deepEqual(attempted.sort(), ["blob", "claude", "codex"]);
});

test("Cached usage rejects malformed data without discarding another provider", () => {
  assert.deepEqual(restoreSnapshot(null), {});
  assert.deepEqual(restoreSnapshot([]), {});
  const snapshot = restoreSnapshot({
    claude: { fetchedAt: 1000, attemptedAt: 1000, reading: { windows: [{ id: "bad", usedPercent: "0" }] } },
    blob: { fetchedAt: 1000, attemptedAt: 1000, reading: { windows: [{ id: "daily", label: "Daily", usedPercent: 15 }] } },
  });
  assert.equal(snapshot.claude, undefined);
  assert.equal(mainWindow(snapshot.blob.reading).usedPercent, 15);
});
