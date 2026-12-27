import Foundation
import IOBluetooth

private final class Fixture {
    var paired = true
    var connected = false
    var submissionCode: IOReturn = kIOReturnSuccess
    var submissions = 0
    var results: [BluetoothConnectionCheck.Result] = []

    func check(mode: BluetoothConnectionCheck.Mode = .attemptConnection,
               timeout: DispatchTimeInterval = .seconds(25)) -> BluetoothConnectionCheck {
        BluetoothConnectionCheck(mode: mode, timeout: timeout) { self.results.append($0) }
    }

    var device: BluetoothConnectionCheck.Device {
        .init(
            isPaired: { self.paired },
            isConnected: { self.connected },
            submit: { _ in
                self.submissions += 1
                return self.submissionCode
            }
        )
    }
}

@main struct BluetoothConnectionCheckTests {
    static func main() throws {
        let address = BluetoothConnectionCheck.targetAddress
        let noAttempt = Fixture()
        noAttempt.check().start(authorized: false) { preconditionFailure("Unauthorized device resolved") }
        noAttempt.check().start(authorized: true) { nil }
        noAttempt.paired = false
        noAttempt.check().start(authorized: true) { noAttempt.device }
        noAttempt.paired = true
        noAttempt.connected = true
        noAttempt.check().start(authorized: true) { noAttempt.device }
        precondition(noAttempt.submissions == 0)
        precondition(noAttempt.results.map(\.result) == [
            .permissionUnavailable, .deviceUnavailable, .unpaired, .alreadyConnected,
        ])
        precondition(noAttempt.results.allSatisfy { !$0.attempted && !$0.callbackVerified })
        precondition(noAttempt.results.last?.connectionLeftInPlace == true)

        let readOnly = Fixture()
        let status = readOnly.check(mode: .readOnly, timeout: .milliseconds(0))
        status.start(authorized: true) { readOnly.device }
        readOnly.connected = true
        status.receive(address: address, status: kIOReturnSuccess)
        readOnly.check(mode: .readOnly).start(authorized: true) { readOnly.device }
        precondition(readOnly.submissions == 0)
        precondition(readOnly.results.map(\.result) == [.notConnected, .alreadyConnected])
        precondition(readOnly.results.map(\.initiallyConnected) == [false, true])
        precondition(readOnly.results.map(\.finallyConnected) == [false, true])
        precondition(readOnly.results.allSatisfy {
            !$0.attempted && $0.submissionCode == nil && !$0.requestMayStillBePending
        })

        let confirmed = Fixture()
        let check = confirmed.check()
        check.start(authorized: true) { confirmed.device }
        check.start(authorized: true) { confirmed.device }
        precondition(confirmed.submissions == 1 && confirmed.results.isEmpty)
        confirmed.connected = true
        check.receive(address: "A8:BB:56:2F:C7:CE", status: kIOReturnSuccess)
        precondition(confirmed.results.isEmpty)
        check.receive(address: "a8-bb-56-2f-c7-cf", status: kIOReturnSuccess)
        check.receive(address: address, status: kIOReturnError)
        precondition(confirmed.results.count == 1)
        let success = confirmed.results[0]
        precondition(success.result == .connected && success.callbackVerified)
        precondition(success.attempted && success.paired == true && success.initiallyConnected == false)
        precondition(success.finallyConnected == true && success.connectionLeftInPlace)
        precondition(success.submissionCode == kIOReturnSuccess && success.callbackCode == kIOReturnSuccess)

        let unconfirmed = Fixture()
        let noConnection = unconfirmed.check()
        noConnection.start(authorized: true) { unconfirmed.device }
        noConnection.receive(address: address, status: kIOReturnSuccess)
        precondition(unconfirmed.results.first?.result == .unconfirmed)
        precondition(unconfirmed.results.first?.callbackVerified == false)

        let failure = Fixture()
        let callbackError = failure.check()
        callbackError.start(authorized: true) { failure.device }
        failure.connected = true
        callbackError.receive(address: address, status: kIOReturnError)
        precondition(failure.results.first?.result == .callbackFailure)
        precondition(failure.results.first?.callbackCode == kIOReturnError)
        precondition(failure.results.first?.callbackVerified == false)

        let rejected = Fixture()
        rejected.submissionCode = kIOReturnError
        let rejectedCheck = rejected.check()
        rejectedCheck.start(authorized: true) { rejected.device }
        rejectedCheck.receive(address: address, status: kIOReturnSuccess)
        precondition(rejected.results.count == 1 && rejected.results[0].result == .requestRejected)
        precondition(rejected.results[0].submissionCode == kIOReturnError)
        precondition(rejected.results[0].callbackCode == nil)

        let timedOut = Fixture()
        let waiting = timedOut.check(timeout: .milliseconds(30))
        waiting.start(authorized: true) { timedOut.device }
        precondition(timedOut.submissions == 1 && timedOut.results.isEmpty)
        timedOut.connected = true
        let limit = ContinuousClock.now + .seconds(2)
        while timedOut.results.isEmpty {
            precondition(ContinuousClock.now < limit, "Watchdog did not fire")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        waiting.receive(address: address, status: kIOReturnSuccess)
        precondition(timedOut.results.count == 1)
        let timeout = timedOut.results[0]
        precondition(timeout.result == .timeout && timeout.requestMayStillBePending)
        precondition(timeout.callbackCode == nil && !timeout.callbackVerified)
        precondition(timeout.finallyConnected == true && timeout.connectionLeftInPlace)
        precondition(timeout.elapsedSeconds >= 0.03)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = try JSONSerialization.jsonObject(with: encoder.encode(timeout)) as? [String: Any]
        precondition(json?["targetAddress"] as? String == address)
        precondition(json?["startedAt"] is String && json?["finishedAt"] is String)
        precondition(json?["requestMayStillBePending"] as? Bool == true)
        print("Bluetooth connection check tests passed")
    }
}
