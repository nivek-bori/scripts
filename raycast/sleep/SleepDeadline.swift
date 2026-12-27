import Darwin
import Foundation
import OSLog

final class SleepDeadline {
    private let file: URL
    private let lockFile: URL
    private let log = Logger(subsystem: "com.nivekbori.raycast.lid-sleep", category: "timer")
    private var lastRestoreAttempt: (deadline: TimeInterval, date: Date)?
    private var lastSleepAttempt: (deadline: TimeInterval, date: Date)?

    init(directory: URL) {
        file = directory.appendingPathComponent("sleep-deadline")
        lockFile = directory.appendingPathComponent("sleep-deadline.lock")
    }

    func expireIfNeeded(
        sleepDisabled: () -> Bool?, lidClosed: () -> Bool?, requestSleep: () -> Bool,
        keepPrevention: () throws -> Bool = { false }
    ) {
        let now = Date()
        guard let deadline = readDeadline(), deadline <= now.timeIntervalSince1970 else { return }

        // Share the lock with the Raycast commands and recheck after acquiring it.
        let fd = open(lockFile.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0,
              readDeadline() == deadline else { return }

        let handedOff: Bool
        do {
            handedOff = try keepPrevention()
        } catch {
            log.error("Could not hand off expired sleep override: \(error.localizedDescription, privacy: .public)")
            return
        }

        if !handedOff, sleepDisabled() != false {
            if let lastRestoreAttempt, lastRestoreAttempt.deadline == deadline,
               now.timeIntervalSince(lastRestoreAttempt.date) < 5 {
                return
            }
            lastRestoreAttempt = (deadline, now)
            restoreSleep()
            guard sleepDisabled() == false else { return }
        }

        // Check the current lid state after macOS has accepted the setting change.
        if !handedOff, lidClosed() == true {
            if let lastSleepAttempt, lastSleepAttempt.deadline == deadline,
               now.timeIntervalSince(lastSleepAttempt.date) < 5 {
                return
            }
            lastSleepAttempt = (deadline, now)
            guard requestSleep() else { return }
        }

        do {
            try FileManager.default.removeItem(at: file)
            lastRestoreAttempt = nil
            lastSleepAttempt = nil
        } catch {
            log.error("Could not clear expired sleep timer: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func restoreSleep() {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        command.arguments = ["-n", "-k", "--", "/usr/bin/pmset", "-a", "disablesleep", "0"]
        command.standardInput = FileHandle.nullDevice
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        do {
            try command.run()
            command.waitUntilExit()
            if command.terminationStatus != 0 {
                log.error("Could not allow sleep when the timer expired. sudo exited with status \(command.terminationStatus).")
            }
        } catch {
            log.error("Could not run pmset for the sleep timer: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func readDeadline() -> TimeInterval? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let deadline = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              deadline.isFinite else { return nil }
        return deadline
    }
}
