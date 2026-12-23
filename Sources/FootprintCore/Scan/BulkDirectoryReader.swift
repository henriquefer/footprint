#if canImport(Darwin)
import Darwin
import Foundation

/// Fast reader built on `getattrlistbulk`.
///
/// One system call returns the names and the metadata of hundreds of entries, so no `stat` is
/// necessary. The call also returns APFS details that `stat` does not expose, such as clones.
final class BulkDirectoryReader: DirectoryReader {
    /// Values from <sys/attr.h>, <sys/stat.h> and <sys/vnode.h>, declared here with one integer type.
    private enum Attr {
        static let bitmapCount: UInt16 = 5

        static let name: UInt32 = 0x0000_0001
        static let deviceID: UInt32 = 0x0000_0002
        static let objectType: UInt32 = 0x0000_0008
        static let modificationTime: UInt32 = 0x0000_0400
        static let accessTime: UInt32 = 0x0000_1000
        static let flags: UInt32 = 0x0004_0000
        static let fileID: UInt32 = 0x0200_0000
        static let error: UInt32 = 0x2000_0000
        static let returnedAttributes: UInt32 = 0x8000_0000

        static let directoryLinkCount: UInt32 = 0x0000_0001
        static let directoryMountStatus: UInt32 = 0x0000_0004

        static let fileLinkCount: UInt32 = 0x0000_0001
        static let fileTotalSize: UInt32 = 0x0000_0002
        static let fileAllocatedSize: UInt32 = 0x0000_0004

        static let extendedPrivateSize: UInt32 = 0x0000_0008
        static let extendedCloneID: UInt32 = 0x0000_0100
        static let extendedFlags: UInt32 = 0x0000_0200
        static let extendedCloneCount: UInt32 = 0x0000_1000
    }

    private static let optionNoFollow: UInt32 = 0x0000_0001
    private static let optionExtendedCommon: UInt32 = 0x0000_0020
    private static let flagDataless: UInt32 = 0x4000_0000
    private static let extendedFlagMayShareBlocks: UInt64 = 0x0000_0001

    private static let bufferSize = 256 * 1024

    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
    private var attributes = attrlist()
    private lazy var fallback = PosixDirectoryReader()

    init(includePrivateSize: Bool) {
        attributes.bitmapcount = Attr.bitmapCount
        attributes.commonattr =
            Attr.returnedAttributes | Attr.name | Attr.deviceID | Attr.objectType
            | Attr.modificationTime | Attr.accessTime | Attr.flags | Attr.fileID
        attributes.dirattr = Attr.directoryLinkCount | Attr.directoryMountStatus
        attributes.fileattr = Attr.fileLinkCount | Attr.fileTotalSize | Attr.fileAllocatedSize
        attributes.forkattr = Attr.extendedCloneID | Attr.extendedFlags
        if includePrivateSize {
            attributes.forkattr |= Attr.extendedPrivateSize | Attr.extendedCloneCount
        }
    }

    deinit {
        buffer.deallocate()
    }

    func read(path: String, _ body: (DirectoryEntry) -> Void) throws(ReadFailure) {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ReadFailure(code: errno) }
        defer { close(descriptor) }

        var request = attributes
        request.commonattr |= Attr.error
        var isFirstCall = true
        while true {
            let count = getattrlistbulk(
                descriptor, &request, buffer, Self.bufferSize, UInt64(Self.optionExtendedCommon))
            if count == 0 { return }
            if count < 0 {
                let code = errno
                if code == EINTR { continue }
                if isFirstCall, code == EINVAL || code == ENOTSUP {
                    return try fallback.read(path: path, body)
                }
                throw ReadFailure(code: code)
            }
            isFirstCall = false

            var record = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(record.loadUnaligned(as: UInt32.self))
                if let entry = Self.parse(record) { body(entry) }
                record += length
            }
        }
    }

    func probe<Result>(
        path: String,
        _ body: (DirectoryEntry) -> Result
    ) throws(ReadFailure) -> Result {
        var request = attributes
        let options = Self.optionNoFollow | Self.optionExtendedCommon
        let status = getattrlist(path, &request, buffer, Self.bufferSize, options)
        if status != 0 {
            let code = errno
            if code == EINVAL || code == ENOTSUP {
                return try fallback.probe(path: path, body)
            }
            throw ReadFailure(code: code)
        }
        guard let entry = Self.parse(UnsafeRawPointer(buffer)) else { throw ReadFailure(code: EIO) }
        return body(entry)
    }

    /// Reads fields in the order that the kernel packs them. Fields are aligned to 4 bytes only.
    private struct Cursor {
        var position: UnsafeRawPointer

        mutating func next<Value: BitwiseCopyable>(_ type: Value.Type) -> Value {
            let value = position.loadUnaligned(as: type)
            position += MemoryLayout<Value>.size
            return value
        }
    }

    private static func parse(_ record: UnsafeRawPointer) -> DirectoryEntry? {
        var cursor = Cursor(position: record + MemoryLayout<UInt32>.size)
        let common = cursor.next(UInt32.self)
        _ = cursor.next(UInt32.self)  // Volume attributes are never requested.
        let directory = cursor.next(UInt32.self)
        let file = cursor.next(UInt32.self)
        let extended = cursor.next(UInt32.self)

        if common & Attr.error != 0, cursor.next(UInt32.self) != 0 { return nil }

        var entry = DirectoryEntry(name: UnsafeRawBufferPointer(start: nil, count: 0))
        if common & Attr.name != 0 {
            let reference = cursor.position
            let offset = Int(cursor.next(Int32.self))
            let length = Int(cursor.next(UInt32.self))
            // The length includes the terminating NUL.
            entry.name = UnsafeRawBufferPointer(start: reference + offset, count: max(0, length - 1))
        }
        if common & Attr.deviceID != 0 { entry.deviceID = cursor.next(Int32.self) }
        if common & Attr.objectType != 0 {
            switch cursor.next(UInt32.self) {
            case 1: entry.kind = .file
            case 2: entry.kind = .directory
            case 5: entry.kind = .symbolicLink
            default: entry.kind = .other
            }
        }
        if common & Attr.modificationTime != 0 {
            entry.modified = cursor.next(Int64.self)
            _ = cursor.next(Int64.self)
        }
        if common & Attr.accessTime != 0 {
            entry.accessed = cursor.next(Int64.self)
            _ = cursor.next(Int64.self)
        }
        if common & Attr.flags != 0 {
            entry.isDataless = cursor.next(UInt32.self) & flagDataless != 0
        }
        if common & Attr.fileID != 0 { entry.fileID = cursor.next(UInt64.self) }

        if directory & Attr.directoryLinkCount != 0 { entry.linkCount = cursor.next(UInt32.self) }
        if directory & Attr.directoryMountStatus != 0 {
            entry.isMountPoint = cursor.next(UInt32.self) != 0
        }

        if file & Attr.fileLinkCount != 0 { entry.linkCount = cursor.next(UInt32.self) }
        if file & Attr.fileTotalSize != 0 { entry.logicalSize = cursor.next(Int64.self) }
        if file & Attr.fileAllocatedSize != 0 { entry.allocatedSize = cursor.next(Int64.self) }

        if extended & Attr.extendedPrivateSize != 0 { entry.privateSize = cursor.next(Int64.self) }
        var cloneID: UInt64 = 0
        if extended & Attr.extendedCloneID != 0 { cloneID = cursor.next(UInt64.self) }
        if extended & Attr.extendedFlags != 0,
            cursor.next(UInt64.self) & extendedFlagMayShareBlocks != 0
        {
            entry.cloneID = cloneID
        }
        if extended & Attr.extendedCloneCount != 0 { entry.cloneCount = cursor.next(UInt32.self) }
        return entry
    }
}
#endif
