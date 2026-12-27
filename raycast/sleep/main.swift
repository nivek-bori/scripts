import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import OSLog

private let serviceLabel = "com.nivekbori.raycast.lid-sleep"
private let log = Logger(subsystem: serviceLabel, category: "watcher")

private func openPowerDomain() -> io_service_t {
    IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("IOPMrootDomain"))
}

private func readPowerFlag(_ domain: io_service_t, _ name: String) -> Bool? {
    IORegistryEntryCreateCFProperty(domain, name as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? Bool
}

private func onACPower() -> Bool? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let source = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else { return nil }
    return source == kIOPSACPowerValue
}

private func batteryPercentage() -> Int? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in sources {
        guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let current = description[kIOPSCurrentCapacityKey] as? Int,
              let maximum = description[kIOPSMaxCapacityKey] as? Int,
              maximum > 0, current >= 0, current <= maximum else { continue }
        return Int((100 * Double(current) / Double(maximum)).rounded(.up))
    }
    return nil
}

private func setSleepDisabled(_ disabled: Bool, domain: io_service_t) throws {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
    command.arguments = ["-n", "-k", "--", "/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"]
    command.standardInput = FileHandle.nullDevice
    command.standardOutput = FileHandle.nullDevice
    command.standardError = FileHandle.nullDevice
    try command.run()
    command.waitUntilExit()
    guard command.terminationStatus == 0 else { throw PresenceError.pmsetFailed(command.terminationStatus) }
    for _ in 0..<20 {
        if readPowerFlag(domain, "SleepDisabled") == disabled { return }
        Thread.sleep(forTimeInterval: 0.1)
    }
}

private func requestDisplaySleep(domain: io_service_t) -> Bool {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    command.arguments = ["displaysleepnow"]
    command.standardInput = FileHandle.nullDevice
    command.standardOutput = FileHandle.nullDevice
    command.standardError = FileHandle.nullDevice
    guard readPowerFlag(domain, "SleepDisabled") == true,
          readPowerFlag(domain, kAppleClamshellStateKey) == false else { return false }
    do {
        try command.run()
    } catch {
        log.error("Could not launch pmset displaysleepnow: \(error.localizedDescription)")
        return false
    }
    command.waitUntilExit()
    guard command.terminationReason == .exit, command.terminationStatus == 0 else {
        log.error("pmset displaysleepnow failed with status \(command.terminationStatus)")
        return false
    }
    log.info("pmset accepted the display sleep request")
    return true
}

private func presenceActions(
    files: PresenceFiles, domain: io_service_t, requestSleep: @escaping () -> Bool
) -> PresenceActions {
    PresenceActions(
        ownsOverride: { files.ownsOverride }, recordOwnership: files.recordOwnership,
        clearOwnership: files.clearOwnership, sleepDisabled: { readPowerFlag(domain, "SleepDisabled") },
        lidClosed: { readPowerFlag(domain, kAppleClamshellStateKey) },
        setSleepDisabled: { try setSleepDisabled($0, domain: domain) }, requestSleep: requestSleep,
        requestDisplaySleep: { requestDisplaySleep(domain: domain) }
    )
}

private final class DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let library: UnsafeMutableRawPointer
    private let getBrightness: Get
    private let setBrightness: Set

    init?() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let get = dlsym(library, "DisplayServicesGetBrightness"),
              let set = dlsym(library, "DisplayServicesSetBrightness") else {
            dlclose(library)
            return nil
        }
        self.library = library
        getBrightness = unsafeBitCast(get, to: Get.self)
        setBrightness = unsafeBitCast(set, to: Set.self)
    }

    deinit { dlclose(library) }

    func builtInPanel() -> BrightnessPanel? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success,
              let display = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else {
            return nil
        }
        return BrightnessPanel(
            read: { [self] in
                var level: Float = 0
                return getBrightness(display, &level) == 0 ? level : nil
            },
            write: { [self] level in
                setBrightness(display, level) == 0
            }
        )
    }
}

private final class LidWatcher {
    private static let clamshellStateChange: UInt32 = 0xE0034100

    private let powerDomain: io_service_t
    private let display: DisplayBrightness
    private let cycle: BrightnessCycle
    private let sleepDeadline: SleepDeadline
    private let files: PresenceFiles
    private let directory: URL
    private lazy var monitor = PhonePresence(hostname: "nb.local", bluetoothAddress: "A8:BB:56:2F:C7:CF") { [weak self] in
        self?.requestRefresh()
    }
    private var schedule = ControllerSchedule()
    private let policy = PresencePolicy()
    private var port: IONotificationPortRef?
    private var notification: io_object_t = IO_OBJECT_NULL
    private var timer: DispatchSourceTimer?
    private var previousLidState: Bool?
    private var previousDisplayAsleep: Bool?
    private var refreshPending = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var clockObserver: NSObjectProtocol?
    private var powerSource: CFRunLoopSource?
    private var directorySource: DispatchSourceFileSystemObject?
    private var directoryErrorLogged = false
    private var configFingerprint: [Data?] = []
    private static let pausedSensor = PhoneSensorSnapshot(status: .unknown, detail: "Monitoring paused", ageSeconds: nil)
    private var signalSources: [DispatchSourceSignal] = []
    private var lastStatus: PresenceStatus?
    private var lastStatusTime: TimeInterval = -.infinity

    init?(display: DisplayBrightness, cycle: BrightnessCycle, directory: URL) {
        powerDomain = openPowerDomain()
        guard powerDomain != IO_OBJECT_NULL else { return nil }
        self.directory = directory
        self.display = display
        self.cycle = cycle
        sleepDeadline = SleepDeadline(directory: directory)
        files = PresenceFiles(directory: directory)
    }

    deinit {
        timer?.cancel()
        directorySource?.cancel()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
        if notification != IO_OBJECT_NULL { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
        IOObjectRelease(powerDomain)
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.policy.didWake()
                self.pauseMonitoring()
                self.requestRefresh()
            },
        ]
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.schedule.extendBurst(now: ProcessInfo.processInfo.systemUptime)
                self?.requestRefresh()
            })
        }
        clockObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.requestRefresh() }
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<LidWatcher>.fromOpaque(context).takeUnretainedValue().requestRefresh()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            powerSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        } else {
            log.error("Could not register for battery and AC notifications.")
        }

        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in self?.stop() }
            signalSources.append(source)
            source.resume()
        }

        if let port = IONotificationPortCreate(kIOMainPortDefault) {
            self.port = port
            IONotificationPortSetDispatchQueue(port, .main)
            let result = IOServiceAddInterestNotification(
                port, powerDomain, kIOGeneralInterest,
                { context, _, message, _ in
                    guard message == LidWatcher.clamshellStateChange, let context else { return }
                    Unmanaged<LidWatcher>.fromOpaque(context).takeUnretainedValue().requestRefresh()
                },
                Unmanaged.passUnretained(self).toOpaque(), &notification
            )
            if result != KERN_SUCCESS { log.error("Lid notification registration failed: \(result)") }
        } else {
            log.error("Could not create lid notification port.")
        }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in self?.requestRefresh() }
        self.timer = timer
        timer.activate()
        refresh()
    }

    private func requestRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            self.refresh()
        }
    }

    private func readFingerprint() -> [Data?] {
        ControllerSchedule.fingerprint([files.enableFile, files.ownershipFile, sleepDeadline.file])
    }

    private func observeDirectory() {
        guard directorySource == nil else { return }
        let fd = open(directory.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else {
            reportDirectoryError()
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main
        )
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            if !source.data.intersection([.delete, .rename, .revoke]).isEmpty {
                source.cancel()
                self.directorySource = nil
                self.reportDirectoryError()
            }
            if self.readFingerprint() != self.configFingerprint { self.requestRefresh() }
        }
        directorySource = source
        source.activate()
    }

    private func reportDirectoryError() {
        guard !directoryErrorLogged else { return }
        directoryErrorLogged = true
        log.error("Could not watch the sleep settings directory.")
    }

    private func updateMonitoring() -> Bool {
        let enabled = files.enabled
        let owned = enabled && files.ownsOverride
        let disabled = enabled ? readFlag("SleepDisabled") : nil
        let deadline = enabled && !owned && disabled == true ? sleepDeadline.readDeadline() : nil
        return schedule.updateMonitoring(
            enabled: enabled, owned: owned, sleepDisabled: disabled, deadline: deadline, start: { [self] in monitor.start() },
            stop: { [self] in monitor.stop() }
        )
    }

    private func pauseMonitoring() {
        _ = schedule.updateMonitoring(
            enabled: false, owned: false, sleepDisabled: nil, deadline: nil, start: {},
            stop: { [self] in monitor.stop() }
        )
    }

    private func phoneSnapshot() -> PhonePresenceSnapshot {
        if schedule.monitoring { return monitor.snapshot() }
        return PhonePresenceSnapshot(wifi: Self.pausedSensor, bluetooth: Self.pausedSensor)
    }

    private func refresh() {
        observeDirectory()
        configFingerprint = readFingerprint()
        _ = updateMonitoring()
        var phone = phoneSnapshot()
        let battery = batteryPercentage()
        let acPower = onACPower()
        func phoneDecision() -> PresenceDecision {
            PresenceDecision.evaluate(
                wifiNearby: phone.wifi.status == .nearby, bluetoothNearby: phone.bluetooth.status == .nearby,
                battery: battery, onACPower: acPower ?? false
            )
        }
        let expiryCheckTime = Date()
        sleepDeadline.expireIfNeeded(
            sleepDisabled: { readFlag("SleepDisabled") },
            lidClosed: { !files.enabled && readFlag(kAppleClamshellStateKey) == true },
            requestSleep: requestSleep, now: expiryCheckTime,
            keepPrevention: {
                if updateMonitoring() { phone = phoneSnapshot() }
                guard files.enabled, phoneDecision() == .phoneNotNearby,
                      readFlag("SleepDisabled") == true else { return false }
                if !files.ownsOverride { try files.recordOwnership() }
                return true
            }
        )
        let lidClosed = readFlag(kAppleClamshellStateKey)
        var needsRetry = false
        do {
            needsRetry = try files.withLock {
                if updateMonitoring() { phone = phoneSnapshot() }
                defer { configFingerprint = readFingerprint() }
                let decision: PresenceDecision
                if !files.enabled {
                    decision = .paused
                } else if !files.ownsOverride && readFlag("SleepDisabled") == true {
                    decision = .manualOverride
                } else {
                    decision = phoneDecision()
                }
                let now = ProcessInfo.processInfo.systemUptime
                policy.update(decision, now: now, actions: presenceActions(
                    files: files, domain: powerDomain, requestSleep: requestSleep
                ))
                try writeStatus(PresenceStatus(
                    updatedAt: Date(), enabled: files.enabled, batteryPercent: battery, onACPower: acPower,
                    lidClosed: lidClosed, sleepDisabled: readFlag("SleepDisabled"),
                    wifi: phone.wifi, bluetooth: phone.bluetooth, reason: decision,
                    ownsOverride: files.ownsOverride, lastAction: policy.lastAction, lastError: policy.lastError
                ), now: now)
                return policy.lastError != nil
            } ?? true
        } catch {
            needsRetry = true
            log.error("Could not update phone-aware sleep: \(error.localizedDescription, privacy: .public)")
        }
        let sleepDisabled = readFlag("SleepDisabled")
        if let lidClosed, lidClosed != previousLidState {
            if previousLidState != nil { schedule.extendBurst(now: ProcessInfo.processInfo.systemUptime) }
            previousLidState = lidClosed
            log.info("Lid closed: \(lidClosed)")
        }
        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let now = ProcessInfo.processInfo.systemUptime
        if let previousDisplayAsleep, previousDisplayAsleep != displayAsleep { schedule.extendBurst(now: now) }
        previousDisplayAsleep = displayAsleep
        cycle.update(lidClosed: lidClosed, sleepDisabled: sleepDisabled) { display.builtInPanel() }
        let deadline = sleepDeadline.readDeadline()
        let delay = schedule.delay(
            now: now, wallTime: Date().timeIntervalSince1970, deadline: deadline,
            expiryCheckTime: expiryCheckTime.timeIntervalSince1970,
            lidClosed: lidClosed, displayAsleep: displayAsleep, sleepDisabled: sleepDisabled,
            restorePending: cycle.hasPendingRestore, needsRetry: needsRetry
        )
        let heartbeat = 60 - (now - lastStatusTime)
        timer?.schedule(deadline: .now() + (heartbeat > 0 ? min(delay, heartbeat) : delay))
    }

    private func writeStatus(_ status: PresenceStatus, now: TimeInterval) throws {
        guard status.needsWrite(previous: lastStatus, elapsed: now - lastStatusTime) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(status).write(to: files.status, options: .atomic)
        lastStatus = status
        lastStatusTime = now
    }

    private func stop() {
        pauseMonitoring()
        do {
            try files.withLock(waiting: true) {
                try PresencePolicy.release(presenceActions(files: files, domain: powerDomain, requestSleep: requestSleep))
            }
        } catch {
            log.error("Could not restore owned sleep override on exit: \(error.localizedDescription, privacy: .public)")
            exit(1)
        }
        exit(0)
    }

    private func readFlag(_ name: String) -> Bool? {
        readPowerFlag(powerDomain, name)
    }

    private func requestSleep() -> Bool {
        guard readFlag(kAppleClamshellStateKey) == true,
              readFlag("SleepDisabled") == false else { return false }
        let connection = IOPMFindPowerManagement(kIOMainPortDefault)
        guard connection != IO_OBJECT_NULL else {
            log.error("Could not connect to power management to request sleep.")
            return false
        }
        defer { IOServiceClose(connection) }

        let result = IOPMSleepSystem(connection)
        guard result == kIOReturnSuccess else {
            log.error("Could not request sleep with the lid closed. IOPMSleepSystem returned \(result).")
            return false
        }
        return true
    }
}

if let command = CommandLine.arguments.dropFirst().first,
   command == "--bluetooth-status" || command == "--bluetooth-check" {
    guard CommandLine.arguments.count == 2 else {
        fputs("Usage: lid-watcher \(command)\n", stderr)
        exit(64)
    }
    var result: BluetoothConnectionCheck.Result?
    let check = BluetoothConnectionCheck(mode: command == "--bluetooth-status" ? .readOnly : .attemptConnection) {
        result = $0
    }
    let port = Port()
    RunLoop.main.add(port, forMode: .default)
    check.start()
    withExtendedLifetime(check) {
        while result == nil {
            _ = RunLoop.main.run(mode: .default, before: .distantFuture)
        }
        if let result {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .sortedKeys
            do {
                print(String(decoding: try encoder.encode(result), as: UTF8.self))
            } catch {
                fputs("\(error.localizedDescription)\n", stderr)
                exit(74)
            }
        }
        exit(0)
    }
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--deadline-after",
   let duration = Int(CommandLine.arguments[2]), duration > 0 {
    print(Date().timeIntervalSince1970 + Double(duration))
    exit(0)
}
if CommandLine.arguments.count == 3 {
    let command = CommandLine.arguments[1]
    let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let files = PresenceFiles(directory: directory)
    umask(0o077)
    do {
        switch command {
        case "--status":
            print(try String(contentsOf: files.status, encoding: .utf8))
        case "--enable":
            try files.withLock(waiting: true) { try files.enable() }
        case "--disable":
            try files.withLock(waiting: true) {
                try files.disable()
                guard files.ownsOverride else { return }
                let domain = openPowerDomain()
                guard domain != IO_OBJECT_NULL else { throw POSIXError(.ENODEV) }
                defer { IOObjectRelease(domain) }
                try PresencePolicy.release(presenceActions(files: files, domain: domain, requestSleep: { false }))
            }
        default:
            fputs("Usage: lid-watcher --status|--enable|--disable DIRECTORY\n", stderr)
            exit(64)
        }
        exit(0)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(74)
    }
}
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: lid-watcher RESTORE_FILE\n", stderr)
    exit(64)
}
umask(0o077)
guard let display = DisplayBrightness() else {
    log.error("DisplayServices brightness functions are unavailable.")
    exit(69)
}

do {
    let restoreFile = URL(fileURLWithPath: CommandLine.arguments[1])
    let cycle = try BrightnessCycle(restoreFile: restoreFile)
    guard let watcher = LidWatcher(display: display, cycle: cycle, directory: restoreFile.deletingLastPathComponent()) else {
        log.error("IOPMrootDomain is unavailable.")
        exit(69)
    }
    watcher.start()
    RunLoop.main.add(Port(), forMode: .default)
    withExtendedLifetime(watcher) { RunLoop.main.run() }
} catch {
    log.error("Could not read saved brightness: \(error.localizedDescription, privacy: .public)")
    exit(74)
}
