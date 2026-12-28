import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

func identity(_ pid: Int32, _ launchedAt: TimeInterval = 1) -> ProcessIdentity {
    ProcessIdentity(pid: pid, launchedAt: launchedAt)
}

let first = ManagedProcess(identity: identity(10), bundleID: "example.app")
let second = ManagedProcess(identity: identity(11), bundleID: "example.app")
let other = ManagedProcess(identity: identity(12), bundleID: "example.other")
let firstQuit = ProcessRuleKey(identity: first.identity, mode: .quit)
let secondQuit = ProcessRuleKey(identity: second.identity, mode: .quit)
let otherQuit = ProcessRuleKey(identity: other.identity, mode: .quit)
let firstMinimize = ProcessRuleKey(identity: first.identity, mode: .minimize)

func app(quit: Double? = nil, minimize: Double? = nil, open: Double? = nil, maximize: Bool? = nil) -> AppSettings {
    AppSettings(quit: TimedRule(enabled: quit != nil, minutes: quit ?? 1),
                minimize: TimedRule(enabled: minimize != nil, minutes: minimize ?? 1),
                open: TimedRule(enabled: open != nil, minutes: open ?? 1),
                maximize: maximize.map { AppSettings.MaximizeRule(enabled: $0) })
}

let quit = app(quit: 1)
let minimize = app(minimize: 3)
let none = app()
let configured = ["example.app": quit]

func update(_ engine: inout TimingEngine, _ processes: [ManagedProcess] = [first],
            _ settings: [String: AppSettings]? = configured, _ frontmost: Int32? = 99, _ now: TimeInterval) {
    engine.synchronize(processes: processes, settings: settings, frontmostPID: frontmost, now: now)
}

func due(_ engine: TimingEngine, _ now: TimeInterval) -> Set<ProcessRuleKey> {
    Set(engine.dueActions(now: now).map(\.key))
}

do {
    var engine = TimingEngine()
    update(&engine, [first, second, other], configured, 10, 0)
    expect(due(engine, 59).isEmpty, "no action before timeout")
    expect(due(engine, 60) == [secondQuit], "only configured background process is due")
    update(&engine, [first, second, other], configured, 99, 61)
    expect(due(engine, 120) == [secondQuit], "foreground time must not count")
    expect(due(engine, 121) == [firstQuit, secondQuit], "each process has an independent interval")
    let action = engine.dueActions(now: 121).first { $0.identity == first.identity }!
    engine.record(action, succeeded: true, now: 121)
    expect(due(engine, 200) == [secondQuit], "successful action triggers once")
    engine.activated(first.identity)
    update(&engine, [first, second], configured, 99, 201)
    expect(due(engine, 260) == [secondQuit], "activation resets even between samples")
    expect(due(engine, 261) == [firstQuit, secondQuit], "activation permits a fresh timeout")
}

do {
    var engine = TimingEngine()
    let settings = ["example.app": app(minimize: 1)]
    update(&engine, [first], settings, 99, 0)
    let action = engine.dueActions(now: 60)[0]
    engine.record(action, succeeded: false, now: 60)
    expect(due(engine, 119).isEmpty, "failure must not retry in a tight loop")
    expect(due(engine, 120) == [firstMinimize], "failure retries after one minute")
    update(&engine, [first], settings, 10, 121)
    update(&engine, [first], settings, 99, 122)
    expect(due(engine, 181).isEmpty, "foreground resets the retry and interval")
    expect(due(engine, 182) == [firstMinimize], "new inactive interval becomes due")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], configured, 99, 0)
    update(&engine, [first], ["example.app": minimize], 99, 59)
    expect(due(engine, 238).isEmpty, "mode and duration edits restart the timer")
    expect(due(engine, 239) == [firstMinimize], "new duration is measured from edit")
    update(&engine, [first], ["example.app": app(minimize: 1)], 99, 240)
    expect(due(engine, 299).isEmpty, "duration-only edits restart the timer")
    update(&engine, [first], ["example.app": none], 99, 300)
    expect(due(engine, 500).isEmpty, "none is never eligible")
    update(&engine, [first], configured, 99, 501)
    update(&engine, [first], nil, 99, 560)
    update(&engine, [first], configured, 99, 561)
    expect(due(engine, 620).isEmpty, "invalid or absent configuration clears old intervals")
    expect(due(engine, 621) == [firstQuit], "restored configuration starts a new interval")
    update(&engine, [first], configured, nil, 622)
    update(&engine, [first], configured, 99, 623)
    expect(due(engine, 682).isEmpty, "unknown frontmost app clears old intervals")
}

do {
    var engine = TimingEngine()
    let initial = ["example.app": quit, "example.other": quit]
    let edited = ["example.app": minimize, "example.other": quit]
    update(&engine, [first, other], initial, 99, 0)
    update(&engine, [first, other], edited, 99, 59)
    expect(due(engine, 60) == [otherQuit], "valid edits preserve unaffected process timers")
    expect(due(engine, 238) == [otherQuit], "changed process gets a full new interval")
    expect(due(engine, 239) == [firstMinimize, otherQuit], "changed process uses its new duration")
}

do {
    var engine = TimingEngine()
    let fractional = app(quit: 0.5)
    let arbitrary = app(quit: 2.75)
    update(&engine, [first, other], ["example.app": fractional, "example.other": quit], 99, 0)
    expect(due(engine, 29.999).isEmpty, "fractional interval must not fire early")
    expect(due(engine, 30) == [firstQuit], "fractional interval fires at its exact duration")
    update(&engine, [first, other], ["example.app": arbitrary, "example.other": quit], 99, 40)
    expect(due(engine, 60) == [otherQuit], "duration edit preserves other application timers")
    expect(due(engine, 204.999) == [otherQuit], "arbitrary interval restarts on duration edit")
    expect(due(engine, 205) == [firstQuit, otherQuit], "arbitrary interval fires at its new duration")
}

do {
    var engine = TimingEngine()
    let maxMinutes = Double.greatestFiniteMagnitude / 60
    let maxSeconds = maxMinutes * 60
    update(&engine, [first], ["example.app": app(quit: maxMinutes)], 99, 0)
    expect(due(engine, maxSeconds.nextDown).isEmpty, "maximum interval must not fire early")
    expect(due(engine, maxSeconds) == [firstQuit], "maximum interval converts to finite seconds")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], configured, 99, 0)
    engine.reset()
    update(&engine, [first], configured, 99, 59)
    expect(due(engine, 118).isEmpty, "wake resets the interval")
    expect(due(engine, 119) == [firstQuit], "fresh interval after wake")
    var restarted = TimingEngine()
    update(&restarted, [first], configured, 99, 120)
    expect(due(restarted, 179).isEmpty, "restart does not retain previous state")
    update(&restarted, [], configured, 99, 180)
    update(&restarted, [first], configured, 99, 181)
    expect(due(restarted, 240).isEmpty, "exited process is not retained")
    let reused = ManagedProcess(identity: identity(10, 2), bundleID: "example.app")
    update(&restarted, [reused], configured, 99, 241)
    expect(due(restarted, 300).isEmpty, "reused PID is a different process")
    expect(due(restarted, 301) == [ProcessRuleKey(identity: reused.identity, mode: .quit)], "reused PID gets a full interval")
    update(&restarted, [reused], configured, 99, 10)
    expect(due(restarted, 69).isEmpty, "backward clock movement resets the interval")
}

do {
    var engine = TimingEngine()
    let settings = ["example.app": app(quit: 30, minimize: 5)]
    update(&engine, [first], settings, 99, 0)
    expect(due(engine, 299).isEmpty, "neither rule is due before five minutes")
    let minimizeActions = engine.dueActions(now: 300)
    expect(minimizeActions.map(\.key) == [firstMinimize], "only minimize is due at five minutes")
    engine.record(minimizeActions[0], succeeded: true, now: 300)
    expect(due(engine, 1799).isEmpty, "completed minimize stays completed and quit still waits")
    let quitActions = engine.dueActions(now: 1800)
    expect(quitActions.map(\.key) == [firstQuit], "quit is due at thirty minutes from the same start")
    engine.record(quitActions[0], succeeded: true, now: 1800)
    expect(due(engine, 3600).isEmpty, "both rules complete independently")
    print("Simulation for example.app: 5 min -> Auto Minimize, 30 min -> Auto Quit.")
}

do {
    var engine = TimingEngine()
    let settings = ["example.app": app(quit: 5, minimize: 5)]
    update(&engine, [first], settings, 99, 0)
    let actions = engine.dueActions(now: 300)
    expect(actions.map(\.key) == [firstMinimize, firstQuit], "minimize precedes quit when both become due")
    engine.record(actions[0], succeeded: false, now: 300)
    expect(!engine.isDue(actions[0], now: 300), "failed minimize enters its retry delay")
    expect(engine.isDue(actions[1], now: 300), "failed minimize does not affect quit eligibility")
    engine.record(actions[1], succeeded: true, now: 300)
    expect(due(engine, 359).isEmpty, "quit completion leaves minimize's retry delay intact")
    expect(due(engine, 360) == [firstMinimize], "minimize can retry after quit completed")
    engine.activated(first.identity)
    expect(due(engine, 360).isEmpty, "activation clears both actions immediately")
    update(&engine, [first], settings, 99, 361)
    expect(due(engine, 660).isEmpty, "activation starts fresh timers for both rules")
    expect(due(engine, 661) == [firstMinimize, firstQuit], "both rules become eligible after activation")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], ["example.app": app(quit: 30, minimize: 5)], 99, 0)
    let initial = engine.dueActions(now: 300)[0]
    engine.record(initial, succeeded: false, now: 300)
    let shortenedQuit = app(quit: 20, minimize: 5)
    update(&engine, [first], ["example.app": shortenedQuit], 99, 330)
    expect(!engine.isDue(initial, now: 359), "editing quit preserves minimize's retry delay")
    expect(engine.isDue(initial, now: 360), "editing quit preserves minimize's eligibility")
    engine.record(initial, succeeded: true, now: 360)
    let unrelatedEdits = AppSettings(quit: shortenedQuit.quit, minimize: shortenedQuit.minimize,
                                    open: TimedRule(enabled: false, minutes: 42), maximize: .init(enabled: true))
    update(&engine, [first], ["example.app": unrelatedEdits], 99, 400)
    expect(due(engine, 1529).isEmpty, "disabled open and maximize edits preserve both timers and completion")
    expect(due(engine, 1530) == [firstQuit], "edited quit is due from its own edit time")
    let dueQuit = engine.dueActions(now: 1530)[0]
    update(&engine, [first], ["example.app": app(quit: 20)], 99, 1530)
    expect(engine.isDue(dueQuit, now: 1530), "disabling minimize leaves a due quit eligible")
    update(&engine, [first], ["example.app": app(quit: 20, minimize: 2)], 99, 1531)
    expect(!engine.isDue(initial, now: 1651), "the old minimize action is stale after the interval changes")
    expect(engine.isDue(dueQuit, now: 1531), "re-enabling minimize preserves the existing quit timer")
    engine.record(dueQuit, succeeded: true, now: 1531)
    expect(due(engine, 1650).isEmpty, "re-enabled minimize waits for its new timeout")
    expect(due(engine, 1651) == [firstMinimize], "re-enabled minimize completes independently of quit")
}

func appJSON(quit: String = #"{"enabled":true,"minutes":30}"#,
             minimize: String = #"{"enabled":true,"minutes":5}"#,
             open: String = #"{"enabled":false,"minutes":15}"#,
             maximize: String? = nil) -> String {
    let optionalMaximize = maximize.map { ",\"maximize\":\($0)" } ?? ""
    return "{\"quit\":\(quit),\"minimize\":\(minimize),\"open\":\(open)\(optionalMaximize)}"
}

do {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("auto-manage-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("config.json")
    if case .unavailable = readConfiguration(at: path.path) {} else { fatalError("missing file must be unavailable") }
    try Data("{\"apps\":{\"example.app\":{\"mode\":\"quit\",\"minutes\":1}}}".utf8).write(to: path, options: .atomic)
    let originalStamp: FileStamp
    if case let .valid(configuration, stamp) = readConfiguration(at: path.path) {
        expect(configuration.apps["example.app"] == quit, "valid configuration decoded")
        originalStamp = stamp
    } else { fatalError("valid file must load") }
    try Data("{\"apps\":{\"example.app\":{\"mode\":\"quit\",\"minutes\":1}}}".utf8).write(to: path, options: .atomic)
    if case let .valid(_, replacementStamp) = readConfiguration(at: path.path) {
        expect(replacementStamp != originalStamp, "atomic replacement is detected even when content is unchanged")
    } else { fatalError("replacement file must load") }
    let mixed = """
    {"apps":{"modern":\(appJSON(maximize: #"{"enabled":false}"#)),
             "none":{"mode":"none","minutes":2.75},
             "quit":{"mode":"quit","minutes":2.75},
             "minimize":{"mode":"minimize","minutes":2.75},
             "open":{"mode":"open","minutes":2.75,"maximize":{"enabled":true}}}}
    """
    try Data(mixed.utf8).write(to: path, options: .atomic)
    if case let .valid(configuration, _) = readConfiguration(at: path.path) {
        let modern = configuration.apps["modern"]!
        expect(modern.quit == TimedRule(enabled: true, minutes: 30), "modern quit decodes")
        expect(modern.minimize == TimedRule(enabled: true, minutes: 5), "modern minimize decodes independently")
        expect(modern.open == TimedRule(enabled: false, minutes: 15), "modern disabled open keeps its interval")
        expect(modern.maximize?.enabled == false, "explicit false maximize is preserved")
        for mode in ["none", "quit", "minimize", "open"] {
            let migrated = configuration.apps[mode]!
            expect(migrated.quit == TimedRule(enabled: mode == "quit", minutes: 2.75), "legacy quit migrates for \(mode)")
            expect(migrated.minimize == TimedRule(enabled: mode == "minimize", minutes: 2.75), "legacy minimize migrates for \(mode)")
            expect(migrated.open == TimedRule(enabled: mode == "open", minutes: 2.75), "legacy open migrates for \(mode)")
            expect(migrated.maximize?.enabled == (mode == "open" ? true : nil), "legacy maximize remains optional")
        }
    } else { fatalError("mixed legacy and modern apps must load") }
    let allDisabled = appJSON(quit: #"{"enabled":false,"minutes":30}"#,
                              minimize: #"{"enabled":false,"minutes":5}"#)
    try Data("{\"apps\":{\"a\":\(allDisabled)}}".utf8).write(to: path, options: .atomic)
    if case let .valid(configuration, _) = readConfiguration(at: path.path) {
        expect(configuration.apps["a"]?.maximize == nil, "modern maximize can be omitted")
    } else { fatalError("both quit and open disabled must load") }
    let maxMinutes = Double.greatestFiniteMagnitude / 60
    for minutes in [Double.leastNonzeroMagnitude, Double.leastNormalMagnitude, 0.5, 2.0, 2.75,
                    123.456, maxMinutes.nextDown, maxMinutes] {
        let modern = appJSON(quit: "{\"enabled\":true,\"minutes\":\(minutes)}")
        let json = "{\"apps\":{\"legacy\":{\"mode\":\"quit\",\"minutes\":\(minutes)},\"modern\":\(modern)}}"
        try Data(json.utf8).write(to: path, options: .atomic)
        if case let .valid(configuration, _) = readConfiguration(at: path.path) {
            expect(configuration.apps["legacy"]?.quit.minutes == minutes, "valid legacy numeric duration must round-trip")
            expect(configuration.apps["modern"]?.quit.minutes == minutes, "valid modern numeric duration must round-trip")
        } else { fatalError("valid numeric duration must load: \(minutes)") }
    }
    var invalidApps = [
        #"{"mode":"bad","minutes":1}"#, #"{"mode":"quit"}"#, #"{"minutes":1}"#,
        #"{"mode":"quit","minutes":1,"quit":null}"#,
        #"{"quit":{"enabled":true,"minutes":30},"minimize":{"enabled":true,"minutes":5}}"#,
        appJSON(quit: "true"), appJSON(minimize: "[]"), appJSON(open: "null"),
        appJSON(quit: #"{"minutes":30}"#), appJSON(minimize: #"{"enabled":true}"#),
        appJSON(open: #"{"enabled":true,"minutes":15}"#),
        appJSON(maximize: "null"), appJSON(maximize: "true"),
        appJSON(maximize: "[]"), appJSON(maximize: "{}"),
    ]
    for enabled in ["0", "1", #""false""#, "null"] {
        invalidApps.append(appJSON(minimize: "{\"enabled\":\(enabled),\"minutes\":5}"))
        invalidApps.append(appJSON(maximize: "{\"enabled\":\(enabled)}"))
    }
    for minutes in ["0", "-0.0", "-1", "\(maxMinutes.nextUp)", "1e309", "NaN", "Infinity", "true", #""1""#, "null"] {
        invalidApps.append("{\"mode\":\"quit\",\"minutes\":\(minutes)}")
        invalidApps.append(appJSON(open: "{\"enabled\":false,\"minutes\":\(minutes)}"))
    }
    let invalidFiles = ["{", "{}", #"{"apps":[]}"#, "{\"apps\":{\"\":\(appJSON())}}"]
        + invalidApps.map { "{\"apps\":{\"a\":\($0)}}" }
    for invalid in invalidFiles {
        try Data(invalid.utf8).write(to: path, options: .atomic)
        if case .invalid = readConfiguration(at: path.path) {} else { fatalError("invalid file must not load: \(invalid)") }
    }
}

do {
    let open = app(open: 1)
    let settings = ["example.app": open]
    var engine = OpenTimingEngine()
    engine.synchronize(running: [], settings: settings, now: 0)
    expect(engine.dueActions(now: 59).isEmpty, "open waits for absence interval")
    let action = engine.dueActions(now: 60).first!
    expect(action.bundleID == "example.app", "absent app becomes due")
    engine.recordAttempt(action, now: 60)
    let unrelated = ["example.app": app(minimize: 5, open: 1, maximize: true)]
    engine.synchronize(running: [], settings: unrelated, now: 61)
    expect(engine.dueActions(now: 119).isEmpty, "open attempts are rate limited")
    expect(engine.dueActions(now: 120) == [action], "unrelated edits preserve the absence timer and retry")
    engine.synchronize(running: ["example.app"], settings: settings, now: 121)
    expect(engine.dueActions(now: 500).isEmpty, "running apps are never reopened")
    engine.synchronize(running: [], settings: settings, now: 501)
    expect(engine.dueActions(now: 560).isEmpty, "quitting starts fresh absence interval")
    let nextAction = engine.dueActions(now: 561)[0]
    expect(nextAction.bundleID == action.bundleID && nextAction != action, "quit app relaunches after a new absence interval")
    let edited = ["example.app": app(open: 2)]
    engine.synchronize(running: [], settings: edited, now: 562)
    expect(engine.dueActions(now: 681).isEmpty, "interval edit resets absence")
    expect(engine.dueActions(now: 682).count == 1, "edited interval applies")
    engine.synchronize(running: [], settings: configured, now: 683)
    expect(engine.dueActions(now: 999).isEmpty, "mode change cancels open")
    engine.synchronize(running: [], settings: settings, now: 1000)
    engine.synchronize(running: [], settings: nil, now: 1059)
    engine.synchronize(running: [], settings: settings, now: 1060)
    expect(engine.dueActions(now: 1119).isEmpty, "invalid config resets absence")
    engine.reset()
    engine.synchronize(running: [], settings: settings, now: 1200)
    expect(engine.dueActions(now: 1259).isEmpty, "wake reset starts a fresh interval")
    engine.synchronize(running: [], settings: settings, now: 10)
    expect(engine.dueActions(now: 69).isEmpty, "backward clock resets absence")
    var processEngine = TimingEngine()
    update(&processEngine, [first], settings, 99, 0)
    expect(due(processEngine, 1000).isEmpty, "open never enters quit/minimize process actions")
    let decoded = try JSONDecoder().decode(Configuration.self, from: Data("{\"apps\":{\"example.app\":{\"mode\":\"open\",\"minutes\":1}}}".utf8))
    expect(decoded.apps["example.app"] == open, "open mode config decodes")
}

do {
    var engine = OpenTimingEngine()
    let settings = ["example.app": app(open: 0.5)]
    engine.synchronize(running: [], settings: settings, now: 0)
    let action = engine.dueActions(now: 30)[0]
    engine.recordAttempt(action, now: 30)
    engine.synchronize(running: [], settings: settings, now: 31)
    expect(engine.dueActions(now: 89).isEmpty, "legacy fractional durations cannot cause rapid retries")
    expect(engine.dueActions(now: 90) == [action], "fractional duration retry floor is one minute")
}

do {
    var engine = OpenTimingEngine()
    let settings = ["example.app": app(open: 1)]
    engine.synchronize(running: [], settings: settings, now: 0)
    let old = engine.dueActions(now: 60)[0]
    engine.recordAttempt(old, now: 60)
    engine.synchronize(running: [], settings: configured, now: 61)
    engine.synchronize(running: [], settings: settings, now: 62)
    engine.recordAttempt(old, now: 100)
    expect(engine.dueActions(now: 121).isEmpty, "re-enabled open waits for a new absence interval")
    let current = engine.dueActions(now: 122)
    expect(current.count == 1 && current[0] != old, "stale completion cannot delay a new absence episode")
    engine.recordAttempt(current[0], now: 123)
    expect(engine.dueActions(now: 182).isEmpty, "current completion extends the retry delay")
    expect(engine.dueActions(now: 183) == current, "current absence can retry after completion")
}

do {
    expect(screenOffBundleIDs == ["company.thebrowser.dia", "notion.id", "local.whiteboard.desktop", "com.pedanticdesign.myday",
                                  "com.spotify.client", "com.apple.finder", "com.apple.MobileSMS", "md.obsidian"], "screen-off targets are exactly the eight approved bundle IDs")
    expect(!screenOffBundleIDs.contains("us.zoom.xos") && !screenOffBundleIDs.contains("com.obsproject.obs-studio") && !screenOffBundleIDs.contains("com.blob.app"), "Zoom, OBS and Blob are excluded")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("screen-off-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let policyPath = directory.appendingPathComponent("screen-off-policy.json").path
    let statePath = directory.appendingPathComponent("screen-off-state.json").path
    try Data("{\"version\":1,\"enabled\":true,\"bundleIDs\":[\"notion.id\",\"com.apple.finder\"]}".utf8).write(to: URL(fileURLWithPath: policyPath))
    if case let .valid(policy, _) = readScreenOffPolicy(at: policyPath) {
        expect(policy.enabled && Set(policy.bundleIDs) == ["notion.id", "com.apple.finder"], "valid screen-off policy loads")
    } else { fatalError("valid screen-off policy must load") }
    for invalid in ["{}", "{", "{\"version\":2,\"enabled\":true,\"bundleIDs\":[\"notion.id\"]}",
                    "{\"version\":1,\"enabled\":true,\"bundleIDs\":[]}",
                    "{\"version\":1,\"enabled\":true,\"bundleIDs\":[\"notion.id\",\"notion.id\"]}",
                    "{\"version\":1,\"enabled\":1,\"bundleIDs\":[\"notion.id\"]}",
                    "{\"version\":1,\"enabled\":true,\"bundleIDs\":[\"us.zoom.xos\"]}"] {
        try Data(invalid.utf8).write(to: URL(fileURLWithPath: policyPath))
        if case .invalid = readScreenOffPolicy(at: policyPath) {} else { fatalError("invalid policy must be rejected: \(invalid)") }
    }
    try Data(repeating: 120, count: 65_537).write(to: URL(fileURLWithPath: policyPath))
    if case .invalid = readScreenOffPolicy(at: policyPath) {} else { fatalError("oversized policy must be rejected") }
    expect(!writeScreenOffState(ScreenOffState(), at: directory.appendingPathComponent("missing/state.json").path), "state persistence failure is reported")
    expect(writeScreenOffState(ScreenOffState(suppressedBundleIDs: ["notion.id", "com.apple.finder"]), at: statePath), "state persists atomically")
    var info = stat()
    expect(lstat(statePath, &info) == 0 && (info.st_mode & 0o777) == 0o600, "state file has private mode")
    if case let .valid(state, _) = readScreenOffState(at: statePath, allowedIDs: ["notion.id"]) {
        expect(state.suppressedBundleIDs == ["notion.id"], "persisted suppression intersects the current policy")
    } else { fatalError("valid state must load") }
    let symlink = directory.appendingPathComponent("state-link").path
    try FileManager.default.createSymbolicLink(atPath: symlink, withDestinationPath: statePath)
    if case .invalid = readScreenOffState(at: symlink, allowedIDs: screenOffBundleIDs) {} else { fatalError("symlink state must be rejected") }
    try Data(repeating: 120, count: 65_537).write(to: URL(fileURLWithPath: statePath))
    if case .invalid = readScreenOffState(at: statePath, allowedIDs: screenOffBundleIDs) {} else { fatalError("oversized state must be rejected") }
    expect(writeScreenOffState(ScreenOffState(suppressedBundleIDs: ["notion.id", "com.apple.finder"]), at: statePath), "valid state can replace oversized state")
    expect(writeScreenOffState(ScreenOffState(suppressedBundleIDs: ["md.obsidian"]), at: symlink), "atomic state replacement does not follow a symlink")
    var replaced = stat()
    expect(lstat(symlink, &replaced) == 0 && (replaced.st_mode & S_IFMT) == S_IFREG && (replaced.st_mode & 0o777) == 0o600, "state writer atomically replaces a symlink without following it")
    if case let .valid(state, _) = readScreenOffState(at: statePath, allowedIDs: screenOffBundleIDs) { expect(state.suppressedBundleIDs == ["notion.id", "com.apple.finder"], "symlink replacement does not mutate the original target") } else { fatalError("original state target remains valid") }
}

do {
    var cycle = ScreenCyclePolicy()
    cycle.establishBaseline(.awake)
    expect(cycle.observe(.awake) == nil, "startup awake baseline does not start a cleanup pass")
    let generation = cycle.observe(.asleep)
    expect(generation == 1, "actual awake-to-asleep transition starts a cycle")
    expect(cycle.observe(.asleep) == nil, "duplicate sleep observation does not start another cycle")
    let identity = ProcessIdentity(pid: 42, launchedAt: 123)
    expect(cycle.markAttempt(identity, generation: 1), "first graceful request can be marked")
    expect(cycle.hasAttemptedInCurrentDarkCycle(identity), "same-cycle timed quit suppression depends on process identity, not mutable policy membership")
    expect(!cycle.markAttempt(identity, generation: 1), "same identity is attempted once per dark cycle")
    expect(cycle.markAttempt(ProcessIdentity(pid: 42, launchedAt: 124), generation: 1), "reused PID with a new launch time is a new process identity")
    expect(cycle.observe(.awake) == nil && !cycle.isCurrentDarkCycle(1), "wake disarms pending dark-cycle action")
    expect(!cycle.hasAttemptedInCurrentDarkCycle(identity), "wake releases same-cycle timed quit suppression")
    expect(cycle.observe(.asleep) == 2 && cycle.markAttempt(identity, generation: 2), "later screen cycle can request once again")
    var darkStartup = ScreenCyclePolicy()
    darkStartup.establishBaseline(.asleep)
    expect(darkStartup.observe(.asleep) == nil, "startup dark baseline does not quit apps")
    var unknownStartup = ScreenCyclePolicy()
    unknownStartup.establishBaseline(.unknown)
    expect(unknownStartup.awaitingBaseline, "unknown startup retains baseline confirmation")
    expect(unknownStartup.observe(.unknown) == nil && unknownStartup.awaitingBaseline, "unknown startup query keeps waiting")
    expect(unknownStartup.observe(.awake) == nil && !unknownStartup.awaitingBaseline, "confirmed startup awake establishes baseline without cleanup")
    expect(unknownStartup.observe(.asleep) == 1, "first screen-off after recovered startup begins cleanup")
    var unknownDarkStartup = ScreenCyclePolicy()
    expect(unknownDarkStartup.observe(.asleep) == nil && !unknownDarkStartup.awaitingBaseline, "confirmed dark startup establishes baseline without cleanup")
}

do {
    var engine = OpenTimingEngine()
    let settings = ["notion.id": app(open: 1), "other.app": app(open: 1)]
    engine.synchronize(running: [], settings: settings, now: 0, suppressed: ["notion.id"])
    expect(engine.dueActions(now: 60).map(\.bundleID) == ["other.app"], "suppressed ID is filtered from Auto Open timing")
    engine.clearAbsence(for: "notion.id")
    engine.synchronize(running: [], settings: settings, now: 60)
    expect(engine.dueActions(now: 119).contains(where: { $0.bundleID == "notion.id" }) == false, "released suppression starts a fresh Auto Open absence interval")
    expect(engine.dueActions(now: 120).contains(where: { $0.bundleID == "notion.id" }), "released ID can resume Auto Open after its interval")
}

do {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("screen-off-recovery-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let policyPath = directory.appendingPathComponent("screen-off-policy.json")
    let statePath = directory.appendingPathComponent("screen-off-state.json").path
    let saved = ScreenOffState(suppressedBundleIDs: ["notion.id", "com.apple.finder"])
    func setPolicy(enabled: Bool, ids: [String]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "enabled": enabled, "bundleIDs": ids])
        try data.write(to: policyPath, options: .atomic)
    }
    expect(writeScreenOffState(saved, at: statePath), "recovery fixture persists")
    try Data("{".utf8).write(to: policyPath)
    let restarted = Monitor(supportPath: directory.path)
    restarted.reloadScreenFiles()
    expect(restarted.screenState == saved, "invalid policy on restart retains approved persisted suppression")
    var engine = OpenTimingEngine()
    engine.synchronize(running: [], settings: ["notion.id": app(open: 1)], now: 0,
                       suppressed: restarted.screenState.suppressedBundleIDs)
    expect(engine.dueActions(now: 60).isEmpty, "invalid policy recovery cannot reopen a suppressed app")
    try Data("{".utf8).write(to: URL(fileURLWithPath: statePath))
    let invalidRestart = Monitor(supportPath: directory.path)
    invalidRestart.reloadScreenFiles()
    expect(invalidRestart.screenState.suppressedBundleIDs == screenOffBundleIDs, "invalid policy and state fail closed within the approved allowlist")
    let invalidData = try Data(contentsOf: URL(fileURLWithPath: statePath))
    expect(invalidData == Data("{".utf8), "invalid recovery does not overwrite corrupt evidence")

    for ids in [Array(saved.suppressedBundleIDs), ["com.apple.finder"]] {
        expect(writeScreenOffState(saved, at: statePath), "reset persisted suppression")
        let enabled = ids.count == 1
        try setPolicy(enabled: enabled, ids: ids)
        let monitor = Monitor(supportPath: directory.path)
        monitor.reloadScreenFiles()
        let expected: Set<String> = enabled ? ["com.apple.finder"] : []
        expect(monitor.screenState.suppressedBundleIDs == expected, "startup applies disabled or narrower policy")
        try setPolicy(enabled: true, ids: Array(saved.suppressedBundleIDs))
        monitor.reloadScreenFiles()
        expect(monitor.screenState.suppressedBundleIDs == expected, "re-enable does not resurrect removed suppression without screen sleep")
    }
    expect(writeScreenOffState(saved, at: statePath), "reset state before removed-policy startup")
    try FileManager.default.removeItem(at: policyPath)
    let removed = Monitor(supportPath: directory.path)
    removed.reloadScreenFiles()
    try setPolicy(enabled: true, ids: Array(saved.suppressedBundleIDs))
    removed.reloadScreenFiles()
    expect(removed.screenState.suppressedBundleIDs.isEmpty, "policy removal at startup persists the release")
}

do {
    var cycle = ScreenCyclePolicy()
    cycle.establishBaseline(.awake)
    expect(cycle.observe(.asleep) == 1, "first dark cycle starts")
    cycle.beginWakeConfirmation()
    expect(!cycle.isCurrentDarkCycle(1), "wake disarms the old dark cycle immediately")
    expect(cycle.observe(.unknown) == nil && cycle.awaitingWake, "unknown wake query retains confirmation")
    expect(cycle.observe(.asleep) == nil && cycle.awaitingWake, "lagging sleep query cannot start cleanup from wake")
    expect(cycle.observe(.awake) == nil && !cycle.awaitingWake, "later awake query rearms normal transitions")
    expect(cycle.observe(.asleep) == 2, "next screen-off starts a new cycle without application activation")
}

do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("config")
    let valid = Data(#"{"apps":{"example.app":{"mode":"quit","minutes":1}}}"#.utf8)
    try valid.write(to: path)
    var cache = ConfigurationCache()
    var loads = 0
    func load(_ path: String) -> ConfigurationRead { loads += 1; return readConfiguration(at: path) }
    func settings() -> [String: AppSettings]? {
        if case let .valid(config, _) = cache.read(at: path.path, loader: load) { return config.apps }
        return nil
    }
    for _ in 0..<101 { expect(settings() == configured, "valid cached config") }
    expect(loads == 1, "101 observations = one full read")
    _ = cache.read(at: path.path, force: true, loader: load)
    expect(loads == 2, "forced read reloads")
    try valid.write(to: path, options: .atomic)
    _ = settings()
    expect(loads == 3, "identical atomic replacement reloads")
    let edited = Data(#"{"apps":{"example.app":{"mode":"quit","minutes":2}}}"#.utf8)
    expect(edited.count == valid.count, "same-size fixture")
    try edited.write(to: path)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: path.path)
    expect(settings()?["example.app"]?.quit.minutes == 2 && loads == 4, "same-size timestamp edit reloads")
    var engine = TimingEngine()
    update(&engine, [first], settings(), 99, 0)
    update(&engine, [first], settings(), 99, 119)
    expect(due(engine, 120) == [firstQuit], "cache hit preserves intervals")
    try Data("{".utf8).write(to: path)
    update(&engine, [first], settings(), 99, 120)
    expect(due(engine, 500).isEmpty, "invalid config clears intervals")
    let failures = loads
    expect(settings() == nil && loads == failures + 1, "failed reads not cached")
    try valid.write(to: path)
    update(&engine, [first], settings(), 99, 501)
    expect(due(engine, 560).isEmpty && due(engine, 561) == [firstQuit], "restoration starts fresh")
    try FileManager.default.removeItem(at: path)
    update(&engine, [first], settings(), 99, 561)
    expect(due(engine, 900).isEmpty, "missing config clears intervals")
    try valid.write(to: path)
    update(&engine, [first], settings(), 99, 901)
    expect(due(engine, 960).isEmpty && due(engine, 961) == [firstQuit], "missing restoration starts fresh")
    let alternate = dir.appendingPathComponent("alternate")
    try valid.write(to: alternate)
    let beforePath = loads
    _ = cache.read(at: alternate.path, loader: load)
    expect(loads == beforePath + 1, "path change reloads")
    try FileManager.default.removeItem(at: alternate)
    try FileManager.default.createSymbolicLink(at: alternate, withDestinationURL: path)
    if case .valid = cache.read(at: alternate.path, loader: load) { fatalError("symlink reused success") }
    try FileManager.default.removeItem(at: alternate)
    try FileManager.default.createDirectory(at: alternate, withIntermediateDirectories: false)
    if case .valid = cache.read(at: alternate.path, loader: load) { fatalError("directory reused success") }
    _ = settings(); cache.clear()
    let beforeClear = loads
    _ = settings()
    expect(loads == beforeClear + 1, "wake clear reloads")
    print("Config: 101 stable observations = 1 full read; force = 2; atomic = 3; same-size edit = 4.")
}

print("All Auto Manage Applications tests passed.")
