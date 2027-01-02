import Foundation

struct ControllerSchedule {
    private(set) var monitoring = false
    private var burstUntil: TimeInterval = 0
    private var restorationPending = false

    mutating func updateMonitoring(
        enabled: Bool, owned: Bool, sleepDisabled: Bool?, deadline: TimeInterval?,
        start: () -> Void, stop: () -> Void
    ) -> Bool {
        let needed = enabled && (owned || sleepDisabled != true || deadline != nil)
        guard needed != monitoring else { return false }
        monitoring = needed
        if needed { start() } else { stop() }
        return true
    }

    mutating func extendBurst(now: TimeInterval) {
        burstUntil = now + 5
    }

    mutating func delay(
        now: TimeInterval, wallTime: TimeInterval, deadline: TimeInterval?, expiryCheckTime: TimeInterval,
        lidClosed: Bool?, displayAsleep: Bool, sleepDisabled: Bool?,
        restorePending: Bool, needsRetry: Bool
    ) -> TimeInterval {
        let restoring = restorePending && lidClosed != true
        if restoring && !restorationPending { extendBurst(now: now) }
        restorationPending = restoring
        var interval: TimeInterval = monitoring || needsRetry || restoring ? 5 : 30
        if now < burstUntil || (!restoring && lidClosed == false && !displayAsleep && sleepDisabled == true) {
            interval = 0.5
        }
        if let deadline {
            let remaining = deadline - wallTime
            if remaining > 0 {
                interval = min(interval, remaining)
            } else {
                interval = min(interval, deadline <= expiryCheckTime ? 5 : 0.001)
            }
        }
        return interval
    }

    static func fingerprint(_ files: [URL]) -> [Data?] {
        files.map { try? Data(contentsOf: $0) }
    }
}

struct PresenceStatus: Encodable {
    let updatedAt: Date
    let enabled: Bool
    let batteryPercent: Int?
    let onACPower: Bool?
    let lidClosed: Bool?
    let sleepDisabled: Bool?
    let wifi: PhoneSensorSnapshot
    let bluetooth: PhoneSensorSnapshot
    let reason: PresenceDecision
    let ownsOverride: Bool
    let lastAction: String?
    let lastError: String?

    func needsWrite(previous: PresenceStatus?, elapsed: TimeInterval) -> Bool {
        guard let previous, elapsed < 60 else { return true }
        return enabled != previous.enabled || batteryPercent != previous.batteryPercent
            || onACPower != previous.onACPower || lidClosed != previous.lidClosed
            || sleepDisabled != previous.sleepDisabled || wifi.status != previous.wifi.status
            || wifi.detail != previous.wifi.detail || bluetooth.status != previous.bluetooth.status
            || bluetooth.detail != previous.bluetooth.detail || reason != previous.reason
            || ownsOverride != previous.ownsOverride || lastAction != previous.lastAction
            || lastError != previous.lastError
    }
}
