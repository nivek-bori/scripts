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
let quit = AppSettings(mode: .quit, minutes: 1)
let minimize = AppSettings(mode: .minimize, minutes: 3)
let none = AppSettings(mode: .none, minutes: 1)
let configured = ["example.app": quit]

func update(_ engine: inout TimingEngine, _ processes: [ManagedProcess] = [first],
            _ settings: [String: AppSettings]? = configured, _ frontmost: Int32? = 99, _ now: TimeInterval) {
    engine.synchronize(processes: processes, settings: settings, frontmostPID: frontmost, now: now)
}

func due(_ engine: TimingEngine, _ now: TimeInterval) -> Set<ProcessIdentity> {
    Set(engine.dueActions(now: now).map(\.identity))
}

do {
    var engine = TimingEngine()
    update(&engine, [first, second, other], configured, 10, 0)
    expect(due(engine, 59).isEmpty, "no action before timeout")
    expect(due(engine, 60) == [second.identity], "only configured background process is due")
    update(&engine, [first, second, other], configured, 99, 61)
    expect(due(engine, 120) == [second.identity], "foreground time must not count")
    expect(due(engine, 121) == [first.identity, second.identity], "each process has an independent interval")
    let action = engine.dueActions(now: 121).first { $0.identity == first.identity }!
    engine.record(action, succeeded: true, now: 121)
    expect(due(engine, 200) == [second.identity], "successful action triggers once")
    engine.activated(first.identity)
    update(&engine, [first, second], configured, 99, 201)
    expect(due(engine, 260) == [second.identity], "activation resets even between samples")
    expect(due(engine, 261) == [first.identity, second.identity], "activation permits a fresh timeout")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], configured, 99, 0)
    let action = engine.dueActions(now: 60)[0]
    engine.record(action, succeeded: false, now: 60)
    expect(due(engine, 119).isEmpty, "failure must not retry in a tight loop")
    expect(due(engine, 120) == [first.identity], "failure retries after one minute")
    update(&engine, [first], configured, 10, 121)
    update(&engine, [first], configured, 99, 122)
    expect(due(engine, 181).isEmpty, "foreground resets the retry and interval")
    expect(due(engine, 182) == [first.identity], "new inactive interval becomes due")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], configured, 99, 0)
    update(&engine, [first], ["example.app": minimize], 99, 59)
    expect(due(engine, 238).isEmpty, "mode and duration edits restart the timer")
    expect(due(engine, 239) == [first.identity], "new duration is measured from edit")
    update(&engine, [first], ["example.app": AppSettings(mode: .minimize, minutes: 1)], 99, 240)
    expect(due(engine, 299).isEmpty, "duration-only edits restart the timer")
    update(&engine, [first], ["example.app": none], 99, 300)
    expect(due(engine, 500).isEmpty, "none is never eligible")
    update(&engine, [first], configured, 99, 501)
    update(&engine, [first], nil, 99, 560)
    update(&engine, [first], configured, 99, 561)
    expect(due(engine, 620).isEmpty, "invalid or absent configuration clears old intervals")
    expect(due(engine, 621) == [first.identity], "restored configuration starts a new interval")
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
    expect(due(engine, 60) == [other.identity], "valid edits preserve unaffected process timers")
    expect(due(engine, 238) == [other.identity], "changed process gets a full new interval")
    expect(due(engine, 239) == [first.identity, other.identity], "changed process uses its new duration")
}

do {
    var engine = TimingEngine()
    let fractional = AppSettings(mode: .quit, minutes: 0.5)
    let arbitrary = AppSettings(mode: .quit, minutes: 2.75)
    update(&engine, [first, other], ["example.app": fractional, "example.other": quit], 99, 0)
    expect(due(engine, 29.999).isEmpty, "fractional interval must not fire early")
    expect(due(engine, 30) == [first.identity], "fractional interval fires at its exact duration")
    update(&engine, [first, other], ["example.app": arbitrary, "example.other": quit], 99, 40)
    expect(due(engine, 60) == [other.identity], "duration edit preserves other application timers")
    expect(due(engine, 204.999) == [other.identity], "arbitrary interval restarts on duration edit")
    expect(due(engine, 205) == [first.identity, other.identity], "arbitrary interval fires at its new duration")
}

do {
    var engine = TimingEngine()
    let maxMinutes = Double.greatestFiniteMagnitude / 60
    let maxSeconds = maxMinutes * 60
    update(&engine, [first], ["example.app": AppSettings(mode: .quit, minutes: maxMinutes)], 99, 0)
    expect(due(engine, maxSeconds.nextDown).isEmpty, "maximum interval must not fire early")
    expect(due(engine, maxSeconds) == [first.identity], "maximum interval converts to finite seconds")
}

do {
    var engine = TimingEngine()
    update(&engine, [first], configured, 99, 0)
    engine.reset()
    update(&engine, [first], configured, 99, 59)
    expect(due(engine, 118).isEmpty, "wake resets the interval")
    expect(due(engine, 119) == [first.identity], "fresh interval after wake")
    var restarted = TimingEngine()
    update(&restarted, [first], configured, 99, 120)
    expect(due(restarted, 179).isEmpty, "restart does not retain previous state")
    update(&restarted, [], configured, 99, 180)
    update(&restarted, [first], configured, 99, 181)
    expect(due(restarted, 240).isEmpty, "exited process is not retained")
    let reused = ManagedProcess(identity: identity(10, 2), bundleID: "example.app")
    update(&restarted, [reused], configured, 99, 241)
    expect(due(restarted, 300).isEmpty, "reused PID is a different process")
    expect(due(restarted, 301) == [reused.identity], "reused PID gets a full interval")
    update(&restarted, [reused], configured, 99, 10)
    expect(due(restarted, 69).isEmpty, "backward clock movement resets the interval")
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
    let maxMinutes = Double.greatestFiniteMagnitude / 60
    for minutes in [Double.leastNonzeroMagnitude, Double.leastNormalMagnitude, 0.5, 2.0, 2.75,
                    123.456, maxMinutes.nextDown, maxMinutes] {
        let json = "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":\(minutes)}}}"
        try Data(json.utf8).write(to: path, options: .atomic)
        if case let .valid(configuration, _) = readConfiguration(at: path.path) {
            expect(configuration.apps["a"]?.minutes == minutes, "valid numeric duration must round-trip")
        } else { fatalError("valid numeric duration must load: \(minutes)") }
    }
    for invalid in ["{", "{}", "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":0}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":-0.0}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":-1}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":\(maxMinutes.nextUp)}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":1e309}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":NaN}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":Infinity}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":true}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":\"1\"}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\",\"minutes\":null}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"bad\",\"minutes\":1}}}",
                    "{\"apps\":{\"a\":{\"mode\":\"quit\"}}}"] {
        try Data(invalid.utf8).write(to: path, options: .atomic)
        if case .invalid = readConfiguration(at: path.path) {} else { fatalError("invalid file must not load: \(invalid)") }
    }
}

do {
    let open = AppSettings(mode: .open, minutes: 1)
    let settings = ["example.app": open]
    var engine = OpenTimingEngine()
    engine.synchronize(running: [], settings: settings, now: 0)
    expect(engine.dueActions(now: 59).isEmpty, "open waits for absence interval")
    let action = engine.dueActions(now: 60).first!
    expect(action.bundleID == "example.app", "absent app becomes due")
    engine.recordAttempt(action, now: 60)
    engine.synchronize(running: [], settings: settings, now: 61)
    expect(engine.dueActions(now: 119).isEmpty, "open attempts are rate limited")
    expect(engine.dueActions(now: 120) == [action], "failed launch can retry")
    engine.synchronize(running: ["example.app"], settings: settings, now: 121)
    expect(engine.dueActions(now: 500).isEmpty, "running apps are never reopened")
    engine.synchronize(running: [], settings: settings, now: 501)
    expect(engine.dueActions(now: 560).isEmpty, "quitting starts fresh absence interval")
    expect(engine.dueActions(now: 561) == [action], "quit app relaunches after interval")
    let edited = ["example.app": AppSettings(mode: .open, minutes: 2)]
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
    let settings = ["example.app": AppSettings(mode: .open, minutes: 0.5)]
    engine.synchronize(running: [], settings: settings, now: 0)
    let action = engine.dueActions(now: 30)[0]
    engine.recordAttempt(action, now: 30)
    engine.synchronize(running: [], settings: settings, now: 31)
    expect(engine.dueActions(now: 89).isEmpty, "legacy fractional durations cannot cause rapid retries")
    expect(engine.dueActions(now: 90) == [action], "fractional duration retry floor is one minute")
}

print("All Auto Manage Applications tests passed.")
