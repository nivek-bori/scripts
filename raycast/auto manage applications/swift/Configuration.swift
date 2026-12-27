import Foundation
import Darwin

struct Configuration: Decodable {
    let apps: [String: AppSettings]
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
