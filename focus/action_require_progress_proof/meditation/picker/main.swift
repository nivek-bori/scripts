// FocusMeditationPicker: lets the user choose one meditation recording, from Photos or from a file.
//   photos DESTDIR  the system Photos picker (videos only); the original file is moved into DESTDIR
//   file            an open panel for movie files; the file stays where it is
// Prints the chosen file's absolute path on one line. Exit 0 picked, 2 cancelled, 5 no disk space
// (photos), 1 any other failure (one line on stderr), 64 wrong arguments.
import AppKit
import PhotosUI
import UniformTypeIdentifiers

private enum Status: Int32 {
    case picked = 0
    case failed = 1
    case cancelled = 2
    case noSpace = 5
    case usage = 64
}

private let parent = getppid()

private func finish(_ status: Status, path: String? = nil, problem: String? = nil) -> Never {
    if let path { FileHandle.standardOutput.write(Data((path + "\n").utf8)) }
    if let problem { FileHandle.standardError.write(Data((problem + "\n").utf8)) }
    exit(status.rawValue)
}

// Hammerspoon may end without ending us; never leave a picker on screen for no one.
private func watchParent() {
    let timer = Timer(timeInterval: 1, repeats: true) { _ in
        if getppid() != parent { finish(.cancelled) }
    }
    RunLoop.main.add(timer, forMode: .common) // .common: it also runs while the open panel is modal
}

private func isOutOfSpace(_ error: Error) -> Bool {
    var pending: [NSError] = [error as NSError]
    while let next = pending.popLast() {
        if next.domain == NSCocoaErrorDomain && next.code == NSFileWriteOutOfSpaceError { return true }
        if next.domain == NSPOSIXErrorDomain && next.code == Int(ENOSPC) { return true }
        if let underlying = next.userInfo[NSUnderlyingErrorKey] as? NSError { pending.append(underlying) }
        if let many = next.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] { pending.append(contentsOf: many) }
    }
    return false
}

private func safeName(_ candidate: String?, fallbackExtension: String) -> String {
    let cleaned = (candidate ?? "")
        .components(separatedBy: CharacterSet(charactersIn: "/:\0").union(.controlCharacters)).joined()
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned.hasPrefix(".") {
        return "Recording" + (fallbackExtension.isEmpty ? "" : "." + fallbackExtension)
    }
    return cleaned
}

@MainActor
private final class PhotosPick: NSObject, PHPickerViewControllerDelegate, NSWindowDelegate {
    private let destination: URL
    private var window: NSWindow?
    private var picked = false

    init(destination: URL) {
        self.destination = destination
    }

    func run() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .videos
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current // the original, never a re-encoded copy
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self

        let window = NSWindow(contentViewController: picker)
        window.title = "Choose today’s meditation"
        window.styleMask.insert([.titled, .closable, .resizable])
        window.setContentSize(NSSize(width: 820, height: 600))
        window.level = .floating
        window.delegate = self
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            if !picked { finish(.cancelled) }
        }
    }

    nonisolated func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        MainActor.assumeIsolated { choose(results) }
    }

    private func choose(_ results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else { finish(.cancelled) }
        picked = true
        window?.orderOut(nil)
        let type = provider.registeredTypeIdentifiers
            .first(where: { UTType($0)?.conforms(to: .movie) == true }) ?? UTType.movie.identifier
        let suggested = provider.suggestedName
        let destination = self.destination
        _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
            // The file at `url` is deleted when this callback returns, so move it out now.
            if let error {
                if isOutOfSpace(error) { finish(.noSpace) }
                finish(.failed, problem: "Photos could not provide that video: \(error.localizedDescription)")
            }
            guard let url else { finish(.failed, problem: "Photos provided no file.") }
            var name = url.lastPathComponent
            if let suggested, !suggested.isEmpty {
                let ext = url.pathExtension
                name = ext.isEmpty || (suggested as NSString).pathExtension.lowercased() == ext.lowercased()
                    ? suggested : suggested + "." + ext
            }
            let target = destination.appendingPathComponent(safeName(name, fallbackExtension: url.pathExtension))
            do {
                try FileManager.default.moveItem(at: url, to: target)
            } catch {
                if isOutOfSpace(error) { finish(.noSpace) }
                finish(.failed, problem: "Could not keep the video: \(error.localizedDescription)")
            }
            finish(.picked, path: target.path)
        }
    }
}

@MainActor
private func pickFile() -> Never {
    NSApp.activate(ignoringOtherApps: true)
    let panel = NSOpenPanel()
    panel.message = "Choose today’s meditation recording"
    panel.prompt = "Choose"
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.resolvesAliases = true
    panel.allowedContentTypes = [.movie]
    guard panel.runModal() == .OK else { finish(.cancelled) }
    guard let url = panel.url, url.isFileURL else { finish(.failed, problem: "No file was chosen.") }
    finish(.picked, path: url.path)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let mode = arguments.first
guard (mode == "photos" && arguments.count == 2) || (mode == "file" && arguments.count == 1) else {
    FileHandle.standardError.write(Data("usage: FocusMeditationPicker photos DESTDIR | file\n".utf8))
    exit(Status.usage.rawValue)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var keep: AnyObject?
MainActor.assumeIsolated {
    watchParent()
    if mode == "file" { pickFile() }
    var isDirectory: ObjCBool = false
    let destination = URL(fileURLWithPath: arguments[1], isDirectory: true)
    guard arguments[1].hasPrefix("/"),
          FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory), isDirectory.boolValue
    else { finish(.failed, problem: "The destination folder does not exist.") }
    let pick = PhotosPick(destination: destination)
    keep = pick
    pick.run()
}
app.run()
