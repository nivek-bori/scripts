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

print("All Auto Manage Applications tests passed.")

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

final class ApplicationFixture: NSObject {
    let token: Int
    init(_ token: Int) { self.token = token }
    override var hash: Int { token }
    override func isEqual(_ object: Any?) -> Bool { (object as? ApplicationFixture)?.token == token }
}

do {
    var cache = ApplicationMetadataCache()
    let owner = ApplicationFixture(1)
    var identities = 0, bundles = 0, checks = 0
    var terminated = false, enabled = true
    var processIdentity: ProcessIdentity? = first.identity
    var bundle: String? = first.bundleID
    func observe(_ owners: [ApplicationFixture]) -> ApplicationSnapshot {
        cache.observe(owners, isTerminated: { _ in checks += 1; return terminated }, needsIdentity: { _ in enabled },
                      loadIdentity: { _ in identities += 1; return processIdentity },
                      loadBundleID: { _ in bundles += 1; return bundle })
    }
    for _ in 0..<100 {
        let snapshot = observe([owner])
        expect(snapshot.processes.map(\.identity) == [first.identity] && snapshot.runningBundles == [first.bundleID], "shared snapshot supplies both engines")
    }
    expect(identities == 1 && bundles == 1 && checks == 100, "stable metadata once; liveness every tick")
    _ = observe([ApplicationFixture(1)])
    expect(identities == 1, "equal wrappers reuse metadata")
    processIdentity = identity(first.identity.pid, 2)
    expect(observe([ApplicationFixture(2)]).processes[0].identity != first.identity, "PID reuse reloads")
    _ = observe([]); _ = observe([owner])
    expect(identities == 3, "removal prunes")
    cache.invalidate(ApplicationFixture(1)); _ = observe([owner])
    expect(identities == 4, "equal lifecycle owner invalidates")
    cache.clear(); _ = observe([owner])
    expect(identities == 5, "wake clears")
    terminated = true
    expect(observe([owner]).runningBundles.isEmpty, "termination immediately removes membership")
    terminated = false; _ = observe([owner])
    expect(identities == 6, "termination prunes")
    cache.clear(); processIdentity = nil
    let initialIdentities = identities, initialBundles = bundles
    for _ in 0..<100 {
        let snapshot = observe([owner])
        expect(snapshot.processes.isEmpty && snapshot.runningBundles == [first.bundleID], "missing launch visible to open")
    }
    expect(identities == initialIdentities + 100 && bundles == initialBundles + 1, "retry missing identity only")
    cache.clear(); processIdentity = first.identity; bundle = nil
    let beforeIdentity = identities, beforeBundle = bundles
    _ = observe([owner]); _ = observe([owner])
    expect(identities == beforeIdentity && bundles == beforeBundle + 2, "unknown bundle retries without identity work")
    bundle = first.bundleID; enabled = false
    let disabledCount = identities
    var engine = TimingEngine()
    update(&engine, observe([owner]).processes, [first.bundleID: app(open: 1)], 99, 0)
    expect(identities == disabledCount && due(engine, 1000).isEmpty, "open-only rules skip identity work")
    enabled = true
    let snapshot = observe([owner])
    expect(identities == disabledCount + 1, "enable immediately loads identity")
    update(&engine, snapshot.processes, configured, 99, 1001)
    expect(due(engine, 1060).isEmpty && due(engine, 1061).count == 1, "enable starts fresh process timer")
    print("Applications: 100 stable = 1 identity + 1 bundle load, 100 liveness checks; partial = 100 identity + 1 bundle load.")
}
