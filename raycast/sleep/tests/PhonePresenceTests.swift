import CoreBluetooth
import Foundation
import IOBluetooth

private let targetAddress = "A8:BB:56:2F:C7:CF"

private final class FakeInquiry: BluetoothInquiry {
    private let report: (BluetoothInquiry, BluetoothInquiryEvent) -> Void
    private let startResult: IOReturn
    private(set) var starts = 0
    private(set) var stops = 0

    init(startResult: IOReturn = kIOReturnSuccess,
         report: @escaping (BluetoothInquiry, BluetoothInquiryEvent) -> Void = { _, _ in }) {
        self.startResult = startResult
        self.report = report
    }

    func start() -> IOReturn {
        starts += 1
        return startResult
    }

    func stop() {
        stops += 1
        emit(.completed(kIOReturnSuccess, aborted: true))
    }

    func emit(_ event: BluetoothInquiryEvent, from sender: FakeInquiry? = nil) {
        report(sender ?? self, event)
    }
}

private final class FakeHardware {
    var authorization: CBManagerAuthorization = .allowedAlways
    var hostOn = true
    var connected = false
    var onConnectionRead: (() -> Void)?
    var startResult: IOReturn = kIOReturnSuccess
    private let clockLock = NSLock()
    private var clock = ContinuousClock.now
    private(set) var observers: [(CBManagerState) -> Void] = []
    private(set) var inquiries: [FakeInquiry] = []

    func monitor(timeout: DispatchTimeInterval = .seconds(6), onChange: @escaping () -> Void = {}) -> PhonePresence {
        PhonePresence(bluetoothAddress: targetAddress, hardware: .init(
            observeBluetooth: { self.observers.append($0); return NSObject() },
            bluetoothAuthorization: { self.authorization },
            bluetoothPoweredOn: { self.hostOn },
            bluetoothConnected: {
                self.onConnectionRead?()
                return self.connected
            },
            makeBluetoothInquiry: { report in
                let inquiry = FakeInquiry(startResult: self.startResult, report: report)
                self.inquiries.append(inquiry)
                return inquiry
            },
            probeWiFi: { (.nearby, "Wi-Fi responded") },
            now: { self.clockLock.withLock { self.clock } },
            inquiryTimeout: timeout
        ), onChange: onChange)
    }

    func advanceClock() {
        clockLock.withLock { clock += .seconds(31) }
    }

    func poweredOn() -> FakeInquiry {
        let existing = inquiries.count
        observers.last?(.poweredOn)
        waitFor { self.inquiries.count > existing }
        let inquiry = inquiries[existing]
        precondition(inquiry.starts == 1)
        return inquiry
    }
}

private func waitFor(_ condition: () -> Bool, timeout: Double = 3, file: StaticString = #file, line: UInt = #line) {
    let deadline = ContinuousClock.now + .seconds(timeout)
    while !condition() {
        precondition(ContinuousClock.now < deadline, "Timed out waiting for condition", file: file, line: line)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
}

@main struct PhonePresenceTests {
    static func main() {
        changeNotifications()
        callbackIdentityAndCompletion()
        watchdog()
        radioTransitions()
        liveConnection()
        unsuccessfulRefresh()
        print("Phone presence tests passed")
    }

    private static func changeNotifications() {
        let fake = FakeHardware()
        var calls = 0
        var monitor: PhonePresence!
        monitor = fake.monitor {
            precondition(Thread.isMainThread)
            _ = monitor.snapshot()
            calls += 1
        }
        defer {
            monitor.stop()
            monitor = nil
        }

        monitor.start()
        waitFor { fake.observers.count == 1 && calls == 1 }
        _ = monitor.snapshot()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        precondition(calls == 1)

        let oldObserver = fake.observers[0]
        oldObserver(.poweredOff)
        monitor.stop()
        monitor.start()
        waitFor { fake.observers.count == 2 && calls == 2 }
        oldObserver(.poweredOn)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        precondition(calls == 2 && fake.inquiries.isEmpty)

        let inquiry = fake.poweredOn()
        waitFor { calls == 3 }
        fake.observers[1](.poweredOn)
        inquiry.emit(.found(targetAddress))
        waitFor { calls == 4 }
        inquiry.emit(.completed(kIOReturnSuccess, aborted: false))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        precondition(calls == 4)
    }

    private static func callbackIdentityAndCompletion() {
        let fake = FakeHardware()
        let monitor = fake.monitor()
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        precondition(monitor.snapshot().bluetooth.status == .unknown && fake.inquiries.isEmpty)

        let unmatched = fake.poweredOn()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        unmatched.emit(.found("A8:BB:56:2F:C7:CE"))
        unmatched.emit(.found(targetAddress), from: FakeInquiry())
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        unmatched.emit(.completed(kIOReturnSuccess, aborted: false))
        precondition(monitor.snapshot().bluetooth.detail.contains("did not discover"))
        unmatched.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        fake.observers[0](.resetting)
        let matched = fake.poweredOn()
        fake.advanceClock()
        matched.emit(.found("a8-bb-56-2f-c7-cf"))
        precondition(monitor.snapshot().bluetooth.status == .nearby && matched.stops == 1)
        matched.emit(.completed(kIOReturnError, aborted: false))
        matched.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .nearby && matched.stops == 1)
        fake.advanceClock()
        precondition(monitor.snapshot().bluetooth.detail.contains("expired"))

        fake.observers[0](.resetting)
        let empty = fake.poweredOn()
        empty.emit(.completed(kIOReturnSuccess, aborted: false))
        precondition(monitor.snapshot().bluetooth.detail.contains("did not discover"))

        fake.observers[0](.resetting)
        let aborted = fake.poweredOn()
        aborted.emit(.completed(kIOReturnSuccess, aborted: true))
        precondition(monitor.snapshot().bluetooth.detail.contains("aborted"))

        fake.startResult = kIOReturnError
        fake.observers[0](.resetting)
        let failed = fake.poweredOn()
        precondition(monitor.snapshot().bluetooth.detail.contains("could not start"))
        failed.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .unknown)
    }

    private static func watchdog() {
        let fake = FakeHardware()
        let monitor = fake.monitor(timeout: .milliseconds(50))
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        let inquiry = fake.poweredOn()
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        waitFor { monitor.snapshot().bluetooth.detail.contains("timed out") }
        precondition(inquiry.stops == 1)
        inquiry.emit(.found(targetAddress))
        inquiry.emit(.completed(kIOReturnSuccess, aborted: false))
        precondition(monitor.snapshot().bluetooth.detail.contains("timed out"))
    }

    private static func radioTransitions() {
        let fake = FakeHardware()
        let monitor = fake.monitor()
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 && monitor.snapshot().wifi.status == .nearby }
        let originalState = fake.observers[0]
        let old = fake.poweredOn()
        originalState(.poweredOff)
        precondition(old.stops == 1)
        old.emit(.found(targetAddress))
        let off = monitor.snapshot()
        precondition(off.bluetooth.status == .unknown && off.bluetooth.detail.contains("powered off"))
        precondition(off.wifi.status == .nearby)

        let restarted = fake.poweredOn()
        old.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        fake.hostOn = false
        restarted.emit(.found(targetAddress))
        precondition(restarted.stops == 1)
        precondition(monitor.snapshot().bluetooth.detail.contains("host controller"))
        fake.hostOn = true
        precondition(monitor.snapshot().bluetooth.status == .unknown)

        originalState(.resetting)
        fake.authorization = .denied
        originalState(.poweredOn)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        precondition(fake.inquiries.count == 2)
        precondition(monitor.snapshot().bluetooth.detail.contains("permission denied"))

        fake.authorization = .allowedAlways
        originalState(.resetting)
        let beforeStop = fake.poweredOn()
        monitor.stop()
        precondition(beforeStop.stops == 1)
        monitor.start()
        waitFor { fake.observers.count == 2 }
        originalState(.poweredOn)
        precondition(monitor.snapshot().bluetooth.detail.contains("state unavailable"))
        let afterStop = fake.poweredOn()
        beforeStop.emit(.found(targetAddress))
        originalState(.poweredOff)
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        afterStop.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .nearby)
    }

    private static func liveConnection() {
        let fake = FakeHardware()
        let monitor = fake.monitor()
        fake.connected = true
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 && monitor.snapshot().wifi.status == .nearby }
        let update = fake.observers[0]
        update(.poweredOn)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let live = monitor.snapshot().bluetooth
        precondition(live.status == .nearby && live.ageSeconds == 0 && live.detail == "Bluetooth connection active")
        precondition(fake.inquiries.isEmpty)

        fake.authorization = .denied
        precondition(monitor.snapshot().bluetooth.detail.contains("permission denied"))
        fake.authorization = .allowedAlways
        fake.hostOn = false
        precondition(monitor.snapshot().bluetooth.detail.contains("host controller"))
        fake.hostOn = true
        update(.poweredOff)
        precondition(monitor.snapshot().bluetooth.detail.contains("powered off"))
        update(.resetting)
        precondition(monitor.snapshot().bluetooth.detail.contains("resetting"))

        update(.poweredOn)
        fake.onConnectionRead = {
            update(.poweredOff)
            update(.poweredOn)
        }
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        fake.onConnectionRead = nil
        fake.connected = false
        precondition(monitor.snapshot().bluetooth.status == .unknown)
        waitFor { fake.inquiries.count == 1 }
        let canceled = fake.inquiries[0]
        fake.connected = true
        precondition(monitor.snapshot().bluetooth.status == .nearby && canceled.stops == 1)
        fake.connected = false
        canceled.emit(.found(targetAddress))
        let disconnected = monitor.snapshot()
        precondition(disconnected.bluetooth.status == .unknown && disconnected.wifi.status == .nearby)

        update(.resetting)
        let discovered = fake.poweredOn()
        discovered.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.detail.contains("inquiry discovered"))
        fake.connected = true
        precondition(monitor.snapshot().bluetooth.detail == "Bluetooth connection active")
        fake.connected = false
        precondition(monitor.snapshot().bluetooth.status == .unknown)
    }

    private static func unsuccessfulRefresh() {
        let fake = FakeHardware()
        let monitor = fake.monitor()
        monitor.start()
        defer { monitor.stop() }
        waitFor { fake.observers.count == 1 }
        let first = fake.poweredOn()
        first.emit(.found(targetAddress))
        precondition(monitor.snapshot().bluetooth.status == .nearby)
        waitFor({ fake.inquiries.count == 2 }, timeout: 12)
        fake.inquiries[1].emit(.completed(kIOReturnError, aborted: false))
        let failed = monitor.snapshot().bluetooth
        precondition(failed.status == .unknown && failed.detail.contains("inquiry failed"))
    }
}
