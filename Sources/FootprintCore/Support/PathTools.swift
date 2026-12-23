import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum PathTools {
    /// The mount point of the writable half of the startup disk.
    public static let dataVolume = "/System/Volumes/Data"

    /// The absolute path with every symbolic link resolved. Returns the input when it does not exist.
    public static func resolvingSymbolicLinks(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Resolves links in the parent folders, but keeps the last component.
    ///
    /// Use it for an item that will be deleted: the deletion acts on the link, not on its target.
    public static func resolvingParent(of path: String) -> String {
        let trimmed = removingTrailingSlashes(path)
        guard trimmed != "/", let slash = trimmed.lastIndex(of: "/") else { return trimmed }
        let parent = slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
        let name = trimmed[trimmed.index(after: slash)...]
        if name == "." || name == ".." || name.isEmpty { return resolvingSymbolicLinks(trimmed) }
        let resolved = resolvingSymbolicLinks(parent)
        return resolved == "/" ? "/\(name)" : "\(resolved)/\(name)"
    }

    /// Converts `/System/Volumes/Data/Users/me` to `/Users/me`.
    ///
    /// macOS shows one startup disk, but it has two volumes. Links join them, so many folders have
    /// two paths. The short path is the one that people and other apps know.
    public static func userVisible(_ path: String) -> String {
        guard path.hasPrefix(dataVolume + "/") else { return path }
        let short = String(path.dropFirst(dataVolume.count))
        return identity(short) == identity(path) && identity(path) != nil ? short : path
    }

    public static func removingTrailingSlashes(_ path: String) -> String {
        var result = Substring(path)
        while result.count > 1, result.hasSuffix("/") { result = result.dropLast() }
        return String(result)
    }

    public static func exists(_ path: String) -> Bool { identity(path) != nil }

    /// Returns `true` when `path` is `folder` or is inside it. Ignores case, as APFS does.
    public static func contains(folder: String, path: String) -> Bool {
        let folder = comparable(folder)
        let path = comparable(path)
        return path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    /// A form of the path for comparisons on a case-insensitive file system.
    static func comparable(_ path: String) -> String {
        removingTrailingSlashes(path).precomposedStringWithCanonicalMapping.lowercased()
    }

    private struct Identity: Equatable {
        var device: Int64
        var inode: UInt64
    }

    private static func identity(_ path: String) -> Identity? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Identity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }
}
