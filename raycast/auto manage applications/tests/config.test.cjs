const assert = require("node:assert/strict");
const { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { dirname, join } = require("node:path");
const { test } = require("node:test");
const { runInThisContext } = require("node:vm");
const ts = require("typescript");

const { outputText } = ts.transpileModule(readFileSync(join(__dirname, "../src/config.ts"), "utf8"), {
  compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS },
});
const loadConfig = runInThisContext(`(function (exports, require) { ${outputText}\n})`);

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), "auto-manage-config-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const path = join(home, "Library/Application Support/Auto Manage Applications/config.json");
  mkdirSync(dirname(path), { recursive: true });
  const config = {};
  loadConfig(config, (module) => module === "node:os" ? { homedir: () => home } : require(module));
  return { config, path };
}

const rule = (enabled, minutes) => ({ enabled, minutes });
const explicit = { quit: rule(true, 30), minimize: rule(true, 5), open: rule(false, 7.5) };
const blob = { bundleId: "com.blob", name: "Blob", localizedName: "Localized Blob" };

test("legacy modes load without rewriting and edits preserve unlisted entries", async (t) => {
  const { config, path } = fixture(t);
  assert.deepEqual(await config.readConfig(), { apps: {} });
  const original = {
    apps: {
      "com.blob": { mode: "quit", minutes: 30 },
      "com.unlisted": { mode: "minimize", minutes: 2.25 },
      "com.open": { mode: "open", minutes: 4 },
      "com.none": { mode: "none", minutes: 13, maximize: { enabled: false } },
      "com.current": { ...explicit, maximize: { enabled: false } },
    },
  };
  const content = JSON.stringify(original);
  writeFileSync(path, content);
  const loaded = await config.readConfig();
  assert.equal(readFileSync(path, "utf8"), content);
  assert.deepEqual(loaded.apps, {
    "com.blob": { quit: rule(true, 30), minimize: rule(false, 30), open: rule(false, 30) },
    "com.unlisted": { quit: rule(false, 2.25), minimize: rule(true, 2.25), open: rule(false, 2.25) },
    "com.open": { quit: rule(false, 4), minimize: rule(false, 4), open: rule(true, 4) },
    "com.none": { quit: rule(false, 13), minimize: rule(false, 13), open: rule(false, 13), maximize: { enabled: false } },
    "com.current": original.apps["com.current"],
  });

  const edited = config.setRuleInterval(config.resolveAppSettings(loaded, blob), "minimize", 5);
  assert.deepEqual(edited, {
    quit: rule(true, 30), minimize: rule(false, 5), open: rule(false, 30), maximize: { enabled: true },
  });
  const saved = { apps: { ...loaded.apps, [blob.bundleId]: edited } };
  await config.writeConfig(saved);
  assert.deepEqual(JSON.parse(readFileSync(path, "utf8")), saved);
  assert.deepEqual(await config.readConfig(), saved);
  assert.equal(Object.hasOwn(saved.apps["com.unlisted"], "maximize"), false);
});

test("fallback only applies without an explicit Maximize flag", (t) => {
  const { config } = fixture(t);
  for (const name of ["Blob", "Notion", "Dia", "Whiteboard", "Grok Build"]) {
    assert.equal(config.resolveAppSettings({ apps: {} }, { ...blob, name }).maximize.enabled, true);
  }
  assert.equal(config.resolveAppSettings({ apps: {} }, { ...blob, name: "", localizedName: "Blob" }).maximize.enabled, true);
  const plain = config.resolveAppSettings({ apps: {} }, { ...blob, name: "Example", localizedName: "Blob" });
  assert.deepEqual(plain, {
    quit: rule(false, 15), minimize: rule(false, 15), open: rule(false, 15), maximize: { enabled: false },
  });
  assert.equal(config.formatSummary(plain), "");
  const apps = { [blob.bundleId]: { ...explicit, maximize: { enabled: false } } };
  assert.equal(config.formatSummary(config.resolveAppSettings({ apps }, blob)), "Auto Minimize 5 min · Auto Quit 30 min");
  assert.equal(config.sameAppSettings(explicit, apps[blob.bundleId]), false);
});

test("Quit and Open turn each other off when turned on and keep each other when turned off", (t) => {
  const { config } = fixture(t);
  const initial = { ...explicit, maximize: { enabled: true } };
  let settings = config.toggleRule(initial, "open");
  assert.deepEqual(settings, { quit: rule(false, 30), minimize: rule(true, 5), open: rule(true, 7.5), maximize: { enabled: true } });
  assert.equal(config.formatSummary(settings), "Auto Maximize · Auto Minimize 5 min · Auto Open 7.5 min");
  settings = config.toggleRule(settings, "quit");
  assert.deepEqual(settings, { quit: rule(true, 30), minimize: rule(true, 5), open: rule(false, 7.5), maximize: { enabled: true } });
  assert.equal(config.formatSummary(settings), "Auto Maximize · Auto Minimize 5 min · Auto Quit 30 min");
  settings = config.toggleRule(settings, "quit");
  assert.deepEqual(settings, { quit: rule(false, 30), minimize: rule(true, 5), open: rule(false, 7.5), maximize: { enabled: true } });
  assert.equal(config.formatSummary(settings), "Auto Maximize · Auto Minimize 5 min");
  settings = config.toggleRule(settings, "open");
  assert.deepEqual(settings, { quit: rule(false, 30), minimize: rule(true, 5), open: rule(true, 7.5), maximize: { enabled: true } });
  settings = config.toggleRule(settings, "open");
  assert.deepEqual(settings, { quit: rule(false, 30), minimize: rule(true, 5), open: rule(false, 7.5), maximize: { enabled: true } });
  const defaults = config.resolveAppSettings({ apps: {} }, blob);
  assert.equal(config.toggleRule(defaults, "quit").open.enabled, false);
  assert.equal(config.toggleRule(defaults, "open").quit.enabled, false);
  assert.equal(config.toggleRule(defaults, "minimize").open.enabled, false);
  assert.deepEqual(config.toggleRule(settings, "maximize").maximize, { enabled: false });
});

test("invalid config surfaces an error and remains untouched", async (t) => {
  const { config, path } = fixture(t);
  for (const apps of [
    [],
    { "": explicit },
    { app: null },
    { app: { mode: "maximize", minutes: 8 } },
    { app: { mode: "quit", minutes: "8" } },
    { app: { mode: "quit", minutes: 8, quit: null } },
    { app: { ...explicit, mode: "quit" } },
    { app: { ...explicit, minutes: 15 } },
    { app: { ...explicit, minimize: undefined } },
    { app: { ...explicit, open: rule(true, 7.5) } },
    { app: { ...explicit, open: rule(0, 7.5) } },
    { app: { ...explicit, open: rule(false, 0) } },
    { app: { ...explicit, open: rule(false, -1) } },
    { app: { ...explicit, open: rule(false, Infinity) } },
    { app: { ...explicit, open: rule(false, 1e308) } },
    { app: { ...explicit, maximize: null } },
    { app: { ...explicit, maximize: { enabled: "yes" } } },
  ]) {
    const content = JSON.stringify({ apps });
    writeFileSync(path, content);
    await assert.rejects(config.readConfig(), /Could not read .*config\.json: (Invalid settings|The configuration must contain)/);
    assert.equal(readFileSync(path, "utf8"), content);
  }
  const limit = Number.MAX_VALUE / 60;
  writeFileSync(path, JSON.stringify({ apps: { app: { mode: "none", minutes: limit } } }));
  const { apps } = await config.readConfig();
  assert.equal(apps.app.open.minutes, limit);
  writeFileSync(path, "{");
  await assert.rejects(config.readConfig(), /Could not read .*config\.json/);
  assert.equal(readFileSync(path, "utf8"), "{");
});
