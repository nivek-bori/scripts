const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { test } = require("node:test");
const { runInThisContext } = require("node:vm");
const ts = require("typescript");

function loadSource(file, dependencies = {}) {
  const { outputText } = ts.transpileModule(readFileSync(join(__dirname, "../src", file), "utf8"), {
    compilerOptions: {
      target: ts.ScriptTarget.ES2022,
      module: ts.ModuleKind.CommonJS,
      jsx: ts.JsxEmit.ReactJSX,
    },
  });
  const exports = {};
  const load = runInThisContext(`(function (exports, require) { ${outputText}\n})`);
  load(exports, (module) => dependencies[module] ?? require(module));
  return exports;
}

const children = (element) => [element.props.children].flat(Infinity).filter(Boolean);
const actions = (item) => children(item.props.actions);
const application = { bundleId: "com.blob", name: "Blob", localizedName: "Localized Blob", path: "/Applications/Blob.app" };
const rule = (enabled, minutes) => ({ enabled, minutes });

test("Enter and Cmd+Enter update the pushed rule list and its parent", async (t) => {
  const views = [];
  const toasts = [];
  const initial = { quit: rule(true, 30), minimize: rule(true, 5), open: rule(false, 7.5) };
  let disk = { apps: { [application.bundleId]: initial } };
  let activeView;
  let rejectWrite = false;
  let writes = 0;
  let permissionRequests = 0;

  function hook(initialize) {
    const view = activeView;
    const index = view.index++;
    if (!(index in view.hooks)) view.hooks[index] = initialize(view);
    return view.hooks[index];
  }

  const react = {
    useState: (initialValue) => hook((view) => {
      const state = [typeof initialValue === "function" ? initialValue() : initialValue, (value) => {
        state[0] = value;
        view.dirty = true;
      }];
      return state;
    }),
    useRef: (current) => hook(() => ({ current })),
    useEffect: (effect) => hook((view) => view.effects.push(effect)),
    useSyncExternalStore: (subscribe, getSnapshot) => {
      hook((view) => view.cleanups.push(subscribe(() => { view.dirty = true; })));
      return getSnapshot();
    },
  };

  function render(view) {
    view.index = 0;
    view.dirty = false;
    activeView = view;
    view.tree = view.element.type(view.element.props);
    activeView = undefined;
    for (const effect of view.effects.splice(0)) view.cleanups.push(effect());
  }

  function mount(element) {
    const view = { element, hooks: [], effects: [], cleanups: [] };
    views.push(view);
    render(view);
    return view;
  }

  function pop() {
    for (const cleanup of views.pop().cleanups) cleanup?.();
  }

  function flush() {
    for (const view of views) {
      if (view.dirty) render(view);
    }
  }

  const raycast = {
    Action: Object.assign(function Action() {}, { Push: "action-push" }),
    ActionPanel: "action-panel",
    Detail: "detail",
    List: Object.assign(function List() {}, { Item: "item" }),
    Icon: { Checkmark: "native-checkmark" },
    Color: { Green: "green" },
    Toast: { Style: { Failure: "failure", Success: "success" } },
    getApplications: async () => [application],
    showToast: async (toast) => { toasts.push(toast); },
    useNavigation: () => ({ pop }),
  };
  const command = loadSource("manage-applications.tsx", {
    "@raycast/api": raycast,
    react,
    "./config": {
      ...loadSource("config.ts"),
      readConfig: async () => structuredClone(disk),
      writeConfig: async (next) => {
        if (rejectWrite) throw new Error("Test write failure");
        disk = structuredClone(next);
        writes++;
      },
    },
    "./service": {
      ensureInstalled: async () => {},
      getAccessibilityStatus: async () => true,
      requestAccessibility: async () => { permissionRequests++; return true; },
    },
  }).default;
  const root = mount({ type: command, props: {} });
  t.after(() => { while (views.length) pop(); });
  await new Promise(setImmediate);
  flush();
  assert.equal(writes, 0);

  const rootItem = () => children(root.tree)[0];
  const summary = () => rootItem().props.accessories[0]?.text;
  assert.equal(root.tree.props.searchBarPlaceholder, "Search applications...");
  assert.equal(rootItem().props.id, application.bundleId);
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min  ·  Quit 30 min");
  const openRules = actions(rootItem())[0];
  assert.equal(openRules.type, raycast.Action.Push);
  const ruleView = mount(openRules.props.target);
  const row = (id) => children(ruleView.tree).find((item) => item.props.id === id);
  const accessories = (id) => row(id).props.accessories;
  const shortcut = (id) => {
    const action = actions(row(id))[1];
    assert.equal(action.type, raycast.Action.Push);
    assert.equal(action.props.title, "Change Interval");
    assert.deepEqual(action.props.shortcut, { modifiers: ["cmd"], key: "return" });
    return mount(action.props.target);
  };
  const enter = async (id) => {
    const action = actions(row(id))[0];
    assert.equal(action.type, raycast.Action);
    await action.props.onAction();
    flush();
    assert.equal(views.at(-1), ruleView);
  };

  assert.deepEqual(children(ruleView.tree).map((item) => item.props.title), [
    "Auto Quit", "Auto Minimize", "Auto Open", "Auto Maximize",
  ]);
  assert.deepEqual(accessories("quit"), [{ text: "30 min" }]);
  assert.deepEqual(accessories("minimize"), [{ text: "5 min" }]);
  assert.deepEqual(accessories("open"), []);
  assert.deepEqual(accessories("maximize"), [{ icon: { source: raycast.Icon.Checkmark, tintColor: raycast.Color.Green } }]);
  assert.equal(actions(row("maximize")).length, 1);
  const quitPicker = shortcut("quit");
  assert.equal(quitPicker.tree.props.navigationTitle, "Change Interval: Localized Blob — Auto Quit");
  const choices = children(quitPicker.tree);
  assert.deepEqual(choices.map((item) => item.props.title), [
    "1 minute", ...Array.from({ length: 14 }, (_, index) => `${index + 2} minutes`),
    "30 minutes", "1 hour", "2 hours", "3 hours", "5 hours", "24 hours",
  ]);
  assert.deepEqual(choices[15].props.accessories, [{ text: "Current" }]);
  pop();

  const minimizePicker = shortcut("minimize");
  assert.equal(children(minimizePicker.tree).length, 21);
  assert.deepEqual(children(minimizePicker.tree)[4].props.accessories, [{ text: "Current" }]);
  pop();
  await enter("minimize");
  assert.deepEqual(accessories("minimize"), []);
  assert.equal(permissionRequests, 0);
  await enter("minimize");
  assert.deepEqual(accessories("minimize"), [{ text: "5 min" }]);
  assert.equal(permissionRequests, 1);

  await enter("quit");
  assert.deepEqual(accessories("quit"), []);
  assert.deepEqual(accessories("open"), []);
  assert.equal(actions(row("quit"))[0].props.title, "Enable Auto Quit");
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min");
  await enter("quit");
  assert.deepEqual(accessories("quit"), [{ text: "30 min" }]);
  assert.deepEqual(accessories("open"), []);
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min  ·  Quit 30 min");

  const openPicker = shortcut("open");
  assert.deepEqual(children(openPicker.tree).find((item) => item.props.title === "7.5 minutes").props.accessories, [{ text: "Current" }]);
  const chooseDay = actions(children(openPicker.tree).find((item) => item.props.title === "24 hours"))[0];
  rejectWrite = true;
  await chooseDay.props.onAction();
  flush();
  assert.equal(views.at(-1), openPicker);
  assert.equal(toasts.at(-1).title, "Could Not Update Settings");
  assert.equal(disk.apps[application.bundleId].open.minutes, 7.5);
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min  ·  Quit 30 min");
  rejectWrite = false;
  await chooseDay.props.onAction();
  flush();
  assert.equal(views.at(-1), ruleView);
  assert.deepEqual(accessories("open"), []);
  assert.deepEqual(disk.apps[application.bundleId].open, rule(false, 1440));
  const savedOpenChoices = children(shortcut("open").tree);
  assert.equal(savedOpenChoices.length, 21);
  assert.deepEqual(savedOpenChoices.at(-1).props.accessories, [{ text: "Current" }]);
  assert.equal(savedOpenChoices[15].props.title, "30 minutes");
  await actions(savedOpenChoices[15])[0].props.onAction();
  flush();
  assert.equal(views.at(-1), ruleView);
  assert.deepEqual(disk.apps[application.bundleId].open, rule(false, 30));
  await actions(children(shortcut("open").tree).at(-1))[0].props.onAction();
  flush();
  assert.equal(views.at(-1), ruleView);
  assert.deepEqual(disk.apps[application.bundleId].open, rule(false, 1440));

  await enter("open");
  assert.deepEqual(accessories("open"), [{ text: "24 hr" }]);
  assert.deepEqual(accessories("quit"), []);
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min  ·  Open 24 hr");
  await enter("open");
  assert.deepEqual(accessories("open"), []);
  assert.deepEqual(accessories("quit"), []);
  assert.equal(summary(), "Auto Maximize  ·  Minimize 5 min");
  await enter("maximize");
  assert.deepEqual(accessories("maximize"), []);
  assert.deepEqual(disk.apps[application.bundleId], { ...initial, quit: rule(false, 30), open: rule(false, 1440), maximize: { enabled: false } });
  pop();
  assert.equal(views.at(-1), root);
  assert.equal(rootItem().props.id, application.bundleId);
  assert.equal(summary(), "Auto Minimize 5 min");
  t.diagnostic(`Return to ${rootItem().props.title}: ${summary()}; disabled Open retains 24 hr`);
});
