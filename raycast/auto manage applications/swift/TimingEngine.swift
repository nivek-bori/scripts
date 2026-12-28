import Foundation

enum ProcessMode: String, CaseIterable {
    case minimize, quit
}

struct ProcessIdentity: Hashable {
    let pid: Int32
    let launchedAt: TimeInterval
}

struct ManagedProcess {
    let identity: ProcessIdentity
    let bundleID: String
}

struct ProcessRuleKey: Hashable {
    let identity: ProcessIdentity
    let mode: ProcessMode
}

struct DueAction: Equatable {
    let identity: ProcessIdentity
    let bundleID: String
    let mode: ProcessMode
    let settings: TimedRule

    var key: ProcessRuleKey { ProcessRuleKey(identity: identity, mode: mode) }
}

struct TimingEngine {
    private struct State {
        let bundleID: String
        let settings: TimedRule
        let backgroundSince: TimeInterval
        var completed = false
        var retryAt: TimeInterval?

        func isDue(now: TimeInterval) -> Bool {
            guard !completed, now >= backgroundSince,
                  now - backgroundSince >= settings.minutes * 60 else { return false }
            return retryAt.map { now >= $0 } ?? true
        }
    }

    private var states: [ProcessRuleKey: State] = [:]

    mutating func reset() {
        states.removeAll()
    }

    mutating func activated(_ identity: ProcessIdentity) {
        for mode in ProcessMode.allCases {
            states.removeValue(forKey: ProcessRuleKey(identity: identity, mode: mode))
        }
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

        var next: [ProcessRuleKey: State] = [:]
        for process in processes where process.identity.pid != frontmostPID {
            guard let configured = settings[process.bundleID] else { continue }
            for mode in ProcessMode.allCases {
                let rule = configured[mode]
                guard rule.enabled else { continue }
                let key = ProcessRuleKey(identity: process.identity, mode: mode)
                if let existing = states[key], existing.bundleID == process.bundleID,
                   existing.settings == rule, now >= existing.backgroundSince {
                    next[key] = existing
                } else {
                    next[key] = State(bundleID: process.bundleID, settings: rule, backgroundSince: now)
                }
            }
        }
        states = next
    }

    func dueActions(now: TimeInterval) -> [DueAction] {
        let actions = states.compactMap { key, state -> DueAction? in
            guard state.isDue(now: now) else { return nil }
            return DueAction(identity: key.identity, bundleID: state.bundleID, mode: key.mode, settings: state.settings)
        }
        return actions.sorted { first, second in
            if first.identity.pid != second.identity.pid { return first.identity.pid < second.identity.pid }
            if first.identity.launchedAt != second.identity.launchedAt {
                return first.identity.launchedAt < second.identity.launchedAt
            }
            return first.mode == .minimize && second.mode == .quit
        }
    }

    func isDue(_ action: DueAction, now: TimeInterval) -> Bool {
        guard let state = states[action.key], state.bundleID == action.bundleID,
              state.settings == action.settings else { return false }
        return state.isDue(now: now)
    }

    mutating func record(_ action: DueAction, succeeded: Bool, now: TimeInterval) {
        let key = action.key
        guard var state = states[key], state.bundleID == action.bundleID,
              state.settings == action.settings else { return }
        if succeeded {
            state.completed = true
            state.retryAt = nil
        } else {
            state.retryAt = now + 60
        }
        states[key] = state
    }
}

// Auto Open tracks absence by bundle ID, not by a process that no longer exists.
struct DueOpen: Equatable {
    let bundleID: String
    let settings: TimedRule
    let generation: UUID
}

struct OpenTimingEngine {
    private struct State {
        let settings: TimedRule
        let since: TimeInterval
        let generation = UUID()
        var retryAt: TimeInterval?
    }
    private var states: [String: State] = [:]

    mutating func reset() { states.removeAll() }

    mutating func synchronize(running: Set<String>, settings: [String: AppSettings]?, now: TimeInterval, suppressed: Set<String> = []) {
        guard let settings else { reset(); return }
        var next: [String: State] = [:]
        for (bundleID, configured) in settings where configured.open.enabled && !running.contains(bundleID) && !suppressed.contains(bundleID) {
            let rule = configured.open
            if let old = states[bundleID], old.settings == rule, now >= old.since {
                next[bundleID] = old
            } else {
                next[bundleID] = State(settings: rule, since: now)
            }
        }
        states = next
    }

    mutating func clearAbsence(for bundleID: String) {
        states.removeValue(forKey: bundleID)
    }

    func dueActions(now: TimeInterval) -> [DueOpen] {
        states.compactMap { bundleID, state in
            guard now >= state.since, now - state.since >= state.settings.minutes * 60,
                  state.retryAt.map({ now >= $0 }) ?? true else { return nil }
            return DueOpen(bundleID: bundleID, settings: state.settings, generation: state.generation)
        }
    }

    mutating func recordAttempt(_ action: DueOpen, now: TimeInterval) {
        guard let state = states[action.bundleID], state.settings == action.settings,
              state.generation == action.generation else { return }
        // Keep legacy fractional intervals compatible, but never retry faster than a minute.
        states[action.bundleID]?.retryAt = now + max(60, action.settings.minutes * 60)
    }
}
