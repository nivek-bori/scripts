import assert from "node:assert/strict";
import { mkdir, mkdtemp, readdir, readFile, rm, stat, utimes, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join, relative } from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { resolveDirectory } from "../src/finder-directory.ts";
import { touchFile } from "../src/touch-path.ts";

const fixtureRoot = join(homedir(), "tmp/blob/raycast-touch-file/9127332c-cace-47b2-8b08-9cf79eafa501");

async function fixture(t) {
  await mkdir(fixtureRoot, { recursive: true });
  const root = await mkdtemp(join(fixtureRoot, "test-"));
  t.after(() => rm(root, { recursive: true, force: true }));
  const window = join(root, "Front window");
  const selected = join(window, "Quoted ' folder\nname");
  const file = join(window, "existing.txt");
  await mkdir(selected, { recursive: true });
  await writeFile(file, "keep me");
  return { root, window, selected, file };
}

test("explicit directory bypasses Finder, even when the directory is invalid", async () => {
  const directory = "$HOME/no-such-directory";
  const failIfCalled = () => assert.fail("Finder lookup must be skipped");
  assert.deepEqual(await resolveDirectory(directory, failIfCalled), { directory });
});

test("one selected folder wins and file or no selection falls back to the front window", async (t) => {
  const { window, selected, file } = await fixture(t);
  const windowUrl = pathToFileURL(window).href;
  const scenarios = [
    { selectionCount: 1, selectedUrl: pathToFileURL(selected).href, expected: selected },
    { selectionCount: 1, selectedUrl: pathToFileURL(file).href, expected: window },
    { selectionCount: 0, selectedUrl: null, expected: window },
    { selectionCount: 1, selectedUrl: pathToFileURL(selected).href, windowUrl: null, expected: selected },
  ];

  for (const { expected, ...selection } of scenarios) {
    assert.deepEqual(await resolveDirectory(undefined, async () => ({ windowUrl, ...selection })), {
      directory: expected,
    });
  }
});

test("ambiguous, unavailable, inaccessible, and virtual Finder locations require manual entry", async (t) => {
  const { window, file, root } = await fixture(t);
  const readContext = (windowUrl, selectionCount = 0, selectedUrl = null) => async () => ({
    selectionCount,
    selectedUrl,
    windowUrl,
  });
  const scenarios = [
    [readContext(pathToFileURL(window).href, 2), /multiple.*Enter a directory path/],
    [readContext(null), /no current folder.*Enter a directory path/],
    [readContext("search-ms:virtual"), /accessible folder.*Enter a directory path/],
    [readContext(pathToFileURL(join(root, "missing")).href), /accessible folder.*Enter a directory path/],
    [readContext(pathToFileURL(file).href), /no current folder.*Enter a directory path/],
    [readContext(pathToFileURL(window).href, 1, "search-ms:virtual"), /accessible folder.*Enter a directory path/],
    [async () => { throw new Error("Finder access denied"); }, /accessible folder.*Enter a directory path/],
  ];

  for (const [readFinder, message] of scenarios) {
    const result = await resolveDirectory(undefined, readFinder);
    assert.equal(result.directory, "");
    assert.match(result.error, message);
  }
});

test("touch creates a literal filename and leaves other directories alone", async (t) => {
  const { root, window, selected } = await fixture(t);
  const name = "-雪 ' \" ; $(touch stray) *\nname.txt";
  const destination = await touchFile(name, selected);
  assert.equal(destination, join(selected, name));
  assert.equal((await stat(destination)).size, 0);
  assert.deepEqual(await readdir(selected), [name]);
  assert.deepEqual((await readdir(window)).sort(), ["Quoted ' folder\nname", "existing.txt"]);
  assert.deepEqual(await readdir(root), ["Front window"]);
});

test("touch preserves existing contents and refreshes both timestamps", async (t) => {
  const { window, file } = await fixture(t);
  const old = new Date("2000-01-01T00:00:00Z");
  await utimes(file, old, old);
  assert.equal(await touchFile("existing.txt", window), file);
  const info = await stat(file);
  assert.ok(info.atimeMs > old.getTime());
  assert.ok(info.mtimeMs > old.getTime());
  assert.equal(await readFile(file, "utf-8"), "keep me");
});

test("touch expands the tilde, literal HOME and bare home-relative directory forms", async (t) => {
  const { selected } = await fixture(t);
  const relativeDirectory = relative(homedir(), selected);

  for (const [index, directory] of [
    `~/${relativeDirectory}`,
    `$HOME/${relativeDirectory}`,
    relativeDirectory,
  ].entries()) {
    const name = `no-extension-${index}`;
    assert.equal(await touchFile(name, directory), join(selected, name));
  }
});

test("touch rejects invalid filenames and directories before creating anything", async (t) => {
  const { root, window, selected, file } = await fixture(t);

  for (const name of ["", " \t", ".", "..", "some/file", "nul\0file"]) {
    await assert.rejects(touchFile(name, window), /filename/);
  }

  for (const directory of ["", join(root, "missing"), file]) {
    await assert.rejects(touchFile("new.txt", directory), /directory path|existing directory/);
  }

  await assert.rejects(touchFile("Quoted ' folder\nname", window), /directory already exists/);
  assert.deepEqual(await readdir(selected), []);
  assert.deepEqual((await readdir(window)).sort(), ["Quoted ' folder\nname", "existing.txt"]);
  assert.deepEqual(await readdir(root), ["Front window"]);
});
