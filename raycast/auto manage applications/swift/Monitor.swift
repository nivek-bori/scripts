import AppKit
import ApplicationServices
import Foundation

final class Monitor {
    private let workspace = NSWorkspace.shared
    private let configPath = NSHomeDirectory() + "/Library/Application Support/Auto Manage Applications/config.json"
    private var configurationCache = ConfigurationCache()
    private var applicationCache = ApplicationMetadataCache()
    private var engine = TimingEngine()
    private var openEngine = OpenTimingEngine()
    private var pendingOpens: Set<String> = []
    private var stamp: FileStamp?
    private var invalidReported = false
    private var loggedFailures: Set<ProcessRuleKey> = []
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var sleeping = false

    func start() {
        let center = workspace.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               let identity = Self.identity(app) {
                self?.engine.activated(identity)
                for mode in ProcessMode.allCases {
                    self?.loggedFailures.remove(ProcessRuleKey(identity: identity, mode: mode))
                }
            }
            self?.tick()
        })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.applicationCache.invalidate(app)
                }
                self?.tick()
            })
        }
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = true
            self?.configurationCache.clear()
            self?.applicationCache.clear()
            self?.engine.reset()
            self?.openEngine.reset()
            self?.loggedFailures.removeAll()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = false
            self?.configurationCache.clear()
            self?.applicationCache.clear()
            self?.engine.reset()
            self?.openEngine.reset()
            self?.loggedFailures.removeAll()
            self?.tick()
        })
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    private static func identity(_ app: NSRunningApplication) -> ProcessIdentity? {
        guard let launched = app.launchDate, app.processIdentifier > 0, !app.isTerminated else { return nil }
        return ProcessIdentity(pid: app.processIdentifier, launchedAt: launched.timeIntervalSince1970)
    }

    private func log(_ message: String) {
        if let data = ("Auto Manage Application: " + message + "\n").data(using: .utf8) {
            try? FileHandle.standardError.write(contentsOf: data)
        }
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
        guard !sleeping else { return }
        guard let (configuration, tickStamp) = currentConfiguration() else { return }
        let running = workspace.runningApplications
        let snapshot = applicationCache.observe(running, isTerminated: { $0.isTerminated }, needsIdentity: { bundleID in
            guard let settings = configuration.apps[bundleID] else { return false }
            return settings.quit.enabled || settings.minimize.enabled
        }, loadIdentity: { app in
            guard let launched = app.launchDate else { return nil }
            let pid = app.processIdentifier
            return pid > 0 ? ProcessIdentity(pid: pid, launchedAt: launched.timeIntervalSince1970) : nil
        }, loadBundleID: { $0.bundleIdentifier })
        let processes = snapshot.processes
        let live = Set(processes.map(\.identity))
        loggedFailures = loggedFailures.filter { live.contains($0.identity) }
        let now = ProcessInfo.processInfo.systemUptime
        engine.synchronize(processes: processes, settings: configuration.apps,
                           frontmostPID: workspace.frontmostApplication?.processIdentifier, now: now)
        openEngine.synchronize(running: snapshot.runningBundles,
                               settings: configuration.apps, now: now)
        for action in openEngine.dueActions(now: now) {
            openApplication(action, stamp: tickStamp)
        }
        for action in engine.dueActions(now: now) {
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
        guard !sleeping, !pendingOpens.contains(action.bundleID),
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
        workspace.openApplication(at: url, configuration: options) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingOpens.remove(action.bundleID)
                if let error { self.log("Could not open \(action.bundleID): \(error.localizedDescription)") }
                guard !self.sleeping, let (configuration, _) = self.currentConfiguration(force: true),
                      configuration.apps[action.bundleID]?.open == action.settings else { return }
                // Rate-limit from completion too, including launches that fail slowly.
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
