import CoreBluetooth
import Foundation
import IOBluetooth

private final class NameRequest {
    let started = DispatchSemaphore(value: 0)
    let finish = DispatchSemaphore(value: 0)
    let result: IOReturn

    init(_ result: IOReturn = kIOReturnSuccess) {
        self.result = result
    }

    func run() -> IOReturn {
        started.signal()
        precondition(finish.wait(timeout: .now() + 5) == .success, "Probe did not get released")
        return result
    }

    func waitForStart() {
        precondition(started.wait(timeout: .now() + 5) == .success, "Probe did not start")
    }
}

private final class FakeHardware {
    private let lock = NSLock()
    private var authorization: CBManagerAuthorization = .allowedAlways
    private var hostOn = true
    private var now = ContinuousClock.now
    private var requests: [NameRequest] = []
    private(set) var observers: [(CBManagerState) -> Void] = []

    var hardware: PhonePresence.Hardware {
        PhonePresence.Hardware(
            observeBluetooth: { self.observers.append($0); return NSObject() },
            bluetoothAuthorization: { self.lock.withLock { self.authorization } },
            bluetoothPoweredOn: { self.lock.withLock { self.hostOn } },
            bluetoothNameRequest: {
                let request = self.lock.withLock { self.requests.removeFirst() }
                return request.run()
            },
            probeWiFi: { (.nearby, "Wi-Fi responded") },
            now: { self.lock.withLock { self.now } }
        )
    }

    func enqueue(_ result: IOReturn = kIOReturnSuccess) -> NameRequest {
        let request = NameRequest(result)
        lock.withLock { requests.append(request) }
        return request
    }

    func authorize(_ value: CBManagerAuthorization) {
        lock.withLock { authorization = value }
    }

    func powerHost(_ on: Bool) {
        lock.withLock { hostOn = on }
    }

    func ageResults() {
        lock.withLock { now += .seconds(31) }
    }
}

private func waitFor(_ condition: () -> Bool, file: StaticString = #file, line: UInt = #line) {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        precondition(ContinuousClock.now < deadline, "Timed out waiting for condition", file: file, line: line)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
}

@main struct PhonePresenceTests {
    static func main() {
        stateAndExpiry()
        interruptedRequest(restart: false)
        interruptedRequest(restart: true)
        unavailableAtCompletion()
        result(IOReturn(kBluetoothHCIErrorPageTimeout), status: .absent, detail: "timed out")
        result(kIOReturnError, status: .unknown, detail: "failed")
        print("Phone presence tests passed")
    }

    private static func stateAndExpiry() {
        let fake = FakeHardware()
        let monitor = PhonePresence(hardware: fake.hardware)
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        let state = fake.observers[0]
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        let first = fake.enqueue()
        state(.poweredOn)
        first.waitForStart()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        first.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }
        waitFor { monitor.snapshot().wifi.status == .nearby }

        state(.poweredOff)
        let off = monitor.snapshot()
        precondition(off.bluetooth.status == .unknown && off.bluetooth.detail.contains("powered off"))
        precondition(off.wifi.status == .nearby)

        let second = fake.enqueue()
        state(.poweredOn)
        second.waitForStart()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        second.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }

        fake.authorize(.denied)
        let denied = monitor.snapshot().bluetooth
        precondition(denied.status == .unknown && denied.detail.contains("permission denied"))
        state(.unauthorized)
        fake.authorize(.allowedAlways)
        precondition(monitor.snapshot().bluetooth.detail.contains("unauthorized"))
        state(.resetting)
        precondition(monitor.snapshot().bluetooth.detail.contains("resetting"))

        let third = fake.enqueue()
        state(.poweredOn)
        third.waitForStart()
        third.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }

        fake.powerHost(false)
        let hostOff = monitor.snapshot().bluetooth
        precondition(hostOff.status == .unknown && hostOff.detail.contains("host controller"))
        fake.powerHost(true)
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        state(.poweredOff)
        let fourth = fake.enqueue()
        state(.poweredOn)
        fourth.waitForStart()
        fourth.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }
        fake.ageResults()
        let stale = monitor.snapshot().bluetooth
        precondition(stale.status == .unknown && stale.detail.contains("expired"))
    }

    private static func interruptedRequest(restart: Bool) {
        let fake = FakeHardware()
        let monitor = PhonePresence(hardware: fake.hardware)
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }

        let oldState = fake.observers[0]
        let old = fake.enqueue()
        oldState(.poweredOn)
        old.waitForStart()
        oldState(.poweredOff)
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        let fresh = fake.enqueue()
        if restart {
            monitor.stop()
            monitor.start()
            waitFor { fake.observers.count == 2 }
            oldState(.poweredOn)
            precondition(monitor.snapshot().bluetooth.detail.contains("state unavailable"))
            fake.observers[1](.poweredOn)
        } else {
            oldState(.poweredOn)
        }
        old.finish.signal()
        fresh.waitForStart()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        fresh.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }
        if restart {
            oldState(.poweredOff)
            precondition(monitor.snapshot().bluetooth.status == .nearby)
        }
    }

    private static func unavailableAtCompletion() {
        let fake = FakeHardware()
        let monitor = PhonePresence(hardware: fake.hardware)
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        let state = fake.observers[0]

        let old = fake.enqueue()
        state(.poweredOn)
        old.waitForStart()
        fake.powerHost(false)
        old.finish.signal()
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        state(.poweredOff)
        let fresh = fake.enqueue()
        fake.powerHost(true)
        state(.poweredOn)
        fresh.waitForStart()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        fresh.finish.signal()
        waitFor { monitor.snapshot().bluetooth.status == .nearby }
    }

    private static func result(_ code: IOReturn, status: PhoneSensorStatus, detail: String) {
        let fake = FakeHardware()
        let monitor = PhonePresence(hardware: fake.hardware)
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        let request = fake.enqueue(code)
        fake.observers[0](.poweredOn)
        request.waitForStart()
        request.finish.signal()
        waitFor { monitor.snapshot().bluetooth.detail.contains(detail) }
        precondition(monitor.snapshot().bluetooth.status == status)
    }
}
