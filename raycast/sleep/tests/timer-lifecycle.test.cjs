const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');

const sleepDir = path.resolve(__dirname, '..');
const mocks = String.raw`
mock_nohup() {
  printf '%s\n' "$*" > "$MOCK_ROOT/$MOCK_INVOCATION.launch"
  printf 'START %s\n' "$*" >> "$MOCK_ROOT/events"
  return "$MOCK_START_EXIT"
}
mock_ps() {
  local pid
  for pid in "$@"; do :; done
  if [[ -n "$new_pid" && "$pid" == "$new_pid" && ! -f "$MOCK_ROOT/jobs/$pid" ]]; then
    if [[ "$MOCK_START_EXIT" != 0 ]]; then return 1; fi
    if [[ ! -f "$MOCK_ROOT/$MOCK_INVOCATION.launch" ]]; then return 1; fi
    /bin/cp "$MOCK_ROOT/$MOCK_INVOCATION.launch" "$MOCK_ROOT/jobs/$pid"
  fi
  if [[ ! -f "$MOCK_ROOT/jobs/$pid" ]]; then return 1; fi
  /bin/cat "$MOCK_ROOT/jobs/$pid"
}
kill() {
  if [[ "$1" == -0 ]]; then [[ -f "$MOCK_ROOT/jobs/$2" ]]; return; fi
  printf 'STOP %s\n' "$1" >> "$MOCK_ROOT/events"
  /bin/rm -f "$MOCK_ROOT/jobs/$1"
}
mock_pmset() {
  if [[ "$1" == -g ]]; then
    printf 'SleepDisabled %s\n' "$(/bin/cat "$MOCK_ROOT/setting")"
  elif [[ "$1" == displaysleepnow ]]; then
    printf 'DISPLAY\n' >> "$MOCK_ROOT/events"
    [[ "$MOCK_DISPLAY_FAIL" != 1 ]]
  else
    return 99
  fi
}
mock_set() {
  printf 'POLICY %s\n' "$1" >> "$MOCK_ROOT/events"
  if [[ "$1" == "$MOCK_FAIL_TARGET" ]]; then
    if [[ "$MOCK_MUTATE_FAILURE" == 1 ]]; then printf '%s\n' "$1" > "$MOCK_ROOT/setting"; fi
    return 1
  fi
  printf '%s\n' "$1" > "$MOCK_ROOT/setting"
}
mock_sudo() {
  local argument
  for argument in "$@"; do
    if [[ "$argument" == -l ]]; then [[ "$MOCK_PERMISSION_FAIL" != 1 ]]; return; fi
  done
  mock_set "$argument"
}
mock_osascript() {
  if [[ "$*" == '-l JavaScript' ]]; then
    local script
    script=$(/bin/cat)
    [[ "$script" == *'MRMediaRemoteSendCommand(1, $())'* ]] || return 99
    printf 'PAUSE\n' >> "$MOCK_ROOT/events"
    [[ "$MOCK_PAUSE_FAIL" != 1 ]]
    return
  fi
  case "$*" in
    *'disablesleep 0'*) mock_set 0 ;;
    *'disablesleep 1'*) mock_set 1 ;;
    *) return 99 ;;
  esac
}
mock_ioreg() {
  printf '  "AppleClamshellState" = %s\n' "$(/bin/cat "$MOCK_ROOT/lid")"
}
mock_launchctl() {
  printf 'WATCHER\n' >> "$MOCK_ROOT/events"
  [[ "$MOCK_WATCHER_FAIL" != 1 ]]
}
mock_mv() {
  local target
  for target in "$@"; do :; done
  if [[ "$MOCK_PUBLISH_FAIL" == 1 && "$target" == "$pid_file" ]]; then return 1; fi
  /bin/mv "$@"
}
mock_sleep() {
  /bin/sleep "$1"
}
`;

function fixture(testContext) {
  const root = fs.mkdtempSync(path.join(process.env.LIFECYCLE_TEST_TMPDIR || os.tmpdir(), 'timer-lifecycle-'));
  testContext.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const state = path.join(root, 'Library/Application Support/Raycast Lid Sleep');
  const scripts = path.join(root, 'scripts');
  fs.mkdirSync(state, { recursive: true });
  fs.mkdirSync(path.join(root, 'jobs'));
  fs.mkdirSync(path.join(scripts, 'sleep'), { recursive: true });
  fs.mkdirSync(path.join(scripts, 'caffinate'));
  fs.writeFileSync(path.join(root, 'setting'), '0\n');
  fs.writeFileSync(path.join(root, 'events'), '');
  fs.writeFileSync(path.join(root, 'lid'), 'No\n');
  fs.writeFileSync(path.join(state, 'lid-watcher'), '#!/bin/bash\nprintf "%s\\n" "$((2000000000 + $2))"\n', { mode: 0o700 });
  let source = fs.readFileSync(path.join(sleepDir, 'set-lid-sleep.sh'), 'utf8');
  for (const [command, mock] of Object.entries({
    '/usr/bin/nohup': 'mock_nohup',
    '/bin/ps': 'mock_ps',
    '/usr/bin/pmset': 'mock_pmset',
    '/usr/sbin/ioreg': 'mock_ioreg',
    '/usr/bin/sudo': 'mock_sudo',
    '/usr/bin/osascript': 'mock_osascript',
    '/bin/launchctl': 'mock_launchctl',
    '/bin/mv': 'mock_mv',
    '/bin/sleep': 'mock_sleep',
  })) source = source.replaceAll(command, mock);
  fs.writeFileSync(path.join(scripts, 'sleep/set-lid-sleep.sh'), mocks + source);
  for (const file of ['sleep-display-keep-awake.sh', 'caffinate-plus.sh', 'decaffinate-plus.sh']) {
    fs.copyFileSync(path.join(sleepDir, '../caffinate', file), path.join(scripts, 'caffinate', file));
  }
  let invocation = 0;
  function options(extra = {}) {
    return { env: { ...process.env, HOME: root, TMPDIR: root, MOCK_ROOT: root,
      MOCK_START_EXIT: '0', MOCK_DISPLAY_FAIL: '0', MOCK_FAIL_TARGET: 'none', MOCK_MUTATE_FAILURE: '0',
      MOCK_PERMISSION_FAIL: '0', MOCK_WATCHER_FAIL: '0', MOCK_PUBLISH_FAIL: '0', MOCK_PAUSE_FAIL: '0',
      MOCK_INVOCATION: String(++invocation), ...extra }, encoding: 'utf8', timeout: 15000 };
  }
  function command(mode, args = []) {
    const file = mode === 'display' ? 'sleep-display-keep-awake.sh'
      : mode === '1' ? 'caffinate-plus.sh' : 'decaffinate-plus.sh';
    return [path.join(scripts, 'caffinate', file), ...args];
  }
  const fixtureState = {
    root, state,
    run(mode, args = [], extra = {}) {
      const result = spawnSync('/bin/bash', command(mode, args), options(extra));
      assert.ifError(result.error);
      return result;
    },
    async runAsync(mode, args = [], extra = {}) {
      return new Promise((resolve, reject) => {
        const child = spawn('/bin/bash', command(mode, args), options(extra));
        let stdout = '', stderr = '';
        child.stdout.on('data', data => { stdout += data; });
        child.stderr.on('data', data => { stderr += data; });
        child.on('error', reject);
        child.on('close', status => resolve({ status, stdout, stderr }));
      });
    },
    pid() { return fs.readFileSync(path.join(root, 'raycast-coffee-caffeinate.pid'), 'utf8').trim(); },
    deadline() { return fs.existsSync(path.join(state, 'sleep-deadline'))
      ? fs.readFileSync(path.join(state, 'sleep-deadline'), 'utf8') : null; },
    setting() { return fs.readFileSync(path.join(root, 'setting'), 'utf8').trim(); },
    jobs() { return fs.readdirSync(path.join(root, 'jobs')).sort(); },
    events() { return fs.readFileSync(path.join(root, 'events'), 'utf8'); },
    snapshot() { return { pid: fixtureState.pid(), deadline: fixtureState.deadline(), setting: fixtureState.setting(), jobs: fixtureState.jobs() }; },
    ok(result) { assert.equal(result.status, 0, result.stdout + result.stderr); },
  };
  return fixtureState;
}

test('Feign -> Allow cancels its owned timer without requiring a watcher', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['1', '0'], { MOCK_WATCHER_FAIL: '1' }));
  const old = fixtureState.pid();
  assert.deepEqual(fixtureState.jobs(), [old]);
  assert.doesNotMatch(fixtureState.events(), /WATCHER/);
  fixtureState.ok(fixtureState.run('0'));
  assert.deepEqual(fixtureState.jobs(), []);
  assert.equal(fs.existsSync(path.join(fixtureState.root, 'raycast-coffee-caffeinate.pid')), false);
  assert.match(fixtureState.events(), new RegExp(`STOP ${old}\\n`));
});

test('Feign -> shorter Feign replaces the old timer only after display success', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['1', '0']));
  const old = fixtureState.pid();
  fixtureState.ok(fixtureState.run('display', ['0', '1']));
  assert.notEqual(fixtureState.pid(), old);
  assert.deepEqual(fixtureState.jobs(), [fixtureState.pid()]);
  assert.equal(fs.readFileSync(path.join(fixtureState.root, 'jobs', fixtureState.pid()), 'utf8'), '/usr/bin/caffeinate -i -t 60\n');
  assert.ok(fixtureState.events().lastIndexOf('DISPLAY') < fixtureState.events().indexOf(`STOP ${old}\n`));
});

test('Prevent -> Feign replaces system assertion and releases global override and deadline', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1', ['1', '0']));
  const old = fixtureState.pid();
  assert.equal(fixtureState.setting(), '1');
  assert.notEqual(fixtureState.deadline(), null);
  fixtureState.ok(fixtureState.run('display', ['0', '1']));
  assert.equal(fixtureState.setting(), '0');
  assert.equal(fixtureState.deadline(), null);
  assert.deepEqual(fixtureState.jobs(), [fixtureState.pid()]);
  assert.match(fixtureState.events(), new RegExp(`STOP ${old}\\n`));
});

test('Feign -> timed Prevent -> Allow retains the watcher and policy semantics', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['0', '2']));
  fixtureState.ok(fixtureState.run('1', ['0', '1']));
  assert.equal(fixtureState.setting(), '1');
  assert.equal(fixtureState.deadline(), '2000000060\n');
  assert.deepEqual(fixtureState.jobs(), [fixtureState.pid()]);
  assert.equal(fs.readFileSync(path.join(fixtureState.root, 'jobs', fixtureState.pid()), 'utf8'), '/usr/bin/caffeinate -ims -t 60\n');
  assert.match(fixtureState.events(), /WATCHER/);
  fixtureState.ok(fixtureState.run('0'));
  assert.equal(fixtureState.setting(), '0');
  assert.equal(fixtureState.deadline(), null);
  assert.deepEqual(fixtureState.jobs(), []);
});

test('blank Prevent remains indefinite and clears an older deadline', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1', ['0', '1']));
  fixtureState.ok(fixtureState.run('1'));
  assert.equal(fixtureState.setting(), '1');
  assert.equal(fixtureState.deadline(), null);
  assert.deepEqual(fixtureState.jobs(), [fixtureState.pid()]);
  assert.equal(fs.readFileSync(path.join(fixtureState.root, 'jobs', fixtureState.pid()), 'utf8'), '/usr/bin/caffeinate -ims\n');
});

for (const args of [[], ['0', '0'], ['bad', '1'], ['-1', '0'], ['999999999', '0'], ['1000000000', '0']]) {
  test(`invalid display input ${JSON.stringify(args)} preserves prior session`, testContext => {
    const fixtureState = fixture(testContext);
    fixtureState.ok(fixtureState.run('1', ['1', '0']));
    const before = fixtureState.snapshot();
    const events = fixtureState.events();
    assert.notEqual(fixtureState.run('display', args).status, 0);
    assert.deepEqual(fixtureState.snapshot(), before);
    assert.equal(fixtureState.events(), events);
  });
}

for (const mode of ['display', '1']) {
  for (const exit of ['127', '1']) {
    test(`${mode}: missing/failing startup exit ${exit} preserves prior session`, testContext => {
      const fixtureState = fixture(testContext);
      fixtureState.ok(fixtureState.run('1', ['1', '0']));
      const before = fixtureState.snapshot();
      const events = fixtureState.events();
      const result = fixtureState.run(mode, ['0', '1'], { MOCK_START_EXIT: exit });
      assert.notEqual(result.status, 0);
      assert.match(result.stdout, /Could not start the keep-awake timer \(nohup\/caffeinate\)/);
      assert.doesNotMatch(result.stdout, /Keeping Mac awake|Sleep prevented for/);
      assert.deepEqual(fixtureState.snapshot(), before);
      assert.doesNotMatch(fixtureState.events().slice(events.length), /POLICY|DISPLAY|STOP/);
    });
  }
}

test('Prevent still requires its installed watcher', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['0', '2']));
  const before = fixtureState.snapshot();
  const result = fixtureState.run('1', ['0', '1'], { MOCK_WATCHER_FAIL: '1' });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /brightness watcher is unavailable/);
  assert.deepEqual(fixtureState.snapshot(), before);
});

test('missing timed Prevent permission preserves the prior session', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['0', '2']));
  const before = fixtureState.snapshot();
  const result = fixtureState.run('1', ['0', '1'], { MOCK_PERMISSION_FAIL: '1' });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /passwordless permission to allow sleep/);
  assert.deepEqual(fixtureState.snapshot(), before);
});

for (const mode of ['display', '0']) {
  test(`${mode}: failed policy change restores old policy and retains session`, testContext => {
    const fixtureState = fixture(testContext);
    fixtureState.ok(fixtureState.run('1', ['1', '0']));
    const before = fixtureState.snapshot();
    const result = fixtureState.run(mode, ['0', '1'], { MOCK_FAIL_TARGET: '0', MOCK_MUTATE_FAILURE: '1' });
    assert.notEqual(result.status, 0);
    assert.match(result.stdout, /Could not change the macOS sleep setting/);
    assert.deepEqual(fixtureState.snapshot(), before);
  });
}

test('failed timed Prevent policy change restores old setting and deadline', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['0', '2']));
  const before = fixtureState.snapshot();
  const result = fixtureState.run('1', ['0', '1'], { MOCK_FAIL_TARGET: '1', MOCK_MUTATE_FAILURE: '1' });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /passwordless permission to prevent sleep/);
  assert.deepEqual(fixtureState.snapshot(), before);
});

test('display failure restores old policy and retains PID, deadline and assertion', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1', ['1', '0']));
  const before = fixtureState.snapshot();
  const result = fixtureState.run('display', ['0', '1'], { MOCK_DISPLAY_FAIL: '1' });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /macOS could not put the display to sleep/);
  assert.deepEqual(fixtureState.snapshot(), before);
});

for (const mode of ['display', '1']) {
  test(`${mode}: failed PID publication restores old policy, PID and deadline`, testContext => {
    const fixtureState = fixture(testContext);
    fixtureState.ok(fixtureState.run('1', ['1', '0']));
    const before = fixtureState.snapshot();
    const result = fixtureState.run(mode, ['0', '1'], { MOCK_PUBLISH_FAIL: '1' });
    assert.notEqual(result.status, 0);
    assert.deepEqual(fixtureState.snapshot(), before);
  });
}

test('rollback failure is explicit while the old timer and metadata remain', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1', ['1', '0']));
  const before = fixtureState.snapshot();
  const result = fixtureState.run('display', ['0', '1'], { MOCK_DISPLAY_FAIL: '1', MOCK_FAIL_TARGET: '1' });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Could not restore the previous macOS sleep setting/);
  assert.equal(fixtureState.pid(), before.pid);
  assert.equal(fixtureState.deadline(), before.deadline);
  assert.deepEqual(fixtureState.jobs(), before.jobs);
  assert.equal(fixtureState.setting(), '0');
});

test('Allow does not terminate a PID belonging to a different command', testContext => {
  const fixtureState = fixture(testContext);
  fs.writeFileSync(path.join(fixtureState.root, 'raycast-coffee-caffeinate.pid'), '12345\n');
  fs.writeFileSync(path.join(fixtureState.root, 'jobs/12345'), '/usr/bin/caffeinate -i -t 60 unrelated\n');
  fixtureState.ok(fixtureState.run('0'));
  assert.deepEqual(fixtureState.jobs(), ['12345']);
  assert.doesNotMatch(fixtureState.events(), /STOP/);
});

for (const legacyFlags of ['-dims', '-dims -t 60']) {
  test(`Allow cancels a legacy ${legacyFlags} timer`, testContext => {
    const fixtureState = fixture(testContext);
    fs.writeFileSync(path.join(fixtureState.root, 'raycast-coffee-caffeinate.pid'), '12345\n');
    fs.writeFileSync(path.join(fixtureState.root, 'jobs/12345'), `/usr/bin/caffeinate ${legacyFlags}\n`);
    fixtureState.ok(fixtureState.run('0'));
    assert.deepEqual(fixtureState.jobs(), []);
    assert.match(fixtureState.events(), /STOP 12345\n/);
  });
}

test('Allow rejects unknown assertion flags', testContext => {
  const fixtureState = fixture(testContext);
  fs.writeFileSync(path.join(fixtureState.root, 'raycast-coffee-caffeinate.pid'), '12345\n');
  fs.writeFileSync(path.join(fixtureState.root, 'jobs/12345'), '/usr/bin/caffeinate -imsx -t 60\n');
  fixtureState.ok(fixtureState.run('0'));
  assert.deepEqual(fixtureState.jobs(), ['12345']);
  assert.doesNotMatch(fixtureState.events(), /STOP/);
});

test('competing replacements and cancellation leave only the committed owned timer', async testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1', ['1', '0']));
  const results = await Promise.all([
    fixtureState.runAsync('display', ['0', '1']),
    fixtureState.runAsync('display', ['0', '2']),
    fixtureState.runAsync('0'),
  ]);
  results.forEach(fixtureState.ok);
  const pidPath = path.join(fixtureState.root, 'raycast-coffee-caffeinate.pid');
  assert.deepEqual(fixtureState.jobs(), fs.existsSync(pidPath) ? [fixtureState.pid()] : []);
  assert.equal(fixtureState.setting(), '0');
  assert.equal(fixtureState.deadline(), null);
  fixtureState.ok(fixtureState.run('0'));
  assert.deepEqual(fixtureState.jobs(), []);
});

const settle = () => new Promise(resolve => setTimeout(resolve, 2500));
const pauses = fixtureState => (fixtureState.events().match(/PAUSE/g) || []).length;
const lid = (fixtureState, closed) => fs.writeFileSync(path.join(fixtureState.root, 'lid'), closed ? 'Yes\n' : 'No\n');

for (const args of [[], ['0', '1']]) {
  test(`Prevent ${JSON.stringify(args)} pauses only on each lid close, until Allow`, async testContext => {
    const fixtureState = fixture(testContext);
    fixtureState.ok(fixtureState.run('1', args));
    await settle();
    assert.equal(pauses(fixtureState), 0);
    lid(fixtureState, true);
    await settle();
    assert.equal(pauses(fixtureState), 1);
    lid(fixtureState, false);
    await settle();
    assert.equal(pauses(fixtureState), 1);
    lid(fixtureState, true);
    await settle();
    assert.equal(pauses(fixtureState), 2);
    fixtureState.ok(fixtureState.run('0'));
    lid(fixtureState, false);
    await settle();
    lid(fixtureState, true);
    await settle();
    assert.equal(pauses(fixtureState), 2);
  });
}

test('a lid already closed at start is not a new close', async testContext => {
  const fixtureState = fixture(testContext);
  lid(fixtureState, true);
  fixtureState.ok(fixtureState.run('1'));
  fixtureState.ok(fixtureState.run('1'));
  await settle();
  assert.equal(pauses(fixtureState), 0);
  lid(fixtureState, false);
  await settle();
  lid(fixtureState, true);
  await settle();
  assert.equal(pauses(fixtureState), 1);
});

test('replacing Prevent leaves one lid watcher', async testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('1'));
  fixtureState.ok(fixtureState.run('1'));
  await settle();
  lid(fixtureState, true);
  await settle();
  assert.equal(pauses(fixtureState), 1);
});

test('Feign pauses before the display sleeps and Allow leaves media alone', testContext => {
  const fixtureState = fixture(testContext);
  fixtureState.ok(fixtureState.run('display', ['0', '1']));
  fixtureState.ok(fixtureState.run('0'));
  assert.equal(pauses(fixtureState), 1);
  assert.ok(fixtureState.events().indexOf('PAUSE') < fixtureState.events().indexOf('DISPLAY'));
});

test('a failed pause is reported without cancelling the session', testContext => {
  const fixtureState = fixture(testContext);
  const result = fixtureState.run('display', ['0', '1'], { MOCK_PAUSE_FAIL: '1' });
  fixtureState.ok(result);
  assert.match(result.stdout, /Could not pause media\./);
  assert.match(fixtureState.events(), /DISPLAY/);
  assert.equal(fixtureState.jobs().length, 1);
});

test('a session that fails to start leaves media alone', testContext => {
  const fixtureState = fixture(testContext);
  assert.notEqual(fixtureState.run('display', ['0', '1'], { MOCK_START_EXIT: '1' }).status, 0);
  assert.doesNotMatch(fixtureState.events(), /PAUSE/);
});
