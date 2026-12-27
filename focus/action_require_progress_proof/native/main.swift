// The Focus proof media helper: pick a file, sample a movie into frames, or record the screen.
import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

private let maxBytes: Int64 = 1024 * 1024 * 1024
private let maxUploadSeconds = 2.0 * 60 * 60
private let maxRecordSeconds = 15.0 * 60
private let parent = getppid()

// Exit codes. Hammerspoon reads them in media.lua.
private enum Code {
    static let cancelled: Int32 = 2      // the picker was cancelled, or Hammerspoon went away while recording
    static let denied: Int32 = 3         // Screen Recording is not allowed for Hammerspoon
    static let noDisplay: Int32 = 4
    static let invalidMovie: Int32 = 5   // sample: not a usable movie
    static let streamFailed: Int32 = 5   // record-screen: the stream stopped on its own with an error
    static let failed: Int32 = 7
}

private let recordHeadroom: Int64 = 32 * 1024 * 1024   // stop a little under 1 GiB so the movie can still be sampled

private func output(_ data: Data) {
    FileHandle.standardOutput.write(data)
}

@MainActor
private func pickFile() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps: true)
    let picker = NSOpenPanel()
    picker.message = "Choose a proof image, text file, or local video"
    picker.allowsMultipleSelection = false
    picker.canChooseDirectories = false
    picker.canChooseFiles = true
    picker.allowedContentTypes = [.image, .text, .movie, .video]
    guard picker.runModal() == .OK, let url = picker.url, url.isFileURL else {
        exit(Code.cancelled)
    }
    output(Data(url.path.utf8))
}

private struct MovieSamples: Encodable {
    let duration: Double
    let count: Int
}

private func sampleMovie(path: String, directory: String) async throws {
    let url = URL(fileURLWithPath: path)
    let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard attributes.isRegularFile == true, let bytes = attributes.fileSize, bytes > 0, bytes <= maxBytes else {
        exit(Code.invalidMovie)
    }
    let asset = AVURLAsset(url: url, options: [
        AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
    ])
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    guard let track = videoTracks.first else { exit(Code.invalidMovie) }
    let range = try await track.load(.timeRange)
    let start = range.start.seconds
    let duration = range.duration.seconds
    guard start.isFinite, duration.isFinite, duration > 0, duration <= maxUploadSeconds else {
        exit(Code.invalidMovie)
    }

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1280, height: 1280)
    let tolerance = CMTime(seconds: min(0.5, duration / 6), preferredTimescale: 600)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance

    var times: [CMTime] = []
    for index in 0..<6 {
        let offset = (Double(index) + 0.5) / 6.0 * duration
        let requestedTime = CMTime(seconds: start + offset, preferredTimescale: 600)
        guard let frame = try? await generator.image(at: requestedTime),
              !times.contains(where: { CMTimeCompare($0, frame.actualTime) == 0 }),
              let png = NSBitmapImageRep(cgImage: frame.image).representation(using: .png, properties: [:]) else {
            continue
        }
        let destination = URL(fileURLWithPath: directory).appendingPathComponent("frame-\(times.count + 1).png")
        try png.write(to: destination)
        times.append(frame.actualTime)
    }

    guard times.count >= (duration >= 2 ? 3 : 1) else { exit(Code.invalidMovie) }
    output(try JSONEncoder().encode(MovieSamples(duration: duration, count: times.count)))
}

// Records the whole screen with ScreenCaptureKit, leaving out Hammerspoon (the parent) and this helper, so the
// Focus window and the record timer are never in the video. Controlled through the work directory, like before.
@available(macOS 15.0, *)
private final class ScreenRecorder: NSObject, SCStreamDelegate, SCStreamOutput, SCRecordingOutputDelegate, @unchecked Sendable {
    private let outputURL: URL
    private let finishPath: String
    private let displayID: CGDirectDisplayID
    private let frameQueue = DispatchQueue(label: "focus.screen-frames")
    private var stream: SCStream?
    private var recording: SCRecordingOutput?
    private var timer: DispatchSourceTimer?
    private var launchedAt = Date()
    private var startedAt: Date?
    private var stopRequestedAt: Date?

    init(directory: String, displayID: CGDirectDisplayID) {
        outputURL = URL(fileURLWithPath: directory).appendingPathComponent("recording.mov")
        finishPath = URL(fileURLWithPath: directory).appendingPathComponent("finish").path
        self.displayID = displayID
    }

    func run() {
        launchedAt = Date()
        timer = DispatchSource.makeTimerSource(queue: .main)
        timer?.schedule(deadline: .now(), repeating: .milliseconds(200))
        timer?.setEventHandler { self.checkControl() }
        timer?.resume()
        Task { await self.start() }
    }

    private static func declined(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userDeclined.rawValue
    }

    private static func shareableContent(onScreenOnly: Bool) async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
    }

    // The display's pixel size, scaled so the longer side is at most 1920, in even numbers.
    private static func outputSize(_ display: SCDisplay) -> (Int, Int) {
        var width = Double(display.width), height = Double(display.height)
        if let mode = CGDisplayCopyDisplayMode(display.displayID), mode.pixelWidth > 0, mode.pixelHeight > 0 {
            width = Double(mode.pixelWidth)
            height = Double(mode.pixelHeight)
        }
        let scale = min(1.0, 1920.0 / max(width, height, 1))
        let even = { (value: Double) in max(2, Int((value * scale).rounded()) & ~1) }
        return (even(width), even(height))
    }

    private func start() async {
        let content: SCShareableContent
        do {
            content = try await Self.shareableContent(onScreenOnly: true)
        } catch {
            end(Self.declined(error) || !CGPreflightScreenCaptureAccess() ? Code.denied : Code.failed)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID })
                ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            end(Code.noDisplay)
        }
        let hidden: Set<pid_t> = [parent, getpid()]
        var excluded = content.applications.filter { hidden.contains($0.processID) }
        if excluded.isEmpty, let all = try? await Self.shareableContent(onScreenOnly: false) {
            excluded = all.applications.filter { hidden.contains($0.processID) }
        }

        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        (configuration.width, configuration.height) = Self.outputSize(display)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 10)
        configuration.showsCursor = true
        configuration.capturesAudio = false

        let recordingConfiguration = SCRecordingOutputConfiguration()
        recordingConfiguration.outputURL = outputURL
        recordingConfiguration.outputFileType = .mov
        recordingConfiguration.videoCodecType = .h264
        let recording = SCRecordingOutput(configuration: recordingConfiguration, delegate: self)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            // Frames also go to a discarding output, so the stream always has somewhere to deliver them.
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frameQueue)
            try stream.addRecordingOutput(recording)
            try await stream.startCapture()
        } catch {
            end(Self.declined(error) ? Code.denied : Code.failed)
        }
        DispatchQueue.main.async {
            self.stream = stream
            self.recording = recording
            self.startedAt = Date()
        }
    }

    // Stop and keep the movie: the finish marker, or a limit reached.
    private func requestStop() {
        guard stopRequestedAt == nil, let stream else { return }
        stopRequestedAt = Date()
        stream.stopCapture { error in
            guard error != nil else { return }
            DispatchQueue.main.async { self.end(Code.failed) }
        }
    }

    private func checkControl() {
        guard getppid() == parent else { end(Code.cancelled) }
        if let stopRequestedAt {
            if Date().timeIntervalSince(stopRequestedAt) > 15 { end(Code.failed) }
            return
        }
        guard let startedAt else {
            if Date().timeIntervalSince(launchedAt) > 30 { end(Code.failed) }
            return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        if FileManager.default.fileExists(atPath: finishPath)
            || Date().timeIntervalSince(startedAt) >= maxRecordSeconds
            || size >= maxBytes - recordHeadroom {
            requestStop()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            if self.stopRequestedAt == nil { self.end(Code.streamFailed) }
        }
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.end(self.stopRequestedAt == nil ? Code.streamFailed : Code.failed)
        }
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async {
            guard self.stopRequestedAt != nil else { self.end(Code.streamFailed) }
            self.timer?.cancel()
            exit(EXIT_SUCCESS)
        }
    }

    private func end(_ status: Int32) -> Never {
        try? FileManager.default.removeItem(at: outputURL)
        exit(status)
    }
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "pick" where arguments.count == 2:
    MainActor.assumeIsolated { pickFile() }
case "record-screen" where arguments.count == 4:
    guard #available(macOS 15.0, *), let displayID = UInt32(arguments[3]) else { exit(Code.failed) }
    ScreenRecorder(directory: arguments[2], displayID: displayID).run()
    dispatchMain()
case "sample" where arguments.count == 4:
    Task {
        do {
            try await sampleMovie(path: arguments[2], directory: arguments[3])
            exit(EXIT_SUCCESS)
        } catch {
            exit(Code.invalidMovie)
        }
    }
    dispatchMain()
default:
    exit(Code.failed)
}
