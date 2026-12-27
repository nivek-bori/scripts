import Foundation

enum ManagementMode: String, Decodable {
    case none, quit, minimize, open
}

struct AppSettings: Decodable, Equatable {
    let mode: ManagementMode
    let minutes: Double

    private enum CodingKeys: String, CodingKey {
        case mode, minutes
    }

    init(mode: ManagementMode, minutes: Double) {
        self.mode = mode
        self.minutes = minutes
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mode = try values.decode(ManagementMode.self, forKey: .mode)
        minutes = try values.decode(Double.self, forKey: .minutes)
        guard minutes.isFinite, minutes > 0, minutes <= Double.greatestFiniteMagnitude / 60 else {
            throw DecodingError.dataCorruptedError(forKey: .minutes, in: values, debugDescription: "Invalid duration")
        }
    }
}

struct ProcessIdentity: Hashable {
    let pid: Int32
    let launchedAt: TimeInterval
}

struct ManagedProcess {
    let identity: ProcessIdentity
    let bundleID: String
}

struct DueAction: Equatable {
    let identity: ProcessIdentity
    let bundleID: String
    let settings: AppSettings
}

struct TimingEngine {
    private struct State {
        let bundleID: String
        let settings: AppSettings
        var backgroundSince: TimeInterval?
        var completed = false
        var retryAt: TimeInterval?
    }

    private var states: [ProcessIdentity: State] = [:]

    mutating func reset() {
        states.removeAll()
    }

    mutating func activated(_ identity: ProcessIdentity) {
        guard var state = states[identity] else { return }
        state.backgroundSince = nil
        state.completed = false
        state.retryAt = nil
        states[identity] = state
    }

    mutating func synchronize(
        processes: [ManagedProcess],
        settings: [String: AppSettings]?,
        frontmostPID: Int32?,
        now: TimeInterval
    ) {
        guard let settings, let frontmostPID else {
            reset()
            return
        }

        var next: [ProcessIdentity: State] = [:]
        for process in processes {
            guard let configured = settings[process.bundleID], (configured.mode == .quit || configured.mode == .minimize) else { continue }
            var state: State
            if let existing = states[process.identity], existing.bundleID == process.bundleID, existing.settings == configured {
                state = existing
            } else {
                state = State(bundleID: process.bundleID, settings: configured, backgroundSince: nil)
            }
            if process.identity.pid == frontmostPID {
                state.backgroundSince = nil
                state.completed = false
                state.retryAt = nil
            } else if state.backgroundSince.map({ now < $0 }) ?? true {
                state.backgroundSince = now
                state.completed = false
                state.retryAt = nil
            }
            next[process.identity] = state
        }
        states = next
    }

    func dueActions(now: TimeInterval) -> [DueAction] {
        states.compactMap { identity, state in
            guard let since = state.backgroundSince,
                  !state.completed,
                  now >= since,
                  now - since >= state.settings.minutes * 60,
                  state.retryAt.map({ now >= $0 }) ?? true else { return nil }
            return DueAction(identity: identity, bundleID: state.bundleID, settings: state.settings)
        }
    }

    mutating func record(_ action: DueAction, succeeded: Bool, now: TimeInterval) {
        guard var state = states[action.identity], state.bundleID == action.bundleID,
              state.settings == action.settings, state.backgroundSince != nil else { return }
        if succeeded {
            state.completed = true
            state.retryAt = nil
        } else {
            state.retryAt = now + 60
        }
        states[action.identity] = state
    }
}

// Auto Open tracks absence by bundle ID, not by a process that no longer exists.
struct DueOpen: Equatable {
    let bundleID: String
    let settings: AppSettings
}

struct OpenTimingEngine {
    private struct State {
        let settings: AppSettings
        var since: TimeInterval
        var retryAt: TimeInterval?
    }
    private var states: [String: State] = [:]

    mutating func reset() { states.removeAll() }

    mutating func synchronize(running: Set<String>, settings: [String: AppSettings]?, now: TimeInterval) {
        guard let settings else { reset(); return }
        var next: [String: State] = [:]
        for (bundleID, configured) in settings where configured.mode == .open && !running.contains(bundleID) {
            if let old = states[bundleID], old.settings == configured, now >= old.since {
                next[bundleID] = old
            } else {
                next[bundleID] = State(settings: configured, since: now)
            }
        }
        states = next
    }

    func dueActions(now: TimeInterval) -> [DueOpen] {
        states.compactMap { bundleID, state in
            guard now >= state.since, now - state.since >= state.settings.minutes * 60,
                  state.retryAt.map({ now >= $0 }) ?? true else { return nil }
            return DueOpen(bundleID: bundleID, settings: state.settings)
        }
    }

    mutating func recordAttempt(_ action: DueOpen, now: TimeInterval) {
        guard let state = states[action.bundleID], state.settings == action.settings else { return }
        // Keep legacy fractional intervals compatible, but never retry faster than a minute.
        states[action.bundleID]?.retryAt = now + max(60, action.settings.minutes * 60)
    }
}
