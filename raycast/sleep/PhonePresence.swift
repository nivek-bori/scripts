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

private final class BluetoothPermissionDelegate: NSObject, CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {}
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

    private let hostname: String
    private let bluetoothAddress: String
    private let lock = NSLock()
    private let queues: [Sensor: DispatchQueue] = [
        .wifi: DispatchQueue(label: "phone-presence.wifi", qos: .utility),
        .bluetooth: DispatchQueue(label: "phone-presence.bluetooth", qos: .utility),
    ]
    private var timers: [Sensor: DispatchSourceTimer] = [:]
    private var observations: [Sensor: Observation] = [:]
    private var generation = 0
    private let permissionDelegate = BluetoothPermissionDelegate()
    private var permissionManager: CBCentralManager?
    private var askedForPermission = false

    init(hostname: String, bluetoothAddress: String) {
        self.hostname = hostname
        self.bluetoothAddress = bluetoothAddress
    }

    deinit { stop() }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timers.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.requestBluetoothPermission() }
        let currentGeneration = generation
        for sensor in Sensor.allCases {
            let timer = DispatchSource.makeTimerSource(queue: queues[sensor])
            timer.schedule(deadline: .now(), repeating: .seconds(10), leeway: .milliseconds(500))
            timer.setEventHandler { [weak self] in
                self?.probe(sensor, generation: currentGeneration)
            }
            timers[sensor] = timer
            timer.activate()
        }
    }

    private func requestBluetoothPermission() {
        lock.lock()
        let running = !timers.isEmpty
        lock.unlock()
        guard running, !askedForPermission,
              Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") is String,
              CBManager.authorization == .notDetermined else { return }
        askedForPermission = true
        permissionManager = CBCentralManager(delegate: permissionDelegate, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        observations.removeAll()
    }

    func snapshot() -> PhonePresenceSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = ContinuousClock.now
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
        return PhonePresenceSnapshot(wifi: read(.wifi), bluetooth: read(.bluetooth))
    }

    private func probe(_ sensor: Sensor, generation currentGeneration: Int) {
        let started = ContinuousClock.now
        let result: (PhoneSensorStatus, String)
        switch sensor {
        case .wifi: result = probeWiFi(hostname: hostname)
        case .bluetooth: result = probeBluetooth(address: bluetoothAddress)
        }
        lock.lock()
        defer { lock.unlock() }
        guard generation == currentGeneration else { return }
        observations[sensor] = Observation(status: result.0, detail: result.1, at: started)
    }
}

private func probeBluetooth(address: String) -> (PhoneSensorStatus, String) {
    switch CBManager.authorization {
    case .allowedAlways: break
    case .notDetermined: return (.unknown, "Bluetooth permission has not been granted")
    case .denied: return (.unknown, "Bluetooth permission denied")
    case .restricted: return (.unknown, "Bluetooth permission restricted")
    @unknown default: return (.unknown, "Bluetooth authorization unavailable")
    }
    guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else {
        return (.unknown, "Bluetooth radio unavailable")
    }
    guard let device = IOBluetoothDevice(addressString: address) else {
        return (.unknown, "Bluetooth address unavailable")
    }
    let previous: Date? = device.lastNameUpdate
    let started = Date()
    let result = device.remoteNameRequest(nil, withPageTimeout: 3200)
    if result == kBluetoothHCIErrorPageTimeout || result == kBluetoothHCIErrorConnectionTimeout || result == kIOReturnTimeout {
        return (.absent, "Bluetooth name request timed out")
    }
    guard result == kIOReturnSuccess else {
        return (.unknown, "Bluetooth name request failed (\(result))")
    }
    guard let updated = device.lastNameUpdate,
          updated != previous, updated >= started.addingTimeInterval(-1),
          updated <= Date().addingTimeInterval(1) else {
        return (.unknown, "Bluetooth name timestamp did not refresh")
    }
    return (.nearby, "Fresh Bluetooth name reply")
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
