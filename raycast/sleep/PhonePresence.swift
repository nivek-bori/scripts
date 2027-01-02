import CoreBluetooth
import Darwin
import dnssd
import Foundation
import IOBluetooth
import SystemConfiguration

enum PhoneSensorStatus: String, Codable {
    case nearby, absent, unknown
}

struct PhoneSensorSnapshot: Codable {
    let status: PhoneSensorStatus
    let detail: String
    let ageSeconds: Double?
}

struct PhonePresenceSnapshot: Codable {
    let wifi: PhoneSensorSnapshot
    let bluetooth: PhoneSensorSnapshot
}

private final class BluetoothStateObserver: NSObject, CBCentralManagerDelegate {
    private let update: (CBManagerState) -> Void
    private var manager: CBCentralManager?

    init(update: @escaping (CBManagerState) -> Void) {
        self.update = update
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        update(central.state)
    }
}

enum BluetoothInquiryEvent {
    case found(String)
    case completed(IOReturn, aborted: Bool)
}

protocol BluetoothInquiry: AnyObject {
    func start() -> IOReturn
    func stop()
}

private final class ClassicBluetoothInquiry: NSObject, IOBluetoothDeviceInquiryDelegate, BluetoothInquiry {
    private let report: (BluetoothInquiry, BluetoothInquiryEvent) -> Void
    private var inquiry: IOBluetoothDeviceInquiry?

    init(report: @escaping (BluetoothInquiry, BluetoothInquiryEvent) -> Void) {
        self.report = report
        super.init()
        inquiry = IOBluetoothDeviceInquiry(delegate: self)
        inquiry?.updateNewDeviceNames = false
        inquiry?.inquiryLength = 4
    }

    func start() -> IOReturn {
        let status = inquiry?.start() ?? kIOReturnNoResources
        if status != kIOReturnSuccess { inquiry?.delegate = nil }
        return status
    }

    func stop() {
        inquiry?.delegate = nil
        _ = inquiry?.stop()
    }

    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        guard let address = device?.addressString else { return }
        deliver(.found(address), from: sender)
    }

    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        deliver(.completed(error, aborted: aborted), from: sender)
    }

    private func deliver(_ event: BluetoothInquiryEvent, from sender: IOBluetoothDeviceInquiry?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let sender, self.inquiry === sender else { return }
            if case .completed = event { sender.delegate = nil }
            self.report(self, event)
        }
    }
}

final class PhonePresence: @unchecked Sendable {
    private enum Sensor: Hashable, CaseIterable {
        case wifi, bluetooth
    }

    private struct Observation {
        let status: PhoneSensorStatus
        let detail: String
        let at: ContinuousClock.Instant
    }

    private struct PendingInquiry {
        let inquiry: BluetoothInquiry
        let generation: Int
        let epoch: Int
        let deadline: DispatchTime
        let watchdog: DispatchWorkItem
    }

    typealias ProbeResult = (PhoneSensorStatus, String)

    struct Hardware {
        let observeBluetooth: (@escaping (CBManagerState) -> Void) -> AnyObject?
        let bluetoothAuthorization: () -> CBManagerAuthorization
        let bluetoothPoweredOn: () -> Bool
        let bluetoothConnected: () -> Bool
        let makeBluetoothInquiry: (@escaping (BluetoothInquiry, BluetoothInquiryEvent) -> Void) -> BluetoothInquiry
        let probeWiFi: () -> ProbeResult
        var now: () -> ContinuousClock.Instant = { ContinuousClock.now }
        var inquiryTimeout: DispatchTimeInterval = .seconds(6)
    }

    private let onChange: () -> Void
    private let hardware: Hardware
    private let bluetoothAddress: String
    private let lock = NSLock()
    private let queues: [Sensor: DispatchQueue] = [
        .wifi: DispatchQueue(label: "phone-presence.wifi", qos: .utility),
        .bluetooth: .main,
    ]
    private var timers: [Sensor: DispatchSourceTimer] = [:]
    private var observations: [Sensor: Observation] = [:]
    private var generation = 0
    private var bluetoothState: CBManagerState = .unknown
    private var bluetoothEpoch = 0
    private var bluetoothObserver: AnyObject?
    private var pendingInquiry: PendingInquiry?

    convenience init(hostname: String, bluetoothAddress: String, onChange: @escaping () -> Void = {}) {
        self.init(bluetoothAddress: bluetoothAddress, hardware: Hardware(
            observeBluetooth: { update in
                guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") is String else {
                    return nil
                }
                return BluetoothStateObserver(update: update)
            },
            bluetoothAuthorization: { CBManager.authorization },
            bluetoothPoweredOn: { IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON },
            bluetoothConnected: {
                IOBluetoothDevice(addressString: Self.normalizedAddress(bluetoothAddress))?.isConnected() == true
            },
            makeBluetoothInquiry: { ClassicBluetoothInquiry(report: $0) },
            probeWiFi: { probeWiFi(hostname: hostname) }
        ), onChange: onChange)
    }

    init(bluetoothAddress: String, hardware: Hardware, onChange: @escaping () -> Void = {}) {
        self.onChange = onChange
        self.bluetoothAddress = Self.normalizedAddress(bluetoothAddress)
        self.hardware = hardware
    }

    private static func normalizedAddress(_ address: String) -> String {
        address.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    deinit { stop() }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timers.isEmpty else { return }
        let currentGeneration = generation
        DispatchQueue.main.async { [weak self] in self?.startBluetoothObserver(generation: currentGeneration) }
        for sensor in Sensor.allCases {
            let timer = DispatchSource.makeTimerSource(queue: queues[sensor])
            if sensor == .wifi {
                timer.schedule(deadline: .now(), repeating: .seconds(10), leeway: .milliseconds(500))
            }
            timer.setEventHandler { [weak self] in
                self?.probe(sensor, generation: currentGeneration)
            }
            timers[sensor] = timer
            timer.activate()
        }
    }

    private func startBluetoothObserver(generation currentGeneration: Int) {
        guard lock.withLock({ generation == currentGeneration && !timers.isEmpty }) else { return }
        let observer = hardware.observeBluetooth { [weak self] state in
            self?.updateBluetoothState(state, generation: currentGeneration)
        }
        lock.withLock {
            guard generation == currentGeneration else { return }
            bluetoothObserver = observer
        }
    }

    private func isRunning(generation currentGeneration: Int) -> Bool {
        lock.withLock { generation == currentGeneration && !timers.isEmpty }
    }

    private func notifyChange(generation currentGeneration: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning(generation: currentGeneration) else { return }
            self.onChange()
        }
    }

    private func updateBluetoothState(_ state: CBManagerState, generation currentGeneration: Int) {
        let (changed, canceled) = lock.withLock { () -> (Bool, PendingInquiry?) in
            guard generation == currentGeneration, bluetoothState != state else { return (false, nil) }
            bluetoothState = state
            let canceled = invalidateBluetooth()
            if state == .poweredOn {
                timers[.bluetooth]?.schedule(deadline: .now(), repeating: .seconds(10), leeway: .milliseconds(500))
            }
            return (true, canceled)
        }
        cancelInquiry(canceled)
        if changed { notifyChange(generation: currentGeneration) }
    }

    private func invalidateBluetooth() -> PendingInquiry? {
        bluetoothEpoch += 1
        observations.removeValue(forKey: .bluetooth)
        let canceled = pendingInquiry
        pendingInquiry = nil
        return canceled
    }

    private func cancelInquiry(_ pending: PendingInquiry?) {
        guard let pending else { return }
        pending.watchdog.cancel()
        if Thread.isMainThread {
            pending.inquiry.stop()
        } else {
            DispatchQueue.main.async { pending.inquiry.stop() }
        }
    }

    func stop() {
        let (observer, canceled) = lock.withLock {
            generation += 1
            for timer in timers.values { timer.cancel() }
            timers.removeAll()
            observations.removeAll()
            bluetoothState = .unknown
            let canceled = invalidateBluetooth()
            let observer = bluetoothObserver
            bluetoothObserver = nil
            return (observer, canceled)
        }
        cancelInquiry(canceled)
        withExtendedLifetime(observer) {}
    }

    private func bluetoothHardwareIssue() -> String? {
        switch hardware.bluetoothAuthorization() {
        case .allowedAlways: break
        case .notDetermined: return "Bluetooth permission has not been granted"
        case .denied: return "Bluetooth permission denied"
        case .restricted: return "Bluetooth permission restricted"
        @unknown default: return "Bluetooth authorization unavailable"
        }
        return hardware.bluetoothPoweredOn() ? nil : "Bluetooth radio unavailable (host controller off or missing)"
    }

    private func bluetoothIssue(hardwareIssue: String?) -> String? {
        switch bluetoothState {
        case .poweredOn: return hardwareIssue
        case .poweredOff: return "Bluetooth radio powered off"
        case .resetting: return "Bluetooth is resetting"
        case .unauthorized: return hardwareIssue ?? "Bluetooth unauthorized"
        default: return hardwareIssue ?? "Bluetooth state unavailable"
        }
    }

    func snapshot() -> PhonePresenceSnapshot {
        let epoch = lock.withLock { bluetoothEpoch }
        let hardwareIssue = bluetoothHardwareIssue()
        let connected = hardwareIssue == nil && hardware.bluetoothConnected()
        let now = hardware.now()
        var canceled: PendingInquiry?
        lock.lock()
        defer {
            lock.unlock()
            cancelInquiry(canceled)
        }
        func read(_ sensor: Sensor) -> PhoneSensorSnapshot {
            guard let observation = observations[sensor] else {
                return PhoneSensorSnapshot(status: .unknown, detail: "No completed probe", ageSeconds: nil)
            }
            let age = observation.at.duration(to: now).components
            let seconds = Double(age.seconds) + Double(age.attoseconds) / 1e18
            if seconds > 30 {
                return PhoneSensorSnapshot(status: .unknown, detail: "Probe result expired", ageSeconds: seconds)
            }
            return PhoneSensorSnapshot(status: observation.status, detail: observation.detail, ageSeconds: seconds)
        }
        let bluetooth: PhoneSensorSnapshot
        if epoch != bluetoothEpoch {
            let issue = bluetoothIssue(hardwareIssue: nil) ?? "Bluetooth availability changed"
            bluetooth = PhoneSensorSnapshot(status: .unknown, detail: issue, ageSeconds: nil)
        } else if let issue = bluetoothIssue(hardwareIssue: hardwareIssue) {
            canceled = invalidateBluetooth()
            bluetooth = PhoneSensorSnapshot(status: .unknown, detail: issue, ageSeconds: nil)
        } else if connected {
            canceled = invalidateBluetooth()
            bluetooth = PhoneSensorSnapshot(status: .nearby, detail: "Bluetooth connection active", ageSeconds: 0)
        } else {
            bluetooth = read(.bluetooth)
        }
        return PhonePresenceSnapshot(wifi: read(.wifi), bluetooth: bluetooth)
    }

    private func probe(_ sensor: Sensor, generation currentGeneration: Int) {
        guard isRunning(generation: currentGeneration) else { return }
        let started = hardware.now()
        if sensor == .wifi {
            let result = hardware.probeWiFi()
            let accepted = lock.withLock {
                guard generation == currentGeneration else { return false }
                observations[.wifi] = Observation(status: result.0, detail: result.1, at: started)
                return true
            }
            if accepted { notifyChange(generation: currentGeneration) }
            return
        }

        startInquiry(generation: currentGeneration)
    }

    private func startInquiry(generation currentGeneration: Int) {
        let sampledEpoch = lock.withLock { bluetoothEpoch }
        let hardwareIssue = bluetoothHardwareIssue()
        let connected = hardwareIssue == nil && hardware.bluetoothConnected()
        let (epoch, canceled) = lock.withLock { () -> (Int?, PendingInquiry?) in
            guard generation == currentGeneration, bluetoothEpoch == sampledEpoch else { return (nil, nil) }
            guard bluetoothIssue(hardwareIssue: hardwareIssue) == nil, !connected else {
                return (nil, invalidateBluetooth())
            }
            return (pendingInquiry == nil ? bluetoothEpoch : nil, nil)
        }
        cancelInquiry(canceled)
        guard let epoch else { return }

        let inquiry = hardware.makeBluetoothInquiry { [weak self] sender, event in
            self?.handleInquiry(sender, event: event)
        }
        let deadline = DispatchTime.now() + hardware.inquiryTimeout
        let watchdog = DispatchWorkItem { [weak self, weak inquiry] in
            guard let inquiry else { return }
            self?.finishInquiry(inquiry, result: (.unknown, "Bluetooth inquiry timed out"), stop: true)
        }
        let installed = lock.withLock {
            guard generation == currentGeneration, bluetoothEpoch == epoch else { return false }
            pendingInquiry = PendingInquiry(inquiry: inquiry, generation: currentGeneration,
                                           epoch: epoch, deadline: deadline, watchdog: watchdog)
            return true
        }
        guard installed else { return }
        DispatchQueue.main.asyncAfter(deadline: deadline, execute: watchdog)
        let status = inquiry.start()
        if status != kIOReturnSuccess {
            finishInquiry(inquiry, result: (.unknown, "Bluetooth inquiry could not start (\(status))"), stop: false)
        }
    }

    private func handleInquiry(_ sender: BluetoothInquiry, event: BluetoothInquiryEvent) {
        switch event {
        case .found(let address):
            guard Self.normalizedAddress(address) == bluetoothAddress else { return }
            finishInquiry(sender, result: (.nearby, "Bluetooth inquiry discovered the phone"), stop: true)
        case .completed(let error, let aborted):
            let detail: String
            if aborted {
                detail = "Bluetooth inquiry aborted"
            } else if error != kIOReturnSuccess {
                detail = "Bluetooth inquiry failed (\(error))"
            } else {
                detail = "Bluetooth inquiry did not discover the phone"
            }
            finishInquiry(sender, result: (.unknown, detail), stop: false)
        }
    }

    private func finishInquiry(_ sender: BluetoothInquiry, result: ProbeResult, stop: Bool) {
        guard lock.withLock({ pendingInquiry?.inquiry === sender }) else { return }
        let hardwareIssue = bluetoothHardwareIssue()
        let observedAt = hardware.now()
        let finished = lock.withLock { () -> PendingInquiry? in
            guard let pending = pendingInquiry, pending.inquiry === sender,
                  generation == pending.generation, bluetoothEpoch == pending.epoch else { return nil }
            guard bluetoothIssue(hardwareIssue: hardwareIssue) == nil else { return invalidateBluetooth() }
            pendingInquiry = nil
            let outcome = DispatchTime.now() >= pending.deadline
                ? (PhoneSensorStatus.unknown, "Bluetooth inquiry timed out")
                : result
            observations[.bluetooth] = Observation(status: outcome.0, detail: outcome.1, at: observedAt)
            return pending
        }
        guard let finished else { return }
        if stop || hardwareIssue != nil {
            cancelInquiry(finished)
        } else {
            finished.watchdog.cancel()
        }
        notifyChange(generation: finished.generation)
    }
}

private struct WiFiIPv4 {
    let name: String
    let index: UInt32
    let address: in_addr_t
    let netmask: in_addr_t
}

private func activeWiFiIPv4() -> [WiFiIPv4] {
    let wifiNames = Set((SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []).compactMap { interface -> String? in
        guard SCNetworkInterfaceGetInterfaceType(interface) == kSCNetworkInterfaceTypeIEEE80211 else { return nil }
        return SCNetworkInterfaceGetBSDName(interface) as String?
    })
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let interfaces else { return [] }
    defer { freeifaddrs(interfaces) }

    var addresses: [WiFiIPv4] = []
    var current: UnsafeMutablePointer<ifaddrs>? = interfaces
    while let node = current {
        let interface = node.pointee
        current = interface.ifa_next
        guard let address = interface.ifa_addr, address.pointee.sa_family == AF_INET,
              let netmask = interface.ifa_netmask,
              interface.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING) else { continue }
        let name = String(cString: interface.ifa_name)
        guard wifiNames.contains(name) else { continue }
        let index = if_nametoindex(name)
        guard index != 0 else { continue }
        let ip = ipv4Address(address).sin_addr.s_addr
        var mask: in_addr_t = 0
        let maskSize = max(0, min(4, Int(netmask.pointee.sa_len) - 4))
        withUnsafeMutableBytes(of: &mask) { bytes in
            bytes.copyBytes(from: UnsafeRawBufferPointer(start: UnsafeRawPointer(netmask).advanced(by: 4), count: maskSize))
        }
        let hostIP = UInt32(bigEndian: ip)
        guard mask != 0, hostIP != 0 else { continue }
        addresses.append(WiFiIPv4(name: name, index: index, address: ip, netmask: mask))
    }
    return addresses
}

private func ipv4Address(_ address: UnsafePointer<sockaddr>) -> sockaddr_in {
    address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
}

private final class WiFiResolution {
    var addresses: [sockaddr_in] = []
    var error = kDNSServiceErr_NoError
    var moreComing = true
}

private func probeWiFi(hostname: String) -> (PhoneSensorStatus, String) {
    let interfaces = activeWiFiIPv4()
    guard let interface = interfaces.first else {
        return (.unknown, "Active Wi-Fi IPv4 interface unavailable")
    }

    let result = WiFiResolution()
    var service: DNSServiceRef?
    let startError = DNSServiceGetAddrInfo(
        &service, DNSServiceFlags(kDNSServiceFlagsForceMulticast), interface.index,
        DNSServiceProtocol(kDNSServiceProtocol_IPv4), hostname,
        { _, flags, _, error, _, address, _, context in
            guard let context else { return }
            let result = Unmanaged<WiFiResolution>.fromOpaque(context).takeUnretainedValue()
            result.moreComing = flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) != 0
            if error != kDNSServiceErr_NoError {
                result.error = Int(error)
            } else if let address, address.pointee.sa_family == AF_INET,
                      flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 {
                result.addresses.append(ipv4Address(address))
            }
        },
        Unmanaged.passUnretained(result).toOpaque()
    )
    guard startError == kDNSServiceErr_NoError, let service else {
        return (.unknown, "Wi-Fi hostname lookup failed (\(startError))")
    }
    defer { DNSServiceRefDeallocate(service) }

    var descriptor = pollfd(fd: DNSServiceRefSockFD(service), events: Int16(POLLIN), revents: 0)
    guard descriptor.fd >= 0 else { return (.unknown, "Wi-Fi hostname lookup socket unavailable") }
    let deadline = ContinuousClock.now + .seconds(2)
    while result.moreComing && ContinuousClock.now < deadline {
        let remaining = ContinuousClock.now.duration(to: deadline).components
        let milliseconds = remaining.seconds * 1000 + remaining.attoseconds / 1_000_000_000_000_000
        let ready = poll(&descriptor, 1, Int32(max(0, milliseconds)))
        if ready == 0 { break }
        if ready < 0 && errno == EINTR { continue }
        guard ready > 0, descriptor.revents & Int16(POLLIN) != 0 else {
            return (.unknown, "Wi-Fi hostname lookup interrupted")
        }
        let error = DNSServiceProcessResult(service)
        guard error == kDNSServiceErr_NoError else {
            return (.unknown, "Wi-Fi hostname lookup failed (\(error))")
        }
    }
    if result.error != kDNSServiceErr_NoError {
        if result.error == kDNSServiceErr_NoSuchRecord || result.error == kDNSServiceErr_Timeout {
            return (.absent, "Wi-Fi hostname did not resolve on \(interface.name)")
        }
        return (.unknown, "Wi-Fi hostname lookup failed (\(result.error))")
    }

    let target = result.addresses.first { candidate in
        let target = candidate.sin_addr.s_addr
        return interfaces.contains {
            $0.index == interface.index && target != $0.address &&
            target & $0.netmask == $0.address & $0.netmask
        }
    }
    guard let target else {
        return (.absent, "No on-link Wi-Fi address for \(hostname) on \(interface.name)")
    }
    return probeWiFiTCP(target, interface: interface)
}

private func probeWiFiTCP(_ target: sockaddr_in, interface: WiFiIPv4) -> (PhoneSensorStatus, String) {
    let route = withUnsafePointer(to: target) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            SCNetworkReachabilityCreateWithAddress(nil, $0)
        }
    }
    var flags: SCNetworkReachabilityFlags = []
    guard let route, SCNetworkReachabilityGetFlags(route, &flags) else {
        return (.unknown, "Wi-Fi route unavailable for TCP probe")
    }
    guard flags.contains(.isDirect) else {
        return (.absent, "Phone address does not have a direct local route")
    }
    let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    guard fd >= 0 else { return (.unknown, "Wi-Fi probe socket unavailable (\(errno))") }
    defer { close(fd) }
    var index = interface.index
    guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) == 0,
          fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
        return (.unknown, "Wi-Fi probe could not bind to \(interface.name) (\(errno))")
    }
    var endpoint = target
    endpoint.sin_port = UInt16(62078).bigEndian
    let connected = withUnsafePointer(to: &endpoint) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    var error = connected == 0 ? 0 : errno
    if error == EINPROGRESS {
        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&descriptor, 1, 2000)
        if ready == 0 {
            return (.absent, "Wi-Fi TCP/62078 timed out on \(interface.name)")
        }
        guard ready > 0 else { return (.unknown, "Wi-Fi TCP probe interrupted (\(errno))") }
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else {
            return (.unknown, "Wi-Fi TCP probe failed (\(errno))")
        }
    }
    switch error {
    case 0: return (.nearby, "Wi-Fi TCP/62078 answered on \(interface.name)")
    case ECONNREFUSED, ETIMEDOUT, EHOSTDOWN, EHOSTUNREACH:
        return (.absent, "Wi-Fi TCP/62078 unreachable on \(interface.name) (\(error))")
    default:
        return (.unknown, "Wi-Fi TCP probe failed on \(interface.name) (\(error))")
    }
}
