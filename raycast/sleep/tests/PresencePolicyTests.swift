import Foundation

private final class Fixture {
    var owned = false
    var disabled: Bool? = false
    var closed: Bool? = false
    var verifySetting = true
    var requestsSucceed = true
    var events: [String] = []

    var actions: PresenceActions {
        PresenceActions(
            ownsOverride: { self.owned },
            recordOwnership: { self.events.append("record"); self.owned = true },
            clearOwnership: { self.events.append("clear"); self.owned = false },
            sleepDisabled: { self.disabled },
            lidClosed: { self.closed },
            setSleepDisabled: {
                self.events.append($0 ? "prevent" : "restore")
                if self.verifySetting { self.disabled = $0 }
            },
            requestSleep: { self.events.append("sleep"); return self.requestsSucceed }
        )
    }
}

@main struct PresencePolicyTests {
    static func main() throws {
        for wifi in [false, true] {
            for bluetooth in [false, true] {
                for battery in [19, 20, 21, nil] {
                    for onAC in [false, true] {
                        let decision = PresenceDecision.evaluate(
                            wifiNearby: wifi, bluetoothNearby: bluetooth, battery: battery, onACPower: onAC
                        )
                        let lowBatteryAllows = !onAC && (battery == 19 || battery == 20)
                        assert(decision.allowsSleep == (wifi || bluetooth || lowBatteryAllows))
                        if battery == nil && !wifi && !bluetooth { assert(decision == .batteryUnknown) }
                    }
                }
                assert(PresenceDecision.evaluate(wifiNearby: wifi, bluetoothNearby: bluetooth, battery: 20, onACPower: true)
                    == (wifi || bluetooth ? .phoneNearby : .phoneNotNearby))
                assert(PresenceDecision.evaluate(wifiNearby: wifi, bluetoothNearby: bluetooth, battery: 20, onACPower: false)
                    == .lowBattery)
            }
        }

        let fixture = Fixture()
        let policy = PresencePolicy()
        let actions = fixture.actions
        policy.update(.phoneNotNearby, now: 0, actions: actions)
        policy.update(.phoneNotNearby, now: 1, actions: actions)
        assert(fixture.events == ["record", "prevent"])

        let restarted = PresencePolicy()
        restarted.update(.phoneNotNearby, now: 2, actions: actions)
        assert(fixture.events == ["record", "prevent"])

        fixture.closed = true
        fixture.verifySetting = false
        restarted.update(.lowBattery, now: 3, actions: actions)
        restarted.update(.lowBattery, now: 7, actions: actions)
        assert(fixture.events == ["record", "prevent", "restore"])
        assert(fixture.owned)
        assert(restarted.lastError != nil)
        fixture.verifySetting = true
        restarted.update(.lowBattery, now: 8, actions: actions)
        restarted.update(.phoneNearby, now: 9, actions: actions)
        assert(fixture.events == ["record", "prevent", "restore", "restore", "clear", "sleep"])
        assert(!fixture.owned && restarted.lastError == nil)

        restarted.didWake()
        fixture.requestsSucceed = false
        restarted.update(.phoneNearby, now: 10, actions: actions)
        restarted.update(.phoneNearby, now: 14, actions: actions)
        assert(fixture.events.suffix(2) == ["sleep", "sleep"])
        assert(restarted.lastError != nil)
        fixture.requestsSucceed = true
        restarted.update(.phoneNearby, now: 15, actions: actions)
        assert(fixture.events.suffix(3) == ["sleep", "sleep", "sleep"])
        assert(restarted.lastError == nil)

        fixture.events.removeAll()
        fixture.closed = nil
        restarted.update(.phoneNearby, now: 16, actions: actions)
        fixture.closed = false
        restarted.update(.phoneNearby, now: 17, actions: actions)
        assert(fixture.events.isEmpty)
        fixture.disabled = true
        fixture.closed = true
        restarted.update(.paused, now: 18, actions: actions)
        restarted.update(.manualOverride, now: 19, actions: actions)
        assert(fixture.events.isEmpty)
        fixture.owned = true
        restarted.update(.paused, now: 20, actions: actions)
        assert(fixture.events == ["restore", "clear"])

        fixture.events.removeAll()
        fixture.owned = true
        fixture.disabled = true
        PresencePolicy().update(.batteryUnknown, now: 21, actions: actions)
        assert(fixture.events == ["restore", "clear"])
        restarted.update(.batteryUnknown, now: 22, actions: actions)
        assert(fixture.events == ["restore", "clear"])

        fixture.events.removeAll()
        fixture.verifySetting = false
        restarted.update(.phoneNotNearby, now: 23, actions: actions)
        restarted.update(.phoneNotNearby, now: 27, actions: actions)
        assert(fixture.events == ["record", "prevent"] && fixture.owned)
        fixture.verifySetting = true
        restarted.update(.phoneNotNearby, now: 28, actions: actions)
        assert(fixture.events == ["record", "prevent", "record", "prevent"] && fixture.disabled == true)

        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let deadlineFile = directory.appendingPathComponent("sleep-deadline")
        let deadline = SleepDeadline(directory: directory)
        let files = PresenceFiles(directory: directory)
        var sleepCalls = 0
        func requestSleep() -> Bool {
            sleepCalls += 1
            return true
        }
        try files.enable()
        try "1".write(to: deadlineFile, atomically: true, encoding: .utf8)
        deadline.expireIfNeeded(
            sleepDisabled: { true }, lidClosed: { true }, requestSleep: requestSleep,
            keepPrevention: { try files.recordOwnership(); return true }
        )
        assert(files.ownsOverride && sleepCalls == 0 && !FileManager.default.fileExists(atPath: deadlineFile.path))
        try files.clearOwnership()
        try files.disable()
        try "1".write(to: deadlineFile, atomically: true, encoding: .utf8)
        deadline.expireIfNeeded(sleepDisabled: { false }, lidClosed: { true }, requestSleep: requestSleep)
        assert(sleepCalls == 1 && !FileManager.default.fileExists(atPath: deadlineFile.path))

        print("Presence policy tests passed")
    }
}
