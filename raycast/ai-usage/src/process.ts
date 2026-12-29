import { execFile, spawn } from "node:child_process";
import { UsageError, object } from "./usage.ts";

export const maxBytes = 256 * 1024;
const authError = /not (logged|signed) in|not authenticated|unauthorized|authentication required|requires? (login|sign.in)|please (log|sign) in/i;

export function parse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    throw new UsageError("unavailable");
  }
}

export function run(
  file: string,
  args: string[],
  signal: AbortSignal,
  env?: NodeJS.ProcessEnv,
  recognizeAuthError = false,
): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(file, args, { encoding: "utf8", signal, env, maxBuffer: maxBytes, killSignal: "SIGKILL" }, (error, stdout, stderr) => {
      if (!error) return resolve(stdout);
      const issue = signal.aborted ? "timeout" : recognizeAuthError && authError.test(stderr) ? "sign-in" : "unavailable";
      reject(new UsageError(issue));
    });
  });
}

export function codexRequest(file: string, signal: AbortSignal): Promise<unknown> {
  return new Promise((resolve, reject) => {
    if (signal.aborted) return reject(new UsageError("timeout"));

    const child = spawn(file, ["app-server", "--stdio"], { stdio: ["pipe", "pipe", "ignore"] });
    let buffer = "";
    let bytes = 0;
    let initialized = false;
    let finished = false;

    const fail = () => finish(new UsageError(signal.aborted ? "timeout" : "unavailable"));
    function finish(error?: UsageError, result?: unknown) {
      if (finished) return;
      finished = true;
      signal.removeEventListener("abort", fail);
      child.stdin.destroy();
      child.stdout.destroy();
      if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
      if (error) reject(error);
      else resolve(result);
    }

    function send(message: object) {
      child.stdin.write(JSON.stringify(message) + "\n");
    }

    signal.addEventListener("abort", fail, { once: true });
    child.once("error", fail);
    child.once("close", fail);
    child.stdin.on("error", fail);
    child.stdout.on("error", fail);
    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk: string) => {
      bytes += Buffer.byteLength(chunk);
      if (bytes > maxBytes) return fail();
      buffer += chunk;
      let newline = buffer.indexOf("\n");
      while (!finished && newline !== -1) {
        try {
          const line = buffer.slice(0, newline);
          buffer = buffer.slice(newline + 1);
          newline = buffer.indexOf("\n");
          if (!line.trim()) continue;
          const message = object(parse(line));
          if (message.id === 1 && !initialized) {
            if (!("result" in message) || message.error) return fail();
            initialized = true;
            send({ method: "initialized" });
            send({ id: 2, method: "account/rateLimits/read", params: { excludeResetCreditDetails: true } });
          } else if (message.id === 2 && initialized) {
            if (message.error) {
              const detail = object(message.error);
              const signedOut = detail.code === 401 || detail.code === 403 ||
                (typeof detail.message === "string" && authError.test(detail.message));
              return finish(new UsageError(signedOut ? "sign-in" : "unavailable"));
            }
            if (!("result" in message)) return fail();
            finish(undefined, message.result);
          }
        } catch {
          return fail();
        }
      }
    });
    send({
      id: 1,
      method: "initialize",
      params: { clientInfo: { name: "raycast_ai_usage", title: "Raycast AI Usage", version: "1.0.0" } },
    });
  });
}
