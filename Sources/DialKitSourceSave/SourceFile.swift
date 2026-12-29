import Darwin
import Foundation

/// Keep the final replacement relative to a pinned directory. Neither a model
/// found by enumeration nor a directory swapped for a link can redirect it.
struct SourceFile {
    let url: URL

    // Foundation standardizes /private/var and /private/tmp to the macOS
    // system aliases. Expand only those aliases before O_NOFOLLOW_ANY.
    private var path: String {
        let value = url.path
        return value.hasPrefix("/var/") || value.hasPrefix("/tmp/") ? "/private" + value : value
    }

    func read() throws -> Data {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_size <= SourceSaveLimits.fileBytes,
              let data = try file.read(upToCount: SourceSaveLimits.fileBytes + 1),
              data.count == info.st_size else { throw CocoaError(.fileReadUnknown) }
        return data
    }

    func replace(with data: Data, ifUnchanged original: Data, authorized: () -> Bool) throws {
        let parent = (path as NSString).deletingLastPathComponent
        let directory = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard directory >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(directory) }
        let name = url.lastPathComponent
        var info = stat()
        guard authorized(), fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw CocoaError(.fileWriteNoPermission) }
        let temporary = ".dialkit-" + UUID().uuidString
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { unlinkat(directory, temporary, 0) }
        let staged = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try staged.write(contentsOf: data)
        guard fchmod(fd, info.st_mode & 0o777) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try staged.close()
        var pinned = stat(), current = stat(), target = stat()
        guard try read() == original else { throw CocoaError(.fileWriteFileExists) }
        guard authorized(), fstat(directory, &pinned) == 0, lstat(parent, &current) == 0,
              pinned.st_dev == current.st_dev, pinned.st_ino == current.st_ino,
              fstatat(directory, name, &target, AT_SYMLINK_NOFOLLOW) == 0,
              target.st_dev == info.st_dev, target.st_ino == info.st_ino,
              renameat(directory, temporary, directory, name) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }
}
