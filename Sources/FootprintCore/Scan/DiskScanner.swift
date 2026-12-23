import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ScanOptions: Sendable {
    /// Files smaller than this have no node of their own. Their size still counts in their folder.
    public var minimumNodeSize: Int64 = 64 * 1024
    /// Also ask the file system how much space a deletion would free. Slower.
    public var measuresReclaimable = false
    public var threadCount = ScanOptions.defaultThreadCount

    public init() {}

    /// Metadata reads wait on the SSD, so more threads than half of the cores do not help.
    public static let defaultThreadCount = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
}

public struct ScanProgress: Sendable {
    public var itemCount = 0
    public var allocated: Int64 = 0
    public var currentPath = ""

    public init() {}
}

public struct ScanResult: Sendable {
    public var tree: FileTree
    /// Bytes that become free when the scanned item is deleted. Blocks that a snapshot, a clone or
    /// a hard link outside the item still uses are not included. `nil` when it was not measured.
    public let reclaimable: Int64?
    public let unreadableCount: Int
    /// The first unreadable folders. The list has a size limit, the count does not.
    public let unreadablePaths: [String]
    /// Bytes that Finder counts more than once: extra hard links and APFS clones.
    public let sharedBytes: Int64
    public let duration: TimeInterval
    public let date: Date
}

public enum ScanError: Error, Equatable {
    case cannotOpen(path: String, code: Int32)
}

/// Walks a folder with several threads and builds a `FileTree`.
///
/// - Stays on one volume. It does not enter mount points.
/// - Does not follow symbolic links.
/// - Does not download iCloud files or folders.
public struct DiskScanner: Sendable {
    public var options: ScanOptions

    public init(options: ScanOptions = ScanOptions()) {
        self.options = options
    }

    /// Scans a folder, or measures a single file. Cancel the task to stop the scan.
    public func scan(
        _ path: String,
        progress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> ScanResult {
        try Task.checkCancellation()
        let session = try ScanSession(path: path, options: options, progress: progress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start { continuation.resume(with: $0) }
            }
        } onCancel: {
            session.cancel()
        }
    }
}

/// Shared state of one scan. `condition` protects every `var`.
private final class ScanSession: @unchecked Sendable {
    private struct WorkItem {
        var node: UInt32
        var path: String
    }

    private struct ObjectKey: Hashable {
        var device: Int32
        var identifier: UInt64
    }

    private struct LinkCount {
        var seen: UInt32
        var total: UInt32
        var privateSize: Int64
    }

    /// Everything that one thread found in one folder.
    private struct Batch {
        struct Shared {
            var node: Int?
            var key: ObjectKey
            var isClone: Bool
            var linkCount: UInt32
            var allocated: Int64
            var privateSize: Int64
        }

        var nodes: [FileTree.Node] = []
        var names: [UInt8] = []
        var folders: [(node: Int, path: String)] = []
        var shared: [Shared] = []
        var folded = Totals()
        var itemCount = 0
        var allocated: Int64 = 0
        var reclaimable: Int64 = 0

        mutating func reset() {
            nodes.removeAll(keepingCapacity: true)
            names.removeAll(keepingCapacity: true)
            folders.removeAll(keepingCapacity: true)
            shared.removeAll(keepingCapacity: true)
            folded = Totals()
            itemCount = 0
            allocated = 0
            reclaimable = 0
        }
    }

    private struct Totals {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var cloudOnly: Int64 = 0
        var shared: Int64 = 0
        var fileCount: UInt32 = 0
        var modified: UInt32 = 0
        var accessed: UInt32 = 0
    }

    private static let unreadablePathLimit = 500
    private static let progressInterval: TimeInterval = 0.1

    private let options: ScanOptions
    private let progressHandler: (@Sendable (ScanProgress) -> Void)?
    private let rootPath: String
    private let rootDevice: Int32
    private let startDate = Date()

    private let condition = NSCondition()
    private var queue: [WorkItem] = []
    private var activeWorkers = 0
    private var runningThreads = 0
    private var isCancelled = false
    private var nodes: ContiguousArray<FileTree.Node> = []
    private var names: ContiguousArray<UInt8> = []
    private var seenLinks: [ObjectKey: LinkCount] = [:]
    private var seenClones: Set<ObjectKey> = []
    private var sharedBytes: Int64 = 0
    private var reclaimable: Int64 = 0
    private var unreadableCount = 0
    private var unreadablePaths: [String] = []
    private var progress = ScanProgress()
    private var lastProgressDate = Date.distantPast
    private var completion: ((Result<ScanResult, any Error>) -> Void)?

    init(
        path: String,
        options: ScanOptions,
        progress: (@Sendable (ScanProgress) -> Void)?
    ) throws {
        self.options = options
        self.progressHandler = progress

        // Resolve a symbolic link in the starting path. The scan itself never follows links.
        let resolved = PathTools.resolvingSymbolicLinks(path)
        rootPath = resolved

        let reader = DirectoryReaders.make(includePrivateSize: options.measuresReclaimable)
        let root: (node: FileTree.Node, device: Int32, privateSize: Int64)
        do {
            root = try reader.probe(path: resolved) { entry in
                let node = Self.makeNode(entry, parent: 0, nameOffset: 0, isPackage: false)
                return (node, entry.deviceID, entry.privateSize ?? entry.allocatedSize)
            }
        } catch {
            throw ScanError.cannotOpen(path: resolved, code: error.code)
        }
        rootDevice = root.device
        nodes.append(root.node)
        if root.node.flags.contains(.directory) {
            if !root.node.flags.contains(.dataless) {
                queue.append(WorkItem(node: 0, path: resolved))
            }
        } else {
            reclaimable = root.privateSize
        }
    }

    func start(completion: @escaping (Result<ScanResult, any Error>) -> Void) {
        condition.lock()
        self.completion = completion
        runningThreads = max(1, options.threadCount)
        let threadCount = runningThreads
        condition.unlock()

        for index in 0..<threadCount {
            let thread = Thread { [self] in work() }
            thread.name = "Footprint scan \(index)"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    func cancel() {
        condition.lock()
        isCancelled = true
        queue.removeAll()
        condition.broadcast()
        condition.unlock()
    }

    // MARK: Worker

    private func work() {
        ThreadPolicy.preventSideEffects()
        let reader = DirectoryReaders.make(includePrivateSize: options.measuresReclaimable)
        var batch = Batch()

        while let item = nextItem() {
            batch.reset()
            var failure: ReadFailure?
            do {
                try reader.read(path: item.path) { entry in
                    collect(entry, in: item, into: &batch)
                }
            } catch {
                failure = collectOwnTrash(in: item, reader: reader, into: &batch) ? nil : error
            }
            commit(batch, item: item, failure: failure)
        }
        finishThread()
    }

    /// macOS does not let a person list the Trash of an external disk, because it holds one folder
    /// for each user. But the name of the person's own folder is known, and that folder is readable.
    private func collectOwnTrash(
        in item: WorkItem, reader: any DirectoryReader, into batch: inout Batch
    ) -> Bool {
        guard item.path.hasSuffix("/.Trashes") else { return false }
        let name = String(getuid())
        let entry = try? reader.probe(path: item.path + "/" + name) { $0 }
        guard var entry, entry.kind == .directory else { return false }
        Array(name.utf8).withUnsafeBytes { bytes in
            entry.name = bytes
            collect(entry, in: item, into: &batch)
        }
        return true
    }

    private func nextItem() -> WorkItem? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if isCancelled { return nil }
            if let item = queue.popLast() {
                activeWorkers += 1
                return item
            }
            if activeWorkers == 0 {
                condition.broadcast()
                return nil
            }
            condition.wait()
        }
    }

    private func collect(_ entry: DirectoryEntry, in item: WorkItem, into batch: inout Batch) {
        // A mounted volume or an automounter folder is not part of this volume.
        if entry.kind == .directory, entry.isMountPoint || entry.deviceID != rootDevice { return }

        batch.itemCount += 1
        let isDirectory = entry.kind == .directory
        let needsNode = isDirectory || max(entry.allocatedSize, entry.logicalSize) >= options.minimumNodeSize

        var nodeIndex: Int?
        if needsNode {
            let isPackage = isDirectory && PackageTypes.isPackage(nameBytes: entry.name)
            let node = Self.makeNode(
                entry, parent: item.node, nameOffset: UInt32(batch.names.count), isPackage: isPackage)
            nodeIndex = batch.nodes.count
            batch.nodes.append(node)
            batch.names.append(contentsOf: entry.name)
            if isDirectory, !entry.isDataless {
                let name = String(decoding: entry.name, as: UTF8.self)
                let path = item.path == "/" ? "/" + name : item.path + "/" + name
                batch.folders.append((batch.nodes.count - 1, path))
            }
        } else {
            batch.folded.allocated += entry.allocatedSize
            batch.folded.logical += entry.logicalSize
            batch.folded.cloudOnly += entry.isDataless ? entry.logicalSize : 0
            batch.folded.fileCount += 1
            batch.folded.modified = max(batch.folded.modified, UInt32(clamping: entry.modified))
            batch.folded.accessed = max(batch.folded.accessed, UInt32(clamping: entry.accessed))
        }

        guard !isDirectory else { return }
        batch.allocated += entry.allocatedSize
        let privateSize = entry.privateSize ?? entry.allocatedSize
        if entry.linkCount > 1 || entry.cloneID != 0 {
            let isClone = entry.linkCount <= 1
            batch.shared.append(
                Batch.Shared(
                    node: nodeIndex,
                    key: ObjectKey(
                        device: entry.deviceID, identifier: isClone ? entry.cloneID : entry.fileID),
                    isClone: isClone,
                    linkCount: entry.linkCount,
                    allocated: entry.allocatedSize,
                    privateSize: privateSize))
        } else {
            batch.reclaimable += privateSize
        }
    }

    private static func makeNode(
        _ entry: DirectoryEntry, parent: UInt32, nameOffset: UInt32, isPackage: Bool
    ) -> FileTree.Node {
        let isDirectory = entry.kind == .directory
        var flags: FileTree.Flags = []
        if isDirectory { flags.insert(.directory) }
        if isPackage { flags.insert(.package) }
        if entry.isDataless { flags.insert(.dataless) }
        if entry.kind == .symbolicLink { flags.insert(.symbolicLink) }

        var node = FileTree.Node(
            parent: parent, nameOffset: nameOffset, nameLength: UInt16(clamping: entry.name.count),
            flags: flags)
        node.modified = UInt32(clamping: entry.modified)
        if !isDirectory {
            // Opening a folder changes its access date, so only file access dates are useful.
            node.accessed = UInt32(clamping: entry.accessed)
            node.allocated = entry.allocatedSize
            node.logical = entry.logicalSize
            node.cloudOnly = entry.isDataless ? entry.logicalSize : 0
            node.fileCount = 1
        }
        return node
    }

    private func commit(_ found: Batch, item: WorkItem, failure: ReadFailure?) {
        var batch = found
        condition.lock()

        // Count shared blocks once: keep the first hard link or clone, set the others to zero.
        for shared in batch.shared where !isFirst(shared) {
            sharedBytes += shared.allocated
            batch.allocated -= shared.allocated
            if let node = shared.node {
                batch.nodes[node].allocated = 0
                batch.nodes[node].shared = shared.allocated
            } else {
                batch.folded.allocated -= shared.allocated
                batch.folded.shared += shared.allocated
            }
        }
        reclaimable += batch.reclaimable

        let firstChild = UInt32(nodes.count)
        let nameBase = UInt32(names.count)
        for var node in batch.nodes {
            node.nameOffset += nameBase
            nodes.append(node)
        }
        names.append(contentsOf: batch.names)

        let parent = Int(item.node)
        nodes[parent].firstChild = firstChild
        nodes[parent].childCount = UInt32(batch.nodes.count)
        nodes[parent].allocated += batch.folded.allocated
        nodes[parent].logical += batch.folded.logical
        nodes[parent].cloudOnly += batch.folded.cloudOnly
        nodes[parent].shared += batch.folded.shared
        nodes[parent].fileCount += batch.folded.fileCount
        nodes[parent].modified = max(nodes[parent].modified, batch.folded.modified)
        nodes[parent].accessed = max(nodes[parent].accessed, batch.folded.accessed)

        if failure != nil {
            nodes[parent].flags.insert(.unreadable)
            unreadableCount += 1
            if unreadablePaths.count < Self.unreadablePathLimit { unreadablePaths.append(item.path) }
        }
        if !isCancelled {
            for folder in batch.folders {
                queue.append(WorkItem(node: firstChild + UInt32(folder.node), path: folder.path))
            }
        }

        progress.itemCount += batch.itemCount
        progress.allocated += batch.allocated
        progress.currentPath = item.path
        var update: ScanProgress?
        if progressHandler != nil {
            let now = Date()
            if now.timeIntervalSince(lastProgressDate) >= Self.progressInterval {
                lastProgressDate = now
                update = progress
            }
        }

        activeWorkers -= 1
        if batch.folders.count == 1, activeWorkers > 0 {
            condition.signal()
        } else {
            condition.broadcast()
        }
        condition.unlock()

        if let update { progressHandler?(update) }
    }

    /// Records a hard link or a clone. Returns `true` when its blocks were not counted before.
    private func isFirst(_ shared: Batch.Shared) -> Bool {
        if shared.isClone {
            reclaimable += shared.privateSize
            return seenClones.insert(shared.key).inserted
        }
        if seenLinks[shared.key] != nil {
            seenLinks[shared.key]!.seen += 1
            return false
        }
        seenLinks[shared.key] = LinkCount(
            seen: 1, total: shared.linkCount, privateSize: shared.privateSize)
        return true
    }

    // MARK: Completion

    private func finishThread() {
        condition.lock()
        runningThreads -= 1
        guard runningThreads == 0, let completion else {
            condition.unlock()
            return
        }
        self.completion = nil
        let result: Result<ScanResult, any Error>
        if isCancelled {
            result = .failure(CancellationError())
        } else {
            result = .success(makeResult())
        }
        condition.unlock()
        completion(result)
    }

    private func makeResult() -> ScanResult {
        // Children come after their parent, so one reverse pass adds up all the totals.
        for index in stride(from: nodes.count - 1, to: 0, by: -1) {
            let node = nodes[index]
            let parent = Int(node.parent)
            nodes[parent].allocated += node.allocated
            nodes[parent].logical += node.logical
            nodes[parent].cloudOnly += node.cloudOnly
            nodes[parent].shared += node.shared
            nodes[parent].fileCount += node.fileCount
            nodes[parent].modified = max(nodes[parent].modified, node.modified)
            nodes[parent].accessed = max(nodes[parent].accessed, node.accessed)
        }

        // Blocks of a hard-linked file become free only when all its links are deleted.
        for link in seenLinks.values where link.seen >= link.total {
            reclaimable += link.privateSize
        }

        return ScanResult(
            tree: FileTree(rootPath: rootPath, nodes: nodes, names: names),
            reclaimable: options.measuresReclaimable ? reclaimable : nil,
            unreadableCount: unreadableCount,
            unreadablePaths: unreadablePaths,
            sharedBytes: sharedBytes,
            duration: Date().timeIntervalSince(startDate),
            date: startDate)
    }
}
