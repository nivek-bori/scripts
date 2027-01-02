import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

test("Pause MyDay validates both fields and waits for the app to confirm", async (t) => {
  const home = mkdtempSync("/tmp/myday-pause-");
  const dir = home + "/Library/Application Support/Myday/myday.pause";
  const script = fileURLToPath(new URL("../pause-myday.sh", import.meta.url));
  const run = (...args) => promisify(execFile)(script, args, { env: { HOME: home } });
  const requests = [];
  let reply = "MyDay paused until test deadline\n";
  const server = createServer((socket) => {
    let line = "";
    socket.on("data", (chunk) => {
      line += chunk;
      if (line.endsWith("\n")) {
        requests.push(line);
        socket.end(reply);
      }
    });
  });
  t.after(() => {
    server.close();
    rmSync(home, { recursive: true, force: true });
  });
  await assert.rejects(run("1"), { stdout: /Open a version of MyDay/ });
  mkdirSync(dir, { recursive: true });
  await new Promise((resolve, reject) => server.once("error", reject).listen(dir + "/command", resolve));
  for (const args of [[], ["", ""], ["0", "0"], ["-1"], ["1.5"], ["", "2m"], ["0", "1+1"], ["1", "2", "3"], ["168", "1"], ["", "10081"], ["99999999999999999"]]) {
    await assert.rejects(run(...args), { code: 1 });
  }
  assert.deepEqual(requests, []);
  for (const args of [["", "15"], ["2"], ["01", "08"], ["0", "90"], ["167", "60"], ["", "10080"]]) {
    assert.equal((await run(...args)).stdout, reply);
  }
  assert.deepEqual(requests, ["15m\n", "120m\n", "68m\n", "90m\n", "10080m\n", "10080m\n"]);
  reply = "";
  await assert.rejects(run("1", "30"), { stdout: /Pause unconfirmed/ });
});
