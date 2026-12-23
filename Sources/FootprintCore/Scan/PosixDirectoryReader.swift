import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Portable reader: `readdir` plus one `fstatat` for each entry.
///
/// macOS uses it only for file systems that reject `getattrlistbulk`.
final class PosixDirectoryReader: DirectoryReader {
    func read(path: String, _ body: (DirectoryEntry) -> Void) throws(ReadFailure) {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ReadFailure(code: errno) }
        guard let stream = fdopendir(descriptor) else {
            let code = errno
            close(descriptor)
            throw ReadFailure(code: code)
        }
        defer { closedir(stream) }

        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw ReadFailure(code: errno) }
                return
            }
            let nameOffset = MemoryLayout<dirent>.offset(of: \.d_name)!
            let name = (UnsafeRawPointer(entry) + nameOffset).assumingMemoryBound(to: CChar.self)
            let length = strlen(name)
            if name[0] == 0x2E, length == 1 || (length == 2 && name[1] == 0x2E) { continue }

            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let bytes = UnsafeRawBufferPointer(start: name, count: length)
            body(Self.entry(name: bytes, info: info))
        }
    }

    func probe<Result>(
        path: String,
        _ body: (DirectoryEntry) -> Result
    ) throws(ReadFailure) -> Result {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw ReadFailure(code: errno) }
        return body(Self.entry(name: UnsafeRawBufferPointer(start: nil, count: 0), info: info))
    }

    private static func entry(name: UnsafeRawBufferPointer, info: stat) -> DirectoryEntry {
        var entry = DirectoryEntry(name: name)
        switch info.st_mode & S_IFMT {
        case S_IFREG: entry.kind = .file
        case S_IFDIR: entry.kind = .directory
        case S_IFLNK: entry.kind = .symbolicLink
        default: entry.kind = .other
        }
        entry.logicalSize = Int64(info.st_size)
        entry.allocatedSize = Int64(info.st_blocks) * 512
        entry.linkCount = UInt32(clamping: info.st_nlink)
        entry.fileID = UInt64(info.st_ino)
        entry.deviceID = Int32(truncatingIfNeeded: info.st_dev)
        #if canImport(Darwin)
        entry.modified = Int64(info.st_mtimespec.tv_sec)
        entry.accessed = Int64(info.st_atimespec.tv_sec)
        entry.isDataless = info.st_flags & 0x4000_0000 != 0
        #else
        entry.modified = Int64(info.st_mtim.tv_sec)
        entry.accessed = Int64(info.st_atim.tv_sec)
        #endif
        return entry
    }
}
