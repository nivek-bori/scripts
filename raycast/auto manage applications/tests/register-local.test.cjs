const assert = require("node:assert/strict");
const childProcess = require("node:child_process");
const { resolve } = require("node:path");
const { test } = require("node:test");
const { name } = require("../package.json");

test("requests registration for the project root and propagates open failures", (t) => {
  const projectRoot = resolve(__dirname, "..");
  const originalCwd = process.cwd();
  t.after(() => process.chdir(originalCwd));
  process.chdir(__dirname);

  const failure = new Error("open failed");
  const open = t.mock.method(childProcess, "execFileSync", () => {});
  open.mock.mockImplementationOnce(() => {
    throw failure;
  });
  const log = t.mock.method(console, "log", () => {});

  assert.throws(() => require("../scripts/register-local.cjs"), (error) => error === failure);
  assert.equal(log.mock.callCount(), 0);
  require("../scripts/register-local.cjs");

  const encodedRoot = encodeURIComponent(projectRoot).replace(/%20/g, "+");
  const url = `raycast://cli/${name}/build-success?cwd=${encodedRoot}&info=`;
  const args = ["/usr/bin/open", ["-g", "-b", "com.raycast.macos", url]];
  assert.deepEqual(open.mock.calls.map((call) => call.arguments), [args, args]);
  assert.deepEqual(log.mock.calls[0].arguments, ["Raycast registration requested"]);
});
