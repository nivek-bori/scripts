import Darwin
import Foundation

enum PresenceDecision: String, Encodable {
    case paused, manualOverride, lowBattery, phoneNearby, phoneNotNearby, batteryUnknown

    static func evaluate(wifiNearby: Bool, bluetoothNearby: Bool, battery: Int?, onACPower: Bool) -> Self {
        if !onACPower, let battery, battery <= 20 { return .lowBattery }
        if wifiNearby || bluetoothNearby { return .phoneNearby }
        return battery == nil ? .batteryUnknown : .phoneNotNearby
    }

    var allowsSleep: Bool { self == .lowBattery || self == .phoneNearby }
}

struct PresenceActions {
    let ownsOverride: () -> Bool
    let recordOwnership: () throws -> Void
    let clearOwnership: () throws -> Void
    let sleepDisabled: () -> Bool?
    let lidClosed: () -> Bool?
    let setSleepDisabled: (Bool) throws -> Void
    let requestSleep: () -> Bool
    let requestDisplaySleep: () -> Bool
}

enum PresenceError: LocalizedError {
    case settingUnverified(Bool), sleepRequestFailed, displaySleepRequestFailed, pmsetFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .settingUnverified(let disabled): return "Could not verify SleepDisabled=\(disabled ? 1 : 0)."
        case .sleepRequestFailed: return "macOS did not accept the sleep request."
        case .displaySleepRequestFailed: return "macOS did not accept the display sleep request."
        case .pmsetFailed(let status): return "sudo pmset exited with status \(status)."
        }
    }
}

final class PresencePolicy {
    private enum Action: String { case preventSleep, restoreSleep, requestSleep }
    private var retryAfter: [Action: TimeInterval] = [:]
    private var sleepRequested = false
    private var recovering = true
    private(set) var lastAction: String?
    private(set) var lastError: String?

    func didWake() {
        sleepRequested = false
        retryAfter[.requestSleep] = nil
    }

    static func release(_ actions: PresenceActions) throws {
        guard actions.ownsOverride() else { return }
        if actions.sleepDisabled() != false {
            try actions.setSleepDisabled(false)
            guard actions.sleepDisabled() == false else { throw PresenceError.settingUnverified(false) }
        }
        try actions.clearOwnership()
    }

    func update(_ decision: PresenceDecision, now: TimeInterval, actions: PresenceActions) {
        if !decision.allowsSleep || actions.lidClosed() != true || actions.sleepDisabled() == true {
            sleepRequested = false
        }

        if (recovering && decision == .batteryUnknown) || decision == .paused || decision.allowsSleep {
            if actions.ownsOverride(), !perform(.restoreSleep, now: now, {
                try Self.release(actions)
            }) { return }
        }
        recovering = false

        if decision == .phoneNotNearby, let disabled = actions.sleepDisabled(), !disabled {
            let preventionStarted = perform(.preventSleep, now: now) {
                try actions.recordOwnership()
                try actions.setSleepDisabled(true)
                guard actions.sleepDisabled() == true else { throw PresenceError.settingUnverified(true) }
            }
            if preventionStarted, actions.lidClosed() == false, !actions.requestDisplaySleep() {
                lastError = PresenceError.displaySleepRequestFailed.localizedDescription
            }
        } else if decision.allowsSleep, !sleepRequested, actions.sleepDisabled() == false,
                  actions.lidClosed() == true {
            sleepRequested = perform(.requestSleep, now: now) {
                guard actions.requestSleep() else { throw PresenceError.sleepRequestFailed }
            }
        }
    }

    private func perform(_ action: Action, now: TimeInterval, _ body: () throws -> Void) -> Bool {
        if let retry = retryAfter[action], now < retry { return false }
        lastAction = action.rawValue
        do {
            try body()
            retryAfter[action] = nil
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            retryAfter[action] = now + 5
            return false
        }
    }
}

struct PresenceFiles {
    private let directory: URL
    var status: URL { directory.appendingPathComponent("phone-sleep-status.json") }
    private var enableFile: URL { directory.appendingPathComponent("phone-sleep-enabled") }
    private var ownershipFile: URL { directory.appendingPathComponent("phone-sleep-owned") }
    var enabled: Bool { FileManager.default.fileExists(atPath: enableFile.path) }
    var ownsOverride: Bool { FileManager.default.fileExists(atPath: ownershipFile.path) }

    init(directory: URL) { self.directory = directory }

    func enable() throws { try Data().write(to: enableFile, options: .atomic) }
    func disable() throws { try remove(enableFile) }
    func recordOwnership() throws { try Data().write(to: ownershipFile, options: .atomic) }
    func clearOwnership() throws { try remove(ownershipFile) }

    func withLock<Result>(waiting: Bool = false, _ work: () throws -> Result) throws -> Result? {
        let path = directory.appendingPathComponent("sleep-deadline.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        if flock(fd, waiting ? LOCK_EX : LOCK_EX | LOCK_NB) != 0 {
            if !waiting && errno == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try work()
    }

    private func remove(_ file: URL) throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {}
    }
}
