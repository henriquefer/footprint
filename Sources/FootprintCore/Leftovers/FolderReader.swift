import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Lists one folder at a time. Use one instance per thread, because it owns a reusable buffer.
final class FolderReader {
    struct Entry {
        let name: String
        let kind: EntryKind
        let allocated: Int64
        let modified: Date
    }

    private let reader = DirectoryReaders.make(includePrivateSize: false)

    /// The entries of a folder, sorted by name. Hidden entries are not included.
    func entries(of path: String) throws(ReadFailure) -> [Entry] {
        var result: [Entry] = []
        try reader.read(path: PathTools.resolvingSymbolicLinks(path)) { entry in
            guard entry.name.first != UInt8(ascii: ".") else { return }
            result.append(
                Entry(
                    name: String(decoding: entry.name, as: UTF8.self), kind: entry.kind,
                    allocated: entry.allocatedSize,
                    modified: Date(timeIntervalSince1970: Double(entry.modified))))
        }
        return result.sorted { $0.name < $1.name }
    }

    func entriesIfReadable(of path: String) -> [Entry] { (try? entries(of: path)) ?? [] }
}

/// What a path leads to, after every symbolic link.
enum PathTarget {
    case folder
    case file
    case missing
    /// The path is not readable, so nobody can tell if the item exists.
    case unknown

    init(_ path: String) {
        var info = stat()
        if stat(path, &info) == 0 {
            self = info.st_mode & S_IFMT == S_IFDIR ? .folder : .file
        } else {
            self = errno == ENOENT || errno == ENOTDIR ? .missing : .unknown
        }
    }
}

/// Finds items on an external disk that is not connected now. They look as if they do not exist.
enum MissingDisk {
    private static let maximumLinks = 8

    /// Returns `true` also when the path goes to such a disk through symbolic links.
    ///
    /// - Parameter root: The startup disk without a trailing slash. Empty on a real Mac.
    static func contains(_ path: String, root: String) -> Bool {
        var path = path
        for _ in 0..<maximumLinks {
            path = located(path, root: root)
            let parts = path.dropFirst(root.count).split(separator: "/")
            if parts.count > 1, parts[0].lowercased() == "volumes",
                !PathTools.exists("\(root)/Volumes/\(parts[1])")
            {
                return true
            }
            guard let target = replacingLastLink(in: path) else { return false }
            path = target
        }
        return false
    }

    /// The path on the startup disk. In a test the startup disk is an ordinary folder.
    static func located(_ path: String, root: String) -> String {
        root.isEmpty || path.hasPrefix(root + "/") ? path : root + path
    }

    /// Returns `nil` when the last part that exists is not a link.
    private static func replacingLastLink(in path: String) -> String? {
        var item = path
        while !PathTools.exists(item) {
            guard let slash = item.lastIndex(of: "/"), slash != item.startIndex else { return nil }
            item = String(item[..<slash])
        }
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: item)
        guard var target = link else { return nil }
        if !target.hasPrefix("/") { target = (item as NSString).deletingLastPathComponent + "/" + target }
        return target + path.dropFirst(item.count)
    }
}

enum PropertyListFile {
    static func dictionary(atPath path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let content = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return content as? [String: Any]
    }
}
