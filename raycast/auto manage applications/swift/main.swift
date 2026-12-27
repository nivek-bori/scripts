import ApplicationServices
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--accessibility-status"] {
    print(AXIsProcessTrusted() ? "true" : "false")
} else if arguments == ["--request-accessibility"] {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    print(AXIsProcessTrustedWithOptions(options) ? "true" : "false")
} else if arguments.isEmpty {
    let monitor = Monitor()
    monitor.start()
    RunLoop.main.run()
} else {
    FileHandle.standardError.write(Data("Unknown arguments\n".utf8))
    exit(2)
}
