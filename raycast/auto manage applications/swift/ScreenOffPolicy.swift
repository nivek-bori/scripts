import Foundation
import Darwin

let screenOffBundleIDs: Set<String> = [
    "company.thebrowser.dia", "notion.id", "local.whiteboard.desktop", "com.pedanticdesign.myday",
    "com.spotify.client", "com.apple.finder", "com.apple.MobileSMS", "md.obsidian"
]

struct ScreenOffPolicy: Decodable, Equatable {
    let version: Int
    let enabled: Bool
    let bundleIDs: [String]

    private enum CodingKeys: String, CodingKey { case version, enabled, bundleIDs }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        bundleIDs = try values.decode([String].self, forKey: .bundleIDs)
        guard version == 1, !bundleIDs.isEmpty, Set(bundleIDs).count == bundleIDs.count,
              bundleIDs.allSatisfy({ !$0.isEmpty && $0.count <= 255 && !$0.contains("/") }) && Set(bundleIDs).isSubset(of: screenOffBundleIDs) else {
            throw DecodingError.dataCorruptedError(forKey: .bundleIDs, in: values, debugDescription: "Invalid screen-off policy")
        }
    }
}

struct ScreenOffState: Codable, Equatable {
    let version: Int
    var suppressedBundleIDs: Set<String>

    init(suppressedBundleIDs: Set<String> = []) {
        version = 1
        self.suppressedBundleIDs = suppressedBundleIDs
    }

    private enum CodingKeys: String, CodingKey { case version, suppressedBundleIDs }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        let ids = try values.decode([String].self, forKey: .suppressedBundleIDs)
        guard version == 1, Set(ids).count == ids.count, ids.allSatisfy({ !$0.isEmpty && $0.count <= 255 }) else {
            throw DecodingError.dataCorruptedError(forKey: .suppressedBundleIDs, in: values, debugDescription: "Invalid screen-off state")
        }
        suppressedBundleIDs = Set(ids)
    }

    func encoded() throws -> Data {
        let value = ["version": version, "suppressedBundleIDs": suppressedBundleIDs.sorted()] as [String : Any]
        return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}

func screenOffSuppressionIDs(policy: ScreenOffPolicy?, invalid: Bool) -> Set<String> {
    if invalid { return screenOffBundleIDs }
    guard let policy, policy.enabled else { return [] }
    return Set(policy.bundleIDs)
}

enum ScreenOffFileRead<T> {
    case unavailable
    case invalid
    case valid(T, FileStamp)
}

func readScreenOffPolicy(at path: String) -> ScreenOffFileRead<ScreenOffPolicy> {
    readScreenOffJSON(at: path) { try JSONDecoder().decode(ScreenOffPolicy.self, from: $0) }
}

func readScreenOffState(at path: String, allowedIDs: Set<String>) -> ScreenOffFileRead<ScreenOffState> {
    switch readScreenOffJSON(at: path, decode: { try JSONDecoder().decode(ScreenOffState.self, from: $0) }) {
    case .unavailable: return .unavailable
    case .invalid: return .invalid
    case let .valid(state, stamp): return .valid(ScreenOffState(suppressedBundleIDs: state.suppressedBundleIDs.intersection(allowedIDs)), stamp)
    }
}

private func readScreenOffJSON<T>(at path: String, decode: (Data) throws -> T) -> ScreenOffFileRead<T> {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { return errno == ENOENT ? .unavailable : .invalid }
    defer { close(descriptor) }
    var before = stat()
    guard fstat(descriptor, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG,
          before.st_size >= 0, before.st_size <= 65_536 else { return .invalid }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    guard let data = try? handle.read(upToCount: 65_537), data.count <= 65_536 else { return .invalid }
    var after = stat()
    var current = stat()
    guard fstat(descriptor, &after) == 0, lstat(path, &current) == 0,
          FileStamp(before) == FileStamp(after), FileStamp(after) == FileStamp(current), let value = try? decode(data) else { return .invalid }
    return .valid(value, FileStamp(after))
}

func writeScreenOffState(_ state: ScreenOffState, at path: String) -> Bool {
    guard let data = try? state.encoded() else { return false }
    let directory = (path as NSString).deletingLastPathComponent
    let temporary = directory + "/.screen-off-state-" + UUID().uuidString
    let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { return false }
    var succeeded = true
    var offset = 0
    while offset < data.count {
        let written = data.withUnsafeBytes { bytes in
            write(descriptor, bytes.baseAddress!.advanced(by: offset), data.count - offset)
        }
        if written <= 0 { succeeded = false; break }
        offset += written
    }
    if succeeded { succeeded = fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 && fsync(descriptor) == 0 }
    close(descriptor)
    guard succeeded, rename(temporary, path) == 0 else { unlink(temporary); return false }
    let dirFD = open(directory, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
    if dirFD >= 0 { _ = fsync(dirFD); close(dirFD) }
    return true
}

struct ScreenCyclePolicy {
    enum DisplayState { case unknown, awake, asleep }
    private(set) var displayState: DisplayState = .unknown
    private(set) var generation: UInt64 = 0
    private(set) var attempted: Set<ProcessIdentity> = []
    private(set) var awaitingWake = false
    private(set) var awaitingBaseline = true

    mutating func establishBaseline(_ state: DisplayState) {
        displayState = state
        awaitingBaseline = state == .unknown
    }

    mutating func beginWakeConfirmation() {
        displayState = .unknown
        awaitingWake = true
    }

    mutating func observe(_ state: DisplayState) -> UInt64? {
        guard state != .unknown else { return nil }
        if awaitingWake {
            guard state == .awake else { return nil }
            awaitingWake = false
        }
        if awaitingBaseline {
            establishBaseline(state)
            return nil
        }
        let previous = displayState
        displayState = state
        guard previous == .awake, state == .asleep else { return nil }
        generation &+= 1
        attempted.removeAll()
        return generation
    }

    func hasAttemptedInCurrentDarkCycle(_ identity: ProcessIdentity) -> Bool {
        isCurrentDarkCycle(generation) && attempted.contains(identity)
    }

    mutating func markAttempt(_ identity: ProcessIdentity, generation expected: UInt64) -> Bool {
        guard expected == generation, displayState == .asleep else { return false }
        return attempted.insert(identity).inserted
    }

    func isCurrentDarkCycle(_ expected: UInt64) -> Bool { generation == expected && displayState == .asleep }
}
