import assert from "node:assert/strict";
import { test } from "node:test";
import {
  dailyAllowance, dailyValue, fill, parseBudget, refresh, restoreSnapshot, shareLabel, track, UsageError, visibleRings,
} from "../src/usage.ts";

const day = 86_400_000;
const midnight = new Date(2027, 0, 6).getTime();
const now = midnight + day / 2;
const reset = midnight + 4 * day;
const week = (usedPercent, resetsAt = reset) => ({ windows: [{ id: "primary", label: "7d", usedPercent, resetsAt }] });
const sample = (at, usedPercent, resetsAt = reset) => ({ at, usedPercent, resetsAt });
const record = (used, history, fetchedAt = now, resetsAt = reset) => ({ reading: week(used, resetsAt), fetchedAt, history });
const close = (actual, expected) => assert.ok(Math.abs(actual - expected) < 1e-6, `${actual} != ${expected}`);

test("Worked example: 38% used, 31% before today, 4 days left", () => {
  const daily = dailyAllowance(record(38, [sample(midnight, 31)]), now);
  close(daily.allowance, 11);
  close(daily.usedToday, 7);
  assert.equal(daily.estimated, false);
  assert.equal(dailyValue(daily, "left"), "36% left");
  assert.equal(dailyValue(daily, "used"), "64% used");
  assert.equal(shareLabel(0.5, "used"), ">99% used");
  close(fill(daily.left, "left") + fill(daily.left, "used"), 1);
});

test("A first run has no baseline until a reading precedes midnight", () => {
  assert.equal(dailyAllowance(record(14, undefined), now), "no-baseline");
  assert.equal(dailyAllowance(record(14, [sample(midnight + 60_000, 2)]), now), "no-baseline");
  const tomorrow = dailyAllowance(record(15, track([], week(14), now), midnight + day + 60_000), midnight + day + 60_000);
  assert.equal(tomorrow.estimated, true);
});

test("Differing readings around midnight are marked estimated, however close", () => {
  for (const gap of [60_000, day / 4, 2 * day]) {
    const daily = dailyAllowance(record(38, [sample(midnight - gap, 30), sample(midnight + Math.min(gap, day / 4), 34)]), now);
    assert.ok(daily.usedToday > 4 && daily.usedToday < 8);
    assert.equal(daily.estimated, true);
    assert.match(dailyValue(daily, "left"), /^~\d+% left$/);
    assert.match(dailyValue(daily, "used"), /^~\d+% used$/);
  }
});

test("Equal readings around midnight are measured, including after a flat run is compacted", () => {
  let history = [];
  for (const at of [-2 * 3600_000, -300_000, 300_000, 3600_000]) history = track(history, week(2), midnight + at);
  const daily = dailyAllowance(record(14, history), now);
  close(daily.usedToday, 12);
  assert.equal(daily.estimated, false);
  assert.equal(dailyValue(daily, "left"), "34% left");
});

test("A window that starts today, and readings from the last one, begin at zero", () => {
  const next = now - 60_000 + 7 * day;
  const daily = dailyAllowance(record(3, [sample(midnight - 60_000, 90, now - 60_000)], now, next), now);
  close(daily.usedToday, 3);
  assert.equal(daily.estimated, false);
  close(daily.allowance, 75 / ((next - midnight) / day));
});

test("A stale reading from before midnight is an estimate with nothing used today", () => {
  const daily = dailyAllowance(record(31, undefined, midnight - 3600_000), now);
  close(daily.usedToday, 0);
  close(daily.allowance, 11);
  assert.equal(daily.estimated, true);
});

test("Readings from a clock set ahead are ignored, and higher ones are capped after an early reset", () => {
  const history = [sample(midnight - 60_000, 80), sample(now + day, 5)];
  close(dailyAllowance(record(10, history), now).usedToday, 0);
  assert.deepEqual(track(history, week(10), now), [sample(midnight - 60_000, 10), sample(now, 10)]);
});

test("A clock moved backwards does not stall automatic refresh", async () => {
  let reads = 0;
  await refresh({ codex: { attemptedAt: now + day } }, async () => (reads++, week(1)), () => now);
  assert.equal(reads, 3);
});

test("The last partial day gets the whole remaining budget", () => {
  const end = midnight + day / 2 + 3600_000;
  const daily = dailyAllowance(record(60, [sample(midnight, 50, end)], now, end), now);
  close(daily.allowance, 25);
});

test("Spent and overdrawn budgets have nothing left", () => {
  const spent = dailyAllowance(record(82, [sample(midnight, 80)]), now);
  assert.ok(spent.allowance <= 0);
  assert.equal(spent.left, 0);
  const over = dailyAllowance(record(50, [sample(midnight, 31)]), now);
  close(over.left, (11 - 19) / 11 * 100);
  assert.equal(fill(over.left, "left"), 0);
  assert.equal(fill(over.left, "used"), 1);
});

test("Missing, undated or expired weekly data has no allowance", () => {
  assert.equal(dailyAllowance(undefined, now), undefined);
  assert.equal(dailyAllowance({ reading: { windows: [] }, fetchedAt: now }, now), undefined);
  assert.equal(dailyAllowance({ reading: { windows: [{ id: "primary", label: "7d", usedPercent: 1 }] }, fetchedAt: now }, now), undefined);
  assert.equal(dailyAllowance(record(1, [], now, now), now), undefined);
});

test("History keeps the ends of a flat run and survives restore and failed refreshes", async () => {
  let history = [];
  for (const at of [1, 2, 3, 4]) history = track(history, week(10), at);
  assert.deepEqual(history.map((entry) => entry.at), [1, 4]);
  const first = await refresh({}, async () => week(10), () => now);
  assert.equal(first.blob.history, undefined);
  const failed = await refresh(restoreSnapshot(JSON.parse(JSON.stringify(first))), async () => {
    throw new UsageError("sign-in");
  }, () => now + day, true);
  assert.deepEqual(restoreSnapshot(JSON.parse(JSON.stringify(failed))).codex.history, [sample(now, 10)]);
});

test("Rings keep their order and hide without a connection", () => {
  const ids = (snapshot) => visibleRings(snapshot).map((ring) => ring.id);
  assert.deepEqual(ids({}), ["codex-daily", "blob", "codex", "claude"]);
  for (const issue of ["missing-cli", "sign-in", "keychain"]) {
    assert.deepEqual(ids({ codex: { issue } }), ["blob", "claude"]);
    assert.deepEqual(ids({ codex: { issue }, blob: { issue }, claude: { issue } }), []);
  }
  assert.deepEqual(ids({ codex: { issue: "timeout", reading: week(1) }, claude: { issue: "unavailable" } }),
    ["codex-daily", "blob", "codex", "claude"]);
});

test("The budget preference falls back to 75", () => {
  assert.equal(parseBudget("60%"), 60);
  for (const value of [undefined, "", "abc", "0", "101", "-5"]) assert.equal(parseBudget(value), 75);
});

test("A clock change does not stretch or shrink a day", () => {
  const zone = process.env.TZ;
  process.env.TZ = "America/Los_Angeles";
  const noon = Date.parse("2027-11-07T12:00:00-08:00");
  const end = Date.parse("2027-11-07T23:30:00-08:00");
  const start = new Date(noon).setHours(0, 0, 0, 0);
  close(dailyAllowance(record(50, [sample(start, 50, end)], noon, end), noon).allowance, 25);
  if (zone === undefined) delete process.env.TZ;
  else process.env.TZ = zone;
});
