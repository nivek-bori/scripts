import Foundation
import OSLog

struct BrightnessPanel {
    let read: () -> Float?
    let write: (Float) -> Bool
}

final class BrightnessCycle {
    private let restoreFile: URL
    private let log = Logger(subsystem: "com.nivekbori.raycast.lid-sleep", category: "brightness")
    private var pendingRestore: Float?
    var hasPendingRestore: Bool { pendingRestore != nil }
    private var lastOpenBrightness: Float?
    private var lastError: String?

    init(restoreFile: URL) throws {
        self.restoreFile = restoreFile
        do {
            let saved = try JSONDecoder().decode(Float.self, from: Data(contentsOf: restoreFile))
            guard Self.isValid(saved) else { throw CocoaError(.fileReadCorruptFile) }
            pendingRestore = saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            pendingRestore = nil
        }
    }

    func update(lidClosed: Bool?, sleepDisabled: Bool?, panel: () -> BrightnessPanel?) {
        guard let lidClosed else { return }
        if !lidClosed, let saved = pendingRestore {
            if let panel = panel() { restore(saved, on: panel) }
            return
        }

        guard sleepDisabled == true else {
            lastOpenBrightness = nil
            return
        }
        if lidClosed {
            if let panel = panel() { dim(panel) }
        } else if let level = panel()?.read(), Self.isValid(level) {
            lastOpenBrightness = level
        }
    }

    private func dim(_ panel: BrightnessPanel) {
        guard let current = panel.read(), Self.isValid(current), current > 0 else { return }
        if pendingRestore == nil {
            guard let openLevel = lastOpenBrightness else { return }
            do {
                try JSONEncoder().encode(openLevel).write(to: restoreFile, options: .atomic)
                pendingRestore = openLevel
            } catch {
                report("Could not save brightness before dimming: \(error.localizedDescription)")
                return
            }
        }

        if panel.write(0) {
            lastError = nil
        } else {
            report("Could not set built-in display brightness to zero.")
        }
    }

    private func restore(_ brightness: Float, on panel: BrightnessPanel) {
        if !matches(panel.read(), brightness) {
            guard panel.write(brightness) else {
                report("Could not restore built-in display brightness.")
                return
            }
            guard matches(panel.read(), brightness) else { return }
        }

        do {
            try FileManager.default.removeItem(at: restoreFile)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
        } catch {
            report("Could not clear saved brightness: \(error.localizedDescription)")
            return
        }
        pendingRestore = nil
        lastOpenBrightness = brightness
        lastError = nil
    }

    private static func isValid(_ brightness: Float) -> Bool {
        brightness.isFinite && (0...1).contains(brightness)
    }

    private func matches(_ reading: Float?, _ target: Float) -> Bool {
        guard let reading, Self.isValid(reading) else { return false }
        return abs(reading - target) <= 0.001
    }

    private func report(_ message: String) {
        guard lastError != message else { return }
        log.error("\(message, privacy: .public)")
        lastError = message
    }
}
