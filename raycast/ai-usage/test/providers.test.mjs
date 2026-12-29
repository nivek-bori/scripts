import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { claudeProfile, claudeService, claudeToken, claudeUsage } from "../src/providers.ts";
import { codexRequest, run } from "../src/process.ts";

test("Claude resolves one profile for both credential sources", () => {
  const home = "/fixture";
  const standard = { file: "/fixture/.claude/.credentials.json", service: "Claude Code-credentials" };
  assert.deepEqual(claudeProfile({}, home), standard);
  const custom = { CLAUDE_CONFIG_DIR: "/config", CLAUDE_SECURESTORAGE_CONFIG_DIR: "/secure" };
  assert.deepEqual(claudeProfile(custom, home),
    { file: "/secure/.credentials.json", service: claudeService("/secure") });
  assert.deepEqual(claudeProfile({ ...custom, CLAUDE_SECURESTORAGE_CONFIG_DIR: "" }, home), standard);
  const literal = "/fixture/.claude";
  assert.equal(claudeService(literal),
    `Claude Code-credentials-${createHash("sha256").update(literal).digest("hex").slice(0, 8)}`);
  assert.equal(claudeService("/Cafe\u0301"), claudeService("/Caf\u00e9"));
});

test("Claude requires a nonexpired profile token with the usage scope when declared", () => {
  const base = { accessToken: "synthetic-token", expiresAt: 200 };
  assert.equal(claudeToken({ claudeAiOauth: base }, 100), base.accessToken);
  for (const override of [{ expiresAt: 100 }, { scopes: ["user:inference"] }, { accessToken: "  " }]) {
    assert.throws(() => claudeToken({ claudeAiOauth: { ...base, ...override } }, 100), { message: "sign-in" });
  }
});

test("Claude usage requests reject redirects and redact failures", async () => {
  const signal = AbortSignal.timeout(2000);
  const token = "synthetic-token";
  const request = (status, headers = {}) => async (url, options) => {
    assert.equal(url, "https://api.anthropic.com/api/oauth/usage");
    assert.equal(options.redirect, "error");
    assert.equal(options.headers.Authorization, `Bearer ${token}`);
    if (status === 302) throw new Error("redirect with sensitive details");
    return new Response("sensitive upstream body", { status, headers });
  };
  await assert.rejects(claudeUsage(token, "1.2.3", signal, request(302)), { message: "unavailable" });
  await assert.rejects(claudeUsage(token, "1.2.3", signal, request(401)), { message: "sign-in" });
  await assert.rejects(claudeUsage(token, "1.2.3", signal, request(503)), { message: "unavailable" });
  const start = Date.now();
  await assert.rejects(claudeUsage(token, "1.2.3", signal, request(429, { "Retry-After": "60" })),
    (error) => error.message === "cooldown" && error.cooldownUntil >= start + 60_000);
});

test("CLI errors and timeouts resolve to sanitized errors", async () => {
  await assert.rejects(run("/usr/bin/false", [], AbortSignal.timeout(1000)), { message: "unavailable" });
  await assert.rejects(run("/bin/sleep", ["5"], AbortSignal.timeout(60)), { message: "timeout" });
  await assert.rejects(codexRequest("/usr/bin/false", AbortSignal.timeout(1000)), { message: "unavailable" });
  const fixture = fileURLToPath(new URL("./fixtures/codex", import.meta.url));
  const result = await codexRequest(fixture, AbortSignal.timeout(1000));
  assert.equal(result.rateLimits.primary.usedPercent, 55);
});
