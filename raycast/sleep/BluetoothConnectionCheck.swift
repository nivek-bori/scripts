import CoreBluetooth
import Foundation
import IOBluetooth

final class BluetoothConnectionCheck: NSObject {
    static let targetAddress = "A8:BB:56:2F:C7:CF"

    struct Device {
        let isPaired: () -> Bool
        let isConnected: () -> Bool
        let submit: (BluetoothConnectionCheck) -> IOReturn
    }

    enum Outcome: String, Encodable {
        case permissionUnavailable, deviceUnavailable, unpaired, alreadyConnected, notConnected
        case requestRejected, callbackFailure, unconfirmed, connected, timeout
    }

    enum Mode {
        case readOnly, attemptConnection
    }

    struct Result: Encodable {
        let targetAddress: String
        let startedAt: Date
        let finishedAt: Date
        let elapsedSeconds: Double
        let paired: Bool?
        let initiallyConnected: Bool?
        let finallyConnected: Bool?
        let attempted: Bool
        let submissionCode: IOReturn?
        let callbackCode: IOReturn?
        let callbackVerified: Bool
        let requestMayStillBePending: Bool
        let connectionLeftInPlace: Bool
        let result: Outcome
    }

    private let startedAt = Date()
    private let started = ContinuousClock.now
    private let mode: Mode
    private let timeout: DispatchTimeInterval
    private let report: (Result) -> Void
    private var device: Device?
    private var paired: Bool?
    private var initiallyConnected: Bool?
    private var submissionCode: IOReturn?
    private var deadline: DispatchTime?
    private var watchdog: DispatchWorkItem?
    private var finished = false

    init(mode: Mode, timeout: DispatchTimeInterval = .seconds(25), report: @escaping (Result) -> Void) {
        self.mode = mode
        self.timeout = timeout
        self.report = report
    }

    func start() {
        start(authorized: CBManager.authorization == .allowedAlways) {
            guard let device = IOBluetoothDevice(addressString: Self.targetAddress) else { return nil }
            return Device(
                isPaired: { device.isPaired() },
                isConnected: { device.isConnected() },
                submit: { device.openConnection($0, withPageTimeout: 3200, authenticationRequired: false) }
            )
        }
    }

    func start(authorized: Bool, resolve: () -> Device?) {
        guard !finished, deadline == nil else { return }
        guard authorized else { return finish(.permissionUnavailable) }
        guard let device = resolve() else { return finish(.deviceUnavailable) }
        self.device = device
        paired = device.isPaired()
        initiallyConnected = device.isConnected()
        guard paired == true else { return finish(.unpaired) }
        guard initiallyConnected == false else { return finish(.alreadyConnected) }
        guard mode == .attemptConnection else { return finish(.notConnected) }

        let deadline = DispatchTime.now() + timeout
        let watchdog = DispatchWorkItem { [weak self] in self?.finish(.timeout) }
        self.deadline = deadline
        self.watchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: deadline, execute: watchdog)
        let code = device.submit(self)
        submissionCode = code
        if code != kIOReturnSuccess { finish(.requestRejected) }
    }

    @objc(connectionComplete:status:)
    func connectionComplete(_ device: IOBluetoothDevice?, status: IOReturn) {
        guard let address = device?.addressString else { return }
        DispatchQueue.main.async { [weak self] in self?.receive(address: address, status: status) }
    }

    func receive(address: String, status: IOReturn) {
        let normalized = address.replacingOccurrences(of: "-", with: ":").uppercased()
        guard !finished, normalized == Self.targetAddress, let deadline,
              submissionCode == kIOReturnSuccess else { return }
        guard DispatchTime.now() < deadline else { return finish(.timeout) }
        let connected = device?.isConnected()
        let outcome: Outcome
        if status != kIOReturnSuccess {
            outcome = .callbackFailure
        } else {
            outcome = connected == true ? .connected : .unconfirmed
        }
        finish(outcome, callbackCode: status, connected: connected)
    }

    private func finish(_ outcome: Outcome, callbackCode: IOReturn? = nil, connected: Bool? = nil) {
        guard !finished else { return }
        finished = true
        watchdog?.cancel()
        let finallyConnected = connected ?? device?.isConnected()
        let elapsed = started.duration(to: ContinuousClock.now).components
        report(Result(
            targetAddress: Self.targetAddress,
            startedAt: startedAt,
            finishedAt: Date(),
            elapsedSeconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18,
            paired: paired,
            initiallyConnected: initiallyConnected,
            finallyConnected: finallyConnected,
            attempted: submissionCode != nil,
            submissionCode: submissionCode,
            callbackCode: callbackCode,
            callbackVerified: outcome == .connected,
            requestMayStillBePending: outcome == .timeout,
            connectionLeftInPlace: finallyConnected == true,
            result: outcome
        ))
    }
}
