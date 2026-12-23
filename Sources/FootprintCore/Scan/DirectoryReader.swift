import Foundation

/// The kind of a file system object.
public enum EntryKind: UInt8, Sendable {
    case file
    case directory
    case symbolicLink
    case other
}

/// Metadata for one directory entry.
///
/// `name` points into the reader's buffer. It is valid only inside the callback that receives it.
struct DirectoryEntry {
    var name: UnsafeRawBufferPointer
    var kind: EntryKind = .other
    /// Apparent size. For an iCloud-only file this is the size of the file in the cloud.
    var logicalSize: Int64 = 0
    /// Bytes that the file system reserved on the disk.
    var allocatedSize: Int64 = 0
    /// Bytes that become free when the file is deleted. `nil` when the file system cannot tell.
    var privateSize: Int64?
    /// Hard links to this object. A folder can have them on Mac OS Extended disks.
    var linkCount: UInt32 = 1
    var fileID: UInt64 = 0
    var deviceID: Int32 = 0
    var modified: Int64 = 0
    var accessed: Int64 = 0
    /// The file's content is not on this disk (SF_DATALESS).
    var isDataless = false
    /// Another volume is mounted here, or an automounter owns this folder.
    var isMountPoint = false
    /// Files with the same non-zero identifier share all their blocks (APFS clones).
    var cloneID: UInt64 = 0
    /// The number of files with this clone identifier. Zero when the file system cannot tell.
    var cloneCount: UInt32 = 0
}

struct ReadFailure: Error {
    var code: Int32
}

/// Lists a directory together with the metadata of every entry.
///
/// A reader owns reusable buffers. Use one reader per thread.
protocol DirectoryReader: AnyObject {
    func read(path: String, _ body: (DirectoryEntry) -> Void) throws(ReadFailure)
    /// Reads the metadata of one object. Does not follow a symbolic link.
    func probe<Result>(path: String, _ body: (DirectoryEntry) -> Result) throws(ReadFailure) -> Result
}

enum DirectoryReaders {
    static func make(includePrivateSize: Bool) -> any DirectoryReader {
        #if canImport(Darwin)
        return BulkDirectoryReader(includePrivateSize: includePrivateSize)
        #else
        return PosixDirectoryReader()
        #endif
    }
}
