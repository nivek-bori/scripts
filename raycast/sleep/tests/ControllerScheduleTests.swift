import Foundation

@main struct ControllerScheduleTests {
    static func main() throws {
        monitoring()
        delays()
        try files()
        status()
        print("Controller scheduler tests passed")
    }

    private static func monitoring() {
        var schedule = ControllerSchedule()
        var starts = 0
        var stops = 0
        func update(_ enabled: Bool, _ owned: Bool, _ disabled: Bool?, _ deadline: TimeInterval?) -> Bool {
            schedule.updateMonitoring(
                enabled: enabled, owned: owned, sleepDisabled: disabled, deadline: deadline,
                start: { starts += 1 }, stop: { stops += 1 }
            )
        }

        precondition(!update(false, true, false, 100) && !schedule.monitoring)
        precondition(!update(true, false, true, nil) && !schedule.monitoring)
        precondition(update(true, false, true, 100) && schedule.monitoring)
        precondition(!update(true, false, true, 100))
        precondition(!update(true, true, true, nil))
        precondition(!update(true, false, nil, nil))
        precondition(update(false, true, false, nil) && !schedule.monitoring)
        precondition(!update(false, false, false, nil))
        precondition(starts == 1 && stops == 1)
    }

    private static func delays() {
        var schedule = ControllerSchedule()
        func delay(
            _ now: TimeInterval = 100, wall: TimeInterval = 200, deadline: TimeInterval? = nil,
            expiryCheck: TimeInterval = 200, closed: Bool? = false, dark: Bool = false,
            prevented: Bool? = false, restoring: Bool = false, retry: Bool = false
        ) -> TimeInterval {
            schedule.delay(
                now: now, wallTime: wall, deadline: deadline, expiryCheckTime: expiryCheck,
                lidClosed: closed, displayAsleep: dark, sleepDisabled: prevented,
                restorePending: restoring, needsRetry: retry
            )
        }

        precondition(delay() == 30)
        precondition(delay(deadline: 202) == 2)
        precondition(delay(deadline: 200) == 5)
        let crossedDeadline = delay(wall: 202, deadline: 201)
        precondition(crossedDeadline > 0 && crossedDeadline < 0.5)
        precondition(delay(wall: 199, deadline: 201) == 2)
        precondition(delay(retry: true) == 5)
        precondition(delay(prevented: true) == 0.5)
        precondition(delay(dark: true, prevented: true) == 30)
        precondition(delay(closed: true, prevented: true, restoring: true) == 30)
        precondition(delay(closed: nil, prevented: true) == 30)
        precondition(delay(restoring: true) == 0.5)
        precondition(delay(104, dark: true, prevented: true, restoring: true) == 0.5)
        precondition(delay(105, prevented: true, restoring: true) == 5)
        precondition(delay(106, dark: true, prevented: true) == 30)
        schedule.extendBurst(now: 106)
        precondition(delay(109, closed: true, dark: true, prevented: true) == 0.5)
        precondition(delay(111, closed: true, dark: true, prevented: true) == 30)
        _ = schedule.updateMonitoring(
            enabled: true, owned: false, sleepDisabled: false, deadline: nil, start: {}, stop: {}
        )
        precondition(delay(111, closed: true, dark: true) == 5)
        precondition(delay(111, deadline: 201, closed: true, dark: true) == 1)
    }

    private static func files() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = PresenceFiles(directory: directory)
        let deadline = SleepDeadline(directory: directory)
        let restoreFile = directory.appendingPathComponent("restore-brightness.json")
        let paths = [files.enableFile, files.ownershipFile, deadline.file]
        func fingerprint() -> [Data?] { ControllerSchedule.fingerprint(paths) }

        let initial = fingerprint()
        try Data().write(to: files.status, options: .atomic)
        try Data().write(to: directory.appendingPathComponent("sleep-deadline.lock"))
        try Data("0.5".utf8).write(to: restoreFile, options: .atomic)
        precondition(fingerprint() == initial)
        let cycle = try BrightnessCycle(restoreFile: restoreFile)
        precondition(cycle.hasPendingRestore)
        cycle.update(lidClosed: false, sleepDisabled: true) { BrightnessPanel(read: { 0.5 }, write: { _ in false }) }
        precondition(!cycle.hasPendingRestore && fingerprint() == initial)
        try files.enable()
        let enabled = fingerprint()
        precondition(enabled != initial)
        try files.enable()
        precondition(fingerprint() == enabled)
        try files.recordOwnership()
        let owned = fingerprint()
        precondition(owned != enabled)
        try Data("invalid".utf8).write(to: deadline.file, options: .atomic)
        let invalid = fingerprint()
        precondition(invalid != owned && deadline.readDeadline() == nil)
        try Data("200\n".utf8).write(to: deadline.file, options: .atomic)
        precondition(fingerprint() != invalid && deadline.readDeadline() == 200)
    }

    private static func status() {
        func value(age: Double, detail: String = "Wi-Fi responded", battery: Int = 40) -> PresenceStatus {
            let sensor = PhoneSensorSnapshot(status: .nearby, detail: detail, ageSeconds: age)
            return PresenceStatus(
                updatedAt: Date(), enabled: true, batteryPercent: battery, onACPower: false,
                lidClosed: true, sleepDisabled: false, wifi: sensor, bluetooth: sensor,
                reason: .phoneNearby, ownsOverride: false, lastAction: nil, lastError: nil
            )
        }

        let initial = value(age: 1)
        precondition(initial.needsWrite(previous: nil, elapsed: 0))
        precondition(!value(age: 2).needsWrite(previous: initial, elapsed: 59))
        precondition(value(age: 2).needsWrite(previous: initial, elapsed: 60))
        precondition(value(age: 2, detail: "Inquiry completed").needsWrite(previous: initial, elapsed: 1))
        precondition(value(age: 2, battery: 39).needsWrite(previous: initial, elapsed: 1))
    }
}
