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

final class PhonePresence: @unchecked Sendable {
    private enum Sensor: Hashable, CaseIterable {
        case wifi, bluetooth
    }

    private struct Observation {
        let status: PhoneSensorStatus
        let detail: String
        let at: ContinuousClock.Instant
    }

    typealias ProbeResult = (PhoneSensorStatus, String)

    struct Hardware {
        let observeBluetooth: (@escaping (CBManagerState) -> Void) -> AnyObject?
        let bluetoothAuthorization: () -> CBManagerAuthorization
        let bluetoothPoweredOn: () -> Bool
        let bluetoothNameRequest: () -> IOReturn?
        let probeWiFi: () -> ProbeResult
        var now: () -> ContinuousClock.Instant = { ContinuousClock.now }
    }

    private let hardware: Hardware
    private let lock = NSLock()
    private let queues: [Sensor: DispatchQueue] = [
        .wifi: DispatchQueue(label: "phone-presence.wifi", qos: .utility),
        .bluetooth: DispatchQueue(label: "phone-presence.bluetooth", qos: .utility),
    ]
    private var timers: [Sensor: DispatchSourceTimer] = [:]
    private var observations: [Sensor: Observation] = [:]
    private var generation = 0
    private var bluetoothState: CBManagerState = .unknown
    private var bluetoothEpoch = 0
    private var bluetoothObserver: AnyObject?

    convenience init(hostname: String, bluetoothAddress: String) {
        self.init(hardware: Hardware(
            observeBluetooth: { update in
                guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") is String else {
                    return nil
                }
                return BluetoothStateObserver(update: update)
            },
            bluetoothAuthorization: { CBManager.authorization },
            bluetoothPoweredOn: { IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON },
            bluetoothNameRequest: {
                IOBluetoothDevice(addressString: bluetoothAddress)?.remoteNameRequest(nil, withPageTimeout: 3200)
            },
            probeWiFi: { probeWiFi(hostname: hostname) }
        ))
    }

    init(hardware: Hardware) {
        self.hardware = hardware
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

    private func updateBluetoothState(_ state: CBManagerState, generation currentGeneration: Int) {
        lock.withLock {
            guard generation == currentGeneration, bluetoothState != state else { return }
            bluetoothState = state
            invalidateBluetooth()
            if state == .poweredOn {
                timers[.bluetooth]?.schedule(deadline: .now(), repeating: .seconds(10), leeway: .milliseconds(500))
            }
        }
    }

    private func invalidateBluetooth() {
        bluetoothEpoch += 1
        observations.removeValue(forKey: .bluetooth)
    }

    func stop() {
        let observer = lock.withLock {
            generation += 1
            for timer in timers.values { timer.cancel() }
            timers.removeAll()
            observations.removeAll()
            bluetoothState = .unknown
            invalidateBluetooth()
            let observer = bluetoothObserver
            bluetoothObserver = nil
            return observer
        }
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
        let now = hardware.now()
        lock.lock()
        defer { lock.unlock() }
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
            invalidateBluetooth()
            bluetooth = PhoneSensorSnapshot(status: .unknown, detail: issue, ageSeconds: nil)
        } else {
            bluetooth = read(.bluetooth)
        }
        return PhonePresenceSnapshot(wifi: read(.wifi), bluetooth: bluetooth)
    }

    private func probe(_ sensor: Sensor, generation currentGeneration: Int) {
        let started = hardware.now()
        if sensor == .wifi {
            let result = hardware.probeWiFi()
            lock.withLock {
                guard generation == currentGeneration else { return }
                observations[.wifi] = Observation(status: result.0, detail: result.1, at: started)
            }
            return
        }

        let epoch = lock.withLock { bluetoothEpoch }
        let dispatchIssue = bluetoothHardwareIssue()
        let canProbe = lock.withLock {
            guard generation == currentGeneration, bluetoothEpoch == epoch else { return false }
            guard bluetoothIssue(hardwareIssue: dispatchIssue) == nil else {
                invalidateBluetooth()
                return false
            }
            return true
        }
        guard canProbe else { return }
        let result = probeBluetooth(nameRequest: hardware.bluetoothNameRequest)
        let completionIssue = bluetoothHardwareIssue()
        lock.withLock {
            guard generation == currentGeneration, bluetoothEpoch == epoch else { return }
            guard bluetoothIssue(hardwareIssue: completionIssue) == nil else {
                invalidateBluetooth()
                return
            }
            observations[.bluetooth] = Observation(status: result.0, detail: result.1, at: started)
        }
    }
}

private func probeBluetooth(nameRequest: () -> IOReturn?) -> PhonePresence.ProbeResult {
    guard let result = nameRequest() else {
        return (.unknown, "Bluetooth address unavailable")
    }
    if result == kBluetoothHCIErrorPageTimeout || result == kBluetoothHCIErrorConnectionTimeout || result == kIOReturnTimeout {
        return (.absent, "Bluetooth name request timed out")
    }
    guard result == kIOReturnSuccess else {
        return (.unknown, "Bluetooth name request failed (\(result))")
    }
    return (.nearby, "Bluetooth remote name request completed")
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
