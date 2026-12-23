import Foundation

public enum FileCategory: String, CaseIterable, Sendable {
    case video = "Videos"
    case audio = "Audio"
    case image = "Images"
    case archive = "Archives"
    case diskImage = "Disk Images"
    case document = "Documents"
    case virtualMachine = "Virtual Machines"
    case application = "Apps"
    case library = "Libraries"
    case other = "Other"

    public init(fileName: String) {
        let suffix = (fileName as NSString).pathExtension.lowercased()
        self = Self.byExtension[suffix] ?? .other
    }

    private static let byExtension: [String: FileCategory] = {
        let groups: [FileCategory: String] = [
            .video: "mov mp4 m4v mkv avi wmv webm flv mpg mpeg mts m2ts ts mxf braw r3d insv 3gp vob",
            .audio: "mp3 m4a wav aif aiff flac aac ogg opus caf m4b wma alac dsf",
            .image: "jpg jpeg png heic heif tif tiff gif raw dng cr2 cr3 nef arw raf orf rw2 psd psb ai svg webp exr",
            .archive: "zip tar gz tgz bz2 tbz xz txz 7z rar zst lz4 cpio ipsw",
            .diskImage: "dmg iso pkg mpkg img cdr toast sparseimage",
            .document: "pdf doc docx xls xlsx ppt pptx pages numbers key epub mobi csv txt rtf rtfd odt ods",
            .virtualMachine: "vmdk vdi qcow2 vhd vhdx hdd pvm vmwarevm utm vbox",
            .application: "app",
            .library: "photoslibrary photolibrary aplibrary musiclibrary tvlibrary imovielibrary fcpbundle lrlibrary lrdata lrcat sparsebundle backupbundle logicx band",
        ]
        var result: [String: FileCategory] = [:]
        for (category, extensions) in groups {
            for name in extensions.split(separator: " ") { result[String(name)] = category }
        }
        return result
    }()
}

/// A file, or a package that Finder shows as one file.
public struct LargeFile: Identifiable, Hashable, Sendable {
    public let node: FileTree.NodeID
    public let name: String
    public let path: String
    public let allocated: Int64
    public let logical: Int64
    public let modified: Date?
    public let accessed: Date?
    public let category: FileCategory

    /// The path, because the number of a node changes with each scan.
    public var id: String { path }

    /// The latest use that the file system knows about.
    public var lastUsed: Date? {
        guard let accessed, let modified else { return accessed ?? modified }
        return max(accessed, modified)
    }
}

extension FileTree {
    /// Lists the items that use the most space, largest first.
    ///
    /// Counts a package, such as an app or a photo library, as one item. Its parts are not listed,
    /// because the deletion of one part breaks the package.
    ///
    /// - Parameter isIncluded: Filters the items before the limit applies.
    public func largestFiles(
        minimumSize: Int64, limit: Int = 1000, where isIncluded: (LargeFile) -> Bool = { _ in true }
    ) -> [LargeFile] {
        var candidates: [(id: NodeID, allocated: Int64)] = []
        visit { id, node in
            let isPackage = node.flags.contains(.package)
            let isFile = !node.flags.contains(.directory)
            guard node.allocated >= minimumSize else { return false }
            if isFile || isPackage {
                candidates.append((id, node.allocated))
                return false
            }
            return true
        }
        candidates.sort { ($0.allocated, $1.id.index) > ($1.allocated, $0.id.index) }
        var files: [LargeFile] = []
        for candidate in candidates {
            guard files.count < limit else { break }
            let file = largeFile(candidate.id)
            if isIncluded(file) { files.append(file) }
        }
        return files
    }

    private func largeFile(_ id: NodeID) -> LargeFile {
        let info = info(id)
        let name = name(of: id)
        return LargeFile(
            node: id, name: name, path: path(of: id), allocated: info.allocated,
            logical: info.logical, modified: info.modified, accessed: info.accessed,
            category: FileCategory(fileName: name))
    }
}
