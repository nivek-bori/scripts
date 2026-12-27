import Foundation

private final class Fixture {
    var owned = false
    var disabled: Bool? = false
    var closed: Bool? = false
    var verifySetting = true
    var requestsSucceed = true
    var displayRequestsSucceed = true
    var displayRequests = 0
    var closeLidOnPrevention = false
    var preventionVerified = false
    var events: [String] = []

    var actions: PresenceActions {
        PresenceActions(
            ownsOverride: { self.owned },
            recordOwnership: { self.events.append("record"); self.owned = true },
            clearOwnership: { self.events.append("clear"); self.owned = false },
            sleepDisabled: {
                if self.owned && self.disabled == true { self.preventionVerified = true }
                return self.disabled
            },
            lidClosed: { self.closed },
            setSleepDisabled: {
                self.events.append($0 ? "prevent" : "restore")
                self.preventionVerified = false
                if $0 && self.closeLidOnPrevention { self.closed = true }
                if self.verifySetting { self.disabled = $0 }
            },
            requestSleep: { self.events.append("sleep"); return self.requestsSucceed },
            requestDisplaySleep: {
                assert(self.owned && self.preventionVerified && self.closed == false)
                self.displayRequests += 1
                return self.displayRequestsSucceed
            }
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
        assert(fixture.displayRequests == 1)
        policy.update(.phoneNotNearby, now: 1, actions: actions)
        policy.didWake()
        policy.update(.phoneNotNearby, now: 1.5, actions: actions)
        assert(fixture.displayRequests == 1)
        assert(fixture.events == ["record", "prevent"])

        let restarted = PresencePolicy()
        restarted.update(.phoneNotNearby, now: 2, actions: actions)
        assert(fixture.events == ["record", "prevent"] && fixture.displayRequests == 1)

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
        fixture.closed = false
        fixture.verifySetting = false
        restarted.update(.phoneNotNearby, now: 23, actions: actions)
        restarted.update(.phoneNotNearby, now: 27, actions: actions)
        assert(fixture.events == ["record", "prevent"] && fixture.owned && fixture.displayRequests == 1)
        fixture.verifySetting = true
        restarted.update(.phoneNotNearby, now: 28, actions: actions)
        assert(fixture.events == ["record", "prevent", "record", "prevent"] && fixture.disabled == true)

        assert(fixture.displayRequests == 2)

        for lid: Bool? in [true, nil] {
            let fixture = Fixture()
            fixture.closed = lid
            let policy = PresencePolicy()
            policy.update(.phoneNotNearby, now: 0, actions: fixture.actions)
            assert(fixture.owned && fixture.disabled == true && fixture.displayRequests == 0)
            fixture.closed = false
            policy.update(.phoneNotNearby, now: 1, actions: fixture.actions)
            assert(fixture.displayRequests == 0)
        }

        let closingLid = Fixture()
        closingLid.closeLidOnPrevention = true
        PresencePolicy().update(.phoneNotNearby, now: 0, actions: closingLid.actions)
        assert(closingLid.disabled == true && closingLid.displayRequests == 0)

        let displayFailure = Fixture()
        displayFailure.displayRequestsSucceed = false
        let displayPolicy = PresencePolicy()
        displayPolicy.update(.phoneNotNearby, now: 0, actions: displayFailure.actions)
        assert(displayFailure.owned && displayFailure.disabled == true)
        assert(displayFailure.displayRequests == 1 && displayPolicy.lastAction == "preventSleep")
        assert(displayPolicy.lastError == PresenceError.displaySleepRequestFailed.localizedDescription)
        displayFailure.displayRequestsSucceed = true
        displayPolicy.update(.phoneNotNearby, now: 6, actions: displayFailure.actions)
        assert(displayFailure.displayRequests == 1)
        displayPolicy.update(.phoneNearby, now: 7, actions: displayFailure.actions)
        assert(!displayFailure.owned && displayFailure.disabled == false && displayPolicy.lastError == nil)
        displayPolicy.update(.phoneNotNearby, now: 8, actions: displayFailure.actions)
        assert(displayFailure.displayRequests == 2)

        for decision: PresenceDecision in [.paused, .manualOverride, .phoneNearby, .lowBattery, .batteryUnknown] {
            let fixture = Fixture()
            PresencePolicy().update(decision, now: 0, actions: fixture.actions)
            assert(fixture.displayRequests == 0)
        }
        let unknownSetting = Fixture()
        unknownSetting.disabled = nil
        PresencePolicy().update(.phoneNotNearby, now: 0, actions: unknownSetting.actions)
        assert(unknownSetting.displayRequests == 0)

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
