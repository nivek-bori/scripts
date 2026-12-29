import { access, open } from "node:fs/promises";
import { constants } from "node:fs";
import { createHash } from "node:crypto";
import { homedir } from "node:os";
import { delimiter, isAbsolute, join } from "node:path";
import { codexRequest, maxBytes, parse, run } from "./process.ts";
import { normalizeBlob, normalizeClaude, normalizeCodex, object, retryAfter, UsageError } from "./usage.ts";
import type { Provider, Reading } from "./usage.ts";

export type Paths = { [P in Provider as `${P}Path`]?: string };

async function executable(provider: Provider, preference?: string): Promise<string> {
  const directories = [
    join(homedir(), ".local/bin"), "/opt/homebrew/bin", "/usr/local/bin",
    ...(process.env.PATH ?? "").split(delimiter).filter(isAbsolute),
  ];
  const paths = [preference?.trim(), ...directories.map((dir) => join(dir, provider))];
  for (const path of paths) {
    if (!path || !isAbsolute(path)) continue;
    try {
      await access(path, constants.X_OK);
      return path;
    } catch {
      continue;
    }
  }
  throw new UsageError("missing-cli");
}

export function claudeService(dir: string | undefined): string {
  const name = "Claude Code-credentials";
  if (!dir) return name;
  const suffix = createHash("sha256").update(dir.normalize("NFC")).digest("hex").slice(0, 8);
  return `${name}-${suffix}`;
}

export function claudeToken(raw: unknown, now = Date.now()): string {
  const { accessToken, expiresAt, scopes } = object(object(raw).claudeAiOauth);
  if (typeof accessToken !== "string" || !accessToken || /\s/.test(accessToken) ||
    typeof expiresAt !== "number" || !Number.isFinite(expiresAt) || expiresAt <= now ||
    (scopes !== undefined && (!Array.isArray(scopes) || !scopes.includes("user:profile")))) {
    throw new UsageError("sign-in");
  }
  return accessToken;
}

export function claudeProfile(env: NodeJS.ProcessEnv, home: string) {
  const selectedDir = env.CLAUDE_SECURESTORAGE_CONFIG_DIR ?? env.CLAUDE_CONFIG_DIR;
  return {
    file: join(selectedDir || join(home, ".claude"), ".credentials.json"),
    service: claudeService(selectedDir),
  };
}

async function readClaudeToken(script: string, signal: AbortSignal, manual: boolean): Promise<string> {
  const profile = claudeProfile(process.env, homedir());
  let credentials: string | undefined;
  try {
    const file = await open(profile.file, constants.O_RDONLY | constants.O_NONBLOCK);
    try {
      const stat = await file.stat();
      if (!stat.isFile() || stat.size > maxBytes) throw new UsageError("unavailable");
      const buffer = Buffer.alloc(maxBytes + 1);
      const { bytesRead } = await file.read(buffer, 0, buffer.length, 0);
      if (bytesRead > maxBytes) throw new UsageError("unavailable");
      credentials = buffer.toString("utf8", 0, bytesRead);
    } finally {
      await file.close();
    }
  } catch (error) {
    if (object(error).code !== "ENOENT") throw new UsageError("unavailable");
  }

  if (credentials === undefined) {
    const result = object(parse(await run("/usr/bin/osascript",
      ["-l", "JavaScript", script, profile.service, manual ? "manual" : "automatic"], signal)));
    if (result.status === -25300) throw new UsageError("sign-in");
    if (result.status !== 0 || typeof result.value !== "string") throw new UsageError("keychain");
    credentials = result.value;
  }

  return claudeToken(parse(credentials));
}

export async function claudeUsage(
  token: string,
  version: string,
  signal: AbortSignal,
  request = fetch,
): Promise<Reading> {
  try {
    const response = await request("https://api.anthropic.com/api/oauth/usage", {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "application/json",
        "anthropic-beta": "oauth-2025-04-20",
        "User-Agent": `claude-code/${version}`,
      },
      redirect: "error",
      signal,
    });
    if (!response.ok) {
      void response.body?.cancel().catch(() => {});
      if (response.status === 401 || response.status === 403) throw new UsageError("sign-in");
      if (response.status === 429) throw new UsageError("cooldown", retryAfter(response.headers.get("Retry-After"), Date.now()));
      throw new UsageError("unavailable");
    }
    if (!response.body) throw new UsageError("unavailable");

    const reader = response.body.getReader();
    let bytes = 0;
    const chunks: Uint8Array[] = [];
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxBytes) {
        void reader.cancel().catch(() => {});
        throw new UsageError("unavailable");
      }
      chunks.push(value);
    }
    return normalizeClaude(parse(Buffer.concat(chunks).toString("utf8")));
  } catch (error) {
    if (error instanceof UsageError) throw error;
    throw new UsageError(signal.aborted ? "timeout" : "unavailable");
  }
}

export async function readProvider(provider: Provider, script: string, paths: Paths = {}, manual = false): Promise<Reading> {
  const signal = AbortSignal.timeout(15_000);
  const file = await executable(provider, paths[`${provider}Path`]);

  switch (provider) {
    case "codex":
      return normalizeCodex(await codexRequest(file, signal));
    case "blob": {
      const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^(BLOB|AGENT)_/.test(key)));
      return normalizeBlob(parse(await run(file, ["platform", "getBilling", "--json", "{}"], signal, env, true)));
    }
    case "claude": {
      const version = (await run(file, ["--version"], signal)).match(/^\s*(\d+\.\d+\.\d+(?:-[a-z0-9.-]+)?)/i)?.[1];
      if (!version) throw new UsageError("unavailable");
      return claudeUsage(await readClaudeToken(script, signal, manual), version, signal);
    }
  }
}
