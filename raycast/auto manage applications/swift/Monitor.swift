import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

final class Monitor {
    private let workspace = NSWorkspace.shared
    private let supportPath: String
    private var configPath: String { supportPath + "/config.json" }
    private var screenPolicyPath: String { supportPath + "/screen-off-policy.json" }
    private var screenStatePath: String { supportPath + "/screen-off-state.json" }
    private var configurationCache = ConfigurationCache()
    private var engine = TimingEngine()
    private var openEngine = OpenTimingEngine()
    private var pendingOpens: Set<String> = []
    private var stamp: FileStamp?
    private var policyStamp: FileStamp?
    private var stateStamp: FileStamp?
    private var observedPolicyStamp: FileStamp?
    private var observedStateStamp: FileStamp?
    private var screenPolicy: ScreenOffPolicy?
    private(set) var screenState = ScreenOffState()
    private var screenCycle = ScreenCyclePolicy()
    private var acceptedScreenOff: Set<ProcessIdentity> = []
    private var invalidReported = false
    private var policyErrorReported = false
    private var policyInvalid = false
    private var stateErrorReported = false
    private var loggedFailures: Set<ProcessRuleKey> = []
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var screenConfirmationPending = false
    private var systemSleeping = false

    init(supportPath: String = NSHomeDirectory() + "/Library/Application Support/Auto Manage Applications") {
        self.supportPath = supportPath
    }

    func start() {
        screenCycle.establishBaseline(currentDisplayState())
        reloadScreenFiles()
        let center = workspace.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               let identity = Self.identity(app) {
                self.engine.activated(identity)
                for mode in ProcessMode.allCases { self.loggedFailures.remove(ProcessRuleKey(identity: identity, mode: mode)) }
                self.refreshScreenFilesIfChanged()
                if self.currentDisplayState() == .awake, let bundleID = app.bundleIdentifier {
                    _ = self.screenCycle.observe(.awake)
                    self.releaseSuppression(bundleID)
                }
            }
            self.tick()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.tick() })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            self?.reportTermination(notification)
            self?.tick()
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.screenConfirmationPending = true
            self.observeDisplayState()
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.screenConfirmationPending = false
            self.screenCycle.beginWakeConfirmation()
            _ = self.screenCycle.observe(self.currentDisplayState())
            self.tick()
        })
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.systemSleeping = true; self?.resetTimedRules() })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemSleeping = false
            self?.resetTimedRules()
            self?.tick()
        })
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.screenConfirmationPending || self.screenCycle.awaitingWake || self.screenCycle.awaitingBaseline { self.observeDisplayState() }
            self.tick()
        }
    }

    private var isDark: Bool { screenCycle.isCurrentDarkCycle(screenCycle.generation) }

    private func resetTimedRules() {
        configurationCache.clear()
        engine.reset()
        openEngine.reset()
        loggedFailures.removeAll()
    }

    private func currentDisplayState() -> ScreenCyclePolicy.DisplayState {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return .unknown }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success, count > 0, count <= UInt32(displays.count) else { return .unknown }
        return displays.prefix(Int(count)).allSatisfy { CGDisplayIsAsleep($0) != 0 } ? .asleep : .awake
    }

    private func observeDisplayState() {
        let state = currentDisplayState()
        if screenCycle.awaitingWake || screenCycle.awaitingBaseline {
            _ = screenCycle.observe(state)
            return
        }
        if state == .unknown || (screenConfirmationPending && state != .asleep) { return }
        screenConfirmationPending = false
        if let generation = screenCycle.observe(state), let policy = effectivePolicy {
            acceptedScreenOff.removeAll()
            beginScreenOffCycle(policy: policy, generation: generation)
        }
    }

    private static func identity(_ app: NSRunningApplication, allowTerminated: Bool = false) -> ProcessIdentity? {
        guard let launched = app.launchDate, app.processIdentifier > 0, allowTerminated || !app.isTerminated else { return nil }
        return ProcessIdentity(pid: app.processIdentifier, launchedAt: launched.timeIntervalSince1970)
    }

    private func log(_ message: String) {
        if let data = ("Auto Manage Application: " + message + "\n").data(using: .utf8) {
            try? FileHandle.standardError.write(contentsOf: data)
        }
    }

    func reloadScreenFiles() {
        let previousEffectivePolicyIDs = effectivePolicyIDs
        let hadPolicy = screenPolicy != nil
        var stateWasFiltered = false
        switch readScreenOffPolicy(at: screenPolicyPath) {
        case .unavailable:
            screenPolicy = nil
            policyStamp = nil
            policyInvalid = false
            policyErrorReported = false
        case .invalid:
            policyInvalid = true
            policyStamp = nil
            if !policyErrorReported { log("Screen-off policy is invalid; screen-off actions are paused."); policyErrorReported = true }
        case let .valid(policy, freshStamp):
            policyErrorReported = false
            policyInvalid = false
            if freshStamp != policyStamp || screenPolicy != policy {
                screenPolicy = policy
                policyStamp = freshStamp
            }
        }
        switch readScreenOffState(at: screenStatePath, allowedIDs: screenOffBundleIDs) {
        case .unavailable:
            screenState = ScreenOffState(suppressedBundleIDs: policyInvalid ? suppressionIDs : [])
            stateStamp = nil
            stateErrorReported = false
        case .invalid:
            screenState = ScreenOffState(suppressedBundleIDs: suppressionIDs)
            stateStamp = nil
            if !stateErrorReported { log("Screen-off state is invalid; selected apps are conservatively suppressed."); stateErrorReported = true }
        case let .valid(state, freshStamp):
            stateErrorReported = false
            screenState = ScreenOffState(suppressedBundleIDs: state.suppressedBundleIDs.intersection(suppressionIDs))
            stateWasFiltered = state.suppressedBundleIDs != screenState.suppressedBundleIDs
            stateStamp = freshStamp
        }
        if !policyInvalid && (stateWasFiltered || (hadPolicy && previousEffectivePolicyIDs != effectivePolicyIDs)) {
            _ = persistScreenState(force: true)
        }
    }

    private var screenPolicyIDs: Set<String> { Set(screenPolicy?.bundleIDs ?? []) }
    private var suppressionIDs: Set<String> { screenOffSuppressionIDs(policy: screenPolicy, invalid: policyInvalid) }
    private var effectivePolicyIDs: Set<String> { guard screenPolicy?.enabled == true else { return [] }; return screenPolicyIDs }
    private var effectivePolicy: ScreenOffPolicy? { !policyInvalid && screenPolicy?.enabled == true ? screenPolicy : nil }

    @discardableResult private func persistScreenState(force: Bool = false) -> Bool {
        if !force, case let .valid(existing, existingStamp) = readScreenOffState(at: screenStatePath, allowedIDs: suppressionIDs), existing == screenState {
            stateStamp = existingStamp
            observedStateStamp = existingStamp
            stateErrorReported = false
            return true
        }
        guard writeScreenOffState(screenState, at: screenStatePath) else {
            if !stateErrorReported { log("Could not persist screen-off state; screen-off quits are paused."); stateErrorReported = true }
            return false
        }
        if case let .valid(_, freshStamp) = readScreenOffState(at: screenStatePath, allowedIDs: suppressionIDs) { stateStamp = freshStamp; observedStateStamp = freshStamp }
        stateErrorReported = false
        return true
    }

    private func releaseSuppression(_ bundleID: String) {
        guard screenState.suppressedBundleIDs.remove(bundleID) != nil else { return }
        if persistScreenState() { openEngine.clearAbsence(for: bundleID) }
        else { screenState.suppressedBundleIDs.insert(bundleID) }
    }

    private func beginScreenOffCycle(policy: ScreenOffPolicy, generation: UInt64) {
        refreshScreenFilesIfChanged()
        guard policy.enabled, effectivePolicy == policy, screenCycle.isCurrentDarkCycle(generation), currentDisplayState() == .asleep else { return }
        let selected = workspace.runningApplications.compactMap { app -> (NSRunningApplication, ProcessIdentity, String)? in
            guard let id = app.bundleIdentifier, policy.bundleIDs.contains(id), let identity = Self.identity(app) else { return nil }
            return (app, identity, id)
        }
        screenState.suppressedBundleIDs.formUnion(policy.bundleIDs)
        guard persistScreenState() else { return }
        for bundleID in policy.bundleIDs { openEngine.clearAbsence(for: bundleID) }
        for (app, identity, bundleID) in selected {
            guard screenCycle.isCurrentDarkCycle(generation), currentDisplayState() == .asleep, app.bundleIdentifier == bundleID,
                  let current = NSRunningApplication(processIdentifier: identity.pid),
                  Self.identity(current) == identity, current.bundleIdentifier == bundleID,
                  screenCycle.markAttempt(identity, generation: generation) else { continue }
            let accepted = current.terminate()
            if accepted { acceptedScreenOff.insert(identity) }
            log("Screen-off quit request for \(bundleID) \(accepted ? "accepted" : "refused") (pid \(identity.pid)).")
        }
        tick()
    }

    private func reportTermination(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let identity = Self.identity(app, allowTerminated: true), let bundleID = app.bundleIdentifier,
              effectivePolicyIDs.contains(bundleID), acceptedScreenOff.remove(identity) != nil else { return }
        log("Screen-off quit confirmed for \(bundleID) (pid \(identity.pid)).")
    }


    private func diskStamp(_ path: String) -> FileStamp? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileStamp(info)
    }

    private func refreshScreenFilesIfChanged() {
        let policyOnDisk = diskStamp(screenPolicyPath)
        let stateOnDisk = diskStamp(screenStatePath)
        guard policyOnDisk != observedPolicyStamp || stateOnDisk != observedStateStamp else { return }
        observedPolicyStamp = policyOnDisk
        observedStateStamp = stateOnDisk
        reloadScreenFiles()
        let policyAfter = diskStamp(screenPolicyPath)
        let stateAfter = diskStamp(screenStatePath)
        if policyAfter == policyOnDisk { observedPolicyStamp = policyAfter }
        if stateAfter == stateOnDisk { observedStateStamp = stateAfter }
    }

    private func currentConfiguration(force: Bool = false) -> (Configuration, FileStamp)? {
        switch configurationCache.read(at: configPath, force: force) {
        case .unavailable:
            engine.reset()
            openEngine.reset()
            stamp = nil
            invalidReported = false
            return nil
        case .invalid:
            engine.reset()
            openEngine.reset()
            stamp = nil
            if !invalidReported { log("Configuration is invalid or changing; actions are paused.") }
            invalidReported = true
            return nil
        case let .valid(configuration, currentStamp):
            invalidReported = false
            if stamp != currentStamp {
                loggedFailures.removeAll()
                stamp = currentStamp
            }
            return (configuration, currentStamp)
        }
    }

    private func tick() {
        refreshScreenFilesIfChanged()
        guard !systemSleeping, let (configuration, tickStamp) = currentConfiguration() else { return }
        var processes: [ManagedProcess] = []
        var runningBundles: Set<String> = []
        for (bundleID, settings) in configuration.apps {
            let needsIdentity = settings.quit.enabled || settings.minimize.enabled
            guard needsIdentity || settings.open.enabled else { continue }
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                guard !app.isTerminated, app.bundleIdentifier == bundleID else { continue }
                if settings.open.enabled { runningBundles.insert(bundleID) }
                if needsIdentity, let identity = Self.identity(app, allowTerminated: true) {
                    processes.append(ManagedProcess(identity: identity, bundleID: bundleID))
                }
            }
        }
        let live = Set(processes.map(\.identity))
        loggedFailures = loggedFailures.filter { live.contains($0.identity) }
        let now = ProcessInfo.processInfo.systemUptime
        engine.synchronize(processes: processes, settings: configuration.apps,
                           frontmostPID: workspace.frontmostApplication?.processIdentifier, now: now)
        openEngine.synchronize(running: runningBundles,
                               settings: configuration.apps, now: now,
                               suppressed: screenState.suppressedBundleIDs)
        for action in openEngine.dueActions(now: now) {
            openApplication(action, stamp: tickStamp)
        }
        for action in engine.dueActions(now: now) {
            if action.mode == .quit, screenCycle.hasAttemptedInCurrentDarkCycle(action.identity) { continue }
            guard let succeeded = perform(action, stamp: tickStamp) else { continue }
            engine.record(action, succeeded: succeeded || action.mode == .quit,
                          now: ProcessInfo.processInfo.systemUptime)
            if succeeded {
                loggedFailures.remove(action.key)
            } else if loggedFailures.insert(action.key).inserted {
                let suffix = action.mode == .minimize ? "; will retry while it remains inactive." : "."
                log("Could not \(action.mode.rawValue) \(action.bundleID)\(suffix)")
            }
        }
    }

    private func openApplication(_ action: DueOpen, stamp expectedStamp: FileStamp) {
        guard !systemSleeping, !screenState.suppressedBundleIDs.contains(action.bundleID), !pendingOpens.contains(action.bundleID),
              let (configuration, currentStamp) = currentConfiguration(force: true), currentStamp == expectedStamp,
              configuration.apps[action.bundleID]?.open == action.settings,
              openEngine.dueActions(now: ProcessInfo.processInfo.systemUptime).contains(action),
              !workspace.runningApplications.contains(where: { !$0.isTerminated && $0.bundleIdentifier == action.bundleID }) else { return }
        openEngine.recordAttempt(action, now: ProcessInfo.processInfo.systemUptime)
        guard let url = workspace.urlForApplication(withBundleIdentifier: action.bundleID) else {
            log("Could not find \(action.bundleID) for Auto Open; will retry after its interval.")
            return
        }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.hides = true
        options.hidesOthers = false
        options.addsToRecentItems = false
        options.promptsUserIfNeeded = false
        options.createsNewApplicationInstance = false
        // Cocoa apps interpret this launch hint as a request not to create an untitled window.
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                           eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: AEKeyword(keyAELaunchedAsLogInItem))
        options.appleEvent = event
        pendingOpens.insert(action.bundleID)
        let cycleAtRequest = screenCycle.generation
        workspace.openApplication(at: url, configuration: options) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingOpens.remove(action.bundleID)
                if let error { self.log("Could not open \(action.bundleID): \(error.localizedDescription)") }
                if self.isDark && self.screenCycle.generation != cycleAtRequest,
                   self.effectivePolicyIDs.contains(action.bundleID), app != nil {
                    self.log("Auto Open completion for \(action.bundleID) was left running because NSWorkspace may return an independently launched existing instance.")
                }
                guard !self.systemSleeping, let (configuration, _) = self.currentConfiguration(force: true),
                      configuration.apps[action.bundleID]?.open == action.settings else { return }
                self.openEngine.recordAttempt(action, now: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    private func stillEligible(_ action: DueAction, stamp expectedStamp: FileStamp) -> Bool {
        guard let (configuration, currentStamp) = currentConfiguration(force: true), currentStamp == expectedStamp,
              configuration.apps[action.bundleID]?[action.mode] == action.settings,
              engine.isDue(action, now: ProcessInfo.processInfo.systemUptime),
              let frontmost = workspace.frontmostApplication,
              frontmost.processIdentifier != action.identity.pid,
              let app = NSRunningApplication(processIdentifier: action.identity.pid),
              Self.identity(app) == action.identity, app.bundleIdentifier == action.bundleID else { return false }
        return true
    }

    private func perform(_ action: DueAction, stamp: FileStamp) -> Bool? {
        guard stillEligible(action, stamp: stamp) else { return nil }
        if action.mode == .quit && screenCycle.hasAttemptedInCurrentDarkCycle(action.identity) { return nil }
        switch action.mode {
        case .quit:
            guard let app = NSRunningApplication(processIdentifier: action.identity.pid),
                  Self.identity(app) == action.identity else { return nil }
            return app.terminate()
        case .minimize:
            guard AXIsProcessTrusted() else { return false }
            let application = AXUIElementCreateApplication(action.identity.pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { return false }
            var succeeded = true
            for window in windows {
                guard stillEligible(action, stamp: stamp) else { return nil }
                if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) != .success {
                    succeeded = false
                }
            }
            return succeeded
        }
    }
}
