import Foundation
import Darwin

struct Configuration: Decodable {
    let apps: [String: AppSettings]

    private enum CodingKeys: String, CodingKey {
        case apps
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        apps = try values.decode([String: AppSettings].self, forKey: .apps)
        guard !apps.keys.contains("") else {
            throw DecodingError.dataCorruptedError(forKey: .apps, in: values, debugDescription: "Empty bundle ID")
        }
    }
}

struct TimedRule: Decodable, Equatable {
    let enabled: Bool
    let minutes: Double

    private enum CodingKeys: String, CodingKey {
        case enabled, minutes
    }
}

extension TimedRule {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        minutes = try values.decodeMinutes(forKey: .minutes)
    }
}

struct AppSettings: Decodable, Equatable {
    struct MaximizeRule: Decodable, Equatable {
        let enabled: Bool
    }

    let quit: TimedRule
    let minimize: TimedRule
    let open: TimedRule
    let maximize: MaximizeRule?

    private enum CodingKeys: String, CodingKey {
        case quit, minimize, open, maximize, mode, minutes
    }

    private enum LegacyMode: String, Decodable {
        case none, quit, minimize, open
    }

    subscript(mode: ProcessMode) -> TimedRule {
        switch mode {
        case .quit: quit
        case .minimize: minimize
        }
    }
}

extension AppSettings {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        maximize = values.contains(.maximize) ? try values.decode(MaximizeRule.self, forKey: .maximize) : nil
        if values.contains(.mode) || values.contains(.minutes) {
            guard !values.contains(.quit), !values.contains(.minimize), !values.contains(.open) else {
                throw DecodingError.dataCorruptedError(forKey: .mode, in: values, debugDescription: "Mixed rule formats")
            }
            let mode = try values.decode(LegacyMode.self, forKey: .mode)
            let minutes = try values.decodeMinutes(forKey: .minutes)
            quit = TimedRule(enabled: mode == .quit, minutes: minutes)
            minimize = TimedRule(enabled: mode == .minimize, minutes: minutes)
            open = TimedRule(enabled: mode == .open, minutes: minutes)
        } else {
            quit = try values.decode(TimedRule.self, forKey: .quit)
            minimize = try values.decode(TimedRule.self, forKey: .minimize)
            open = try values.decode(TimedRule.self, forKey: .open)
        }
        guard !quit.enabled || !open.enabled else {
            throw DecodingError.dataCorruptedError(forKey: .open, in: values, debugDescription: "Quit and Open cannot both be enabled")
        }
    }
}

private extension KeyedDecodingContainer {
    func decodeMinutes(forKey key: Key) throws -> Double {
        let minutes = try decode(Double.self, forKey: key)
        guard minutes.isFinite, minutes > 0, minutes <= Double.greatestFiniteMagnitude / 60 else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Invalid duration")
        }
        return minutes
    }
}

struct FileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }
}

enum ConfigurationRead {
    case unavailable
    case invalid
    case valid(Configuration, FileStamp)
}

func readConfiguration(at path: String) -> ConfigurationRead {
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
    guard descriptor >= 0 else { return .unavailable }
    defer { close(descriptor) }

    var before = stat()
    guard fstat(descriptor, &before) == 0,
          (before.st_mode & S_IFMT) == S_IFREG,
          before.st_size >= 0, before.st_size <= 1_048_576 else { return .invalid }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    guard let data = try? handle.readToEnd() else { return .invalid }

    var after = stat()
    var current = stat()
    guard fstat(descriptor, &after) == 0, lstat(path, &current) == 0,
          FileStamp(before) == FileStamp(after), FileStamp(after) == FileStamp(current) else { return .invalid }
    guard let configuration = try? JSONDecoder().decode(Configuration.self, from: data) else { return .invalid }
    return .valid(configuration, FileStamp(after))
}

struct ConfigurationCache {
    private var cached: (path: String, configuration: Configuration, stamp: FileStamp)?

    mutating func clear() {
        cached = nil
    }

    mutating func read(at path: String, force: Bool = false,
                       loader: (String) -> ConfigurationRead = readConfiguration) -> ConfigurationRead {
        if !force, let cached, cached.path == path {
            var info = stat()
            if lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
               info.st_size >= 0, info.st_size <= 1_048_576, FileStamp(info) == cached.stamp {
                return .valid(cached.configuration, cached.stamp)
            }
        }
        cached = nil
        let result = loader(path)
        if case let .valid(configuration, stamp) = result {
            cached = (path, configuration, stamp)
        }
        return result
    }
}
