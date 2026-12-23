import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ScanOptions: Sendable {
    /// Files smaller than this have no node of their own. Their size still counts in their folder.
    public var minimumNodeSize: Int64 = 64 * 1024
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
    public let unreadableCount: Int
    /// The first unreadable folders. The list has a size limit, the count does not.
    public let unreadablePaths: [String]
    /// Bytes that Finder counts more than once: extra hard links and APFS clones.
    public let sharedBytes: Int64
    public let duration: TimeInterval
    public let date: Date
}

/// The bytes that become free when some items are deleted.
public struct ReclaimableSize: Sendable, Equatable {
    /// One of the measured items, as it is on the disk now.
    public struct Item: Sendable, Equatable {
        public var allocated: Int64
        /// The latest change of the item or of anything inside it.
        public var modified: Date?
    }

    /// The items by path. An item that no longer exists is missing.
    public var items: [String: Item] = [:]
    /// Blocks that nothing else uses. Blocks that a snapshot, a clone or a hard link outside the
    /// items still uses are not included.
    public var certain: Int64 = 0
    /// Blocks that only clones inside the items share. They also become free, unless the volume has
    /// a snapshot: the file system does not tell if a snapshot uses them.
    public var sharedInside: Int64 = 0

    public init() {}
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
        let session = ScanSession(start: .folder(path), options: options, progress: progress)
        return try await run(session).makeResult()
    }

    /// Asks the file system how much space the deletion of all these items together frees.
    ///
    /// The items can be on different volumes. One must not be inside another.
    public func measureReclaimable(_ paths: [String]) async throws -> ReclaimableSize {
        try Task.checkCancellation()
        var options = options
        options.minimumNodeSize = .max
        let session = ScanSession(start: .items(paths), options: options, progress: nil)
        return try await run(session).makeReclaimableSize()
    }

    private func run(_ session: ScanSession) async throws -> ScanSession {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.run { continuation.resume(with: $0) }
            }
        } onCancel: {
            session.cancel()
        }
        return session
    }
}

/// Shared state of one scan. `condition` protects every `var`.
private final class ScanSession: @unchecked Sendable {
    enum Start {
        case folder(String)
        /// Measures what the deletion of these items frees.
        case items([String])
    }

    private struct WorkItem {
        var node: UInt32
        var path: String
        var device: Int32
    }

    private struct ObjectKey: Hashable {
        var device: Int32
        var identifier: UInt64
        var isClone: Bool
    }

    /// The hard links of one file, or the clones of one file.
    private struct SharedGroup {
        var index: UInt32
        var isClone: Bool
        var allocated: Int64
        var seen: UInt32 = 0
        var total: UInt32
        /// For hard links the private size of the file. For clones the sum of all private sizes.
        var privateSize: Int64 = 0
    }

    /// Everything that one thread found in one folder.
    private struct Batch {
        struct Shared {
            var node: Int?
            var key: ObjectKey
            var total: UInt32
            var allocated: Int64
            var privateSize: Int64
        }

        var nodes: [FileTree.Node] = []
        var names: [UInt8] = []
        /// `link` is set for a folder that can have hard links.
        var folders: [(node: Int, path: String, link: ObjectKey?)] = []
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
    private let start: Start
    private let measuresReclaimable: Bool
    private var rootPath = ""
    /// The items of a measurement. Each has one node, in the same order.
    private var measuredPaths: [String] = []
    private let startDate = Date()

    private let condition = NSCondition()
    private var queue: [WorkItem] = []
    private var activeWorkers = 0
    private var runningThreads = 0
    private var isCancelled = false
    private var nodes: ContiguousArray<FileTree.Node> = []
    private var names: ContiguousArray<UInt8> = []
    private var sharedGroups: [ObjectKey: SharedGroup] = [:]
    private var sharedFiles: ContiguousArray<FileTree.SharedFile> = []
    private var seenFolders: Set<ObjectKey> = []
    private var sharedBytes: Int64 = 0
    private var reclaimable: Int64 = 0
    private var unreadableCount = 0
    private var unreadablePaths: [String] = []
    private var progress = ScanProgress()
    private var lastProgressDate = Date.distantPast
    private var completion: ((Result<Void, any Error>) -> Void)?

    init(start: Start, options: ScanOptions, progress: (@Sendable (ScanProgress) -> Void)?) {
        self.start = start
        self.options = options
        self.progressHandler = progress
        if case .items = start { measuresReclaimable = true } else { measuresReclaimable = false }
    }

    /// The first thread opens the starting point, because a disk can block even this step.
    func run(completion: @escaping (Result<Void, any Error>) -> Void) {
        condition.lock()
        self.completion = completion
        condition.unlock()

        startThread(0) { [self] in
            do {
                switch start {
                case .folder(let path): try openFolder(path)
                case .items(let paths): openItems(paths)
                }
            } catch {
                return complete(.failure(error))
            }
            condition.lock()
            runningThreads = max(1, options.threadCount)
            let threadCount = runningThreads
            condition.unlock()
            for index in 1..<threadCount { startThread(index) { [self] in work() } }
            work()
        }
    }

    private func startThread(_ index: Int, _ body: @escaping @Sendable () -> Void) {
        let thread = Thread {
            ThreadPolicy.preventSideEffects()
            body()
        }
        thread.name = "Footprint scan \(index)"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func openFolder(_ path: String) throws {
        // Resolve a symbolic link in the starting path. The scan itself never follows links.
        let path = PathTools.resolvingSymbolicLinks(path)
        let root: (node: FileTree.Node, device: Int32)
        do {
            root = try DirectoryReaders.make(includePrivateSize: false).probe(path: path) { entry in
                (Self.makeNode(entry, parent: 0, nameOffset: 0, isPackage: false), entry.deviceID)
            }
        } catch {
            throw ScanError.cannotOpen(path: path, code: error.code)
        }
        rootPath = path
        nodes.append(root.node)
        if root.node.flags.contains(.directory), !root.node.flags.contains(.dataless) {
            queue.append(WorkItem(node: 0, path: path, device: root.device))
        }
    }

    /// Puts all the items in one folder that exists only in memory. So links and clones across the
    /// items count together.
    private func openItems(_ paths: [String]) {
        nodes.append(FileTree.Node(parent: 0, nameOffset: 0, nameLength: 0, flags: .directory))
        let reader = DirectoryReaders.make(includePrivateSize: true)
        var batch = Batch()
        for path in paths {
            // An item can disappear before this step. It frees nothing then.
            let entry = try? reader.probe(path: path) { $0 }
            guard var entry, !entry.isMountPoint else { continue }
            measuredPaths.append(path)
            let folder = WorkItem(
                node: 0, path: (path as NSString).deletingLastPathComponent, device: entry.deviceID)
            Array((path as NSString).lastPathComponent.utf8).withUnsafeBytes { bytes in
                entry.name = bytes
                collect(entry, in: folder, into: &batch)
            }
        }
        activeWorkers = 1
        commit(batch, item: WorkItem(node: 0, path: "", device: 0), failure: nil)
    }

    func cancel() {
        condition.lock()
        isCancelled = true
        queue.removeAll()
        condition.broadcast()
        condition.unlock()
        // Do not wait for the threads. A network disk that does not answer can block them for long.
        complete(.failure(CancellationError()))
    }

    // MARK: Worker

    private func work() {
        let reader = DirectoryReaders.make(includePrivateSize: measuresReclaimable)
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
        if entry.kind == .directory, entry.isMountPoint || entry.deviceID != item.device { return }

        batch.itemCount += 1
        let isDirectory = entry.kind == .directory
        let isMeasuredItem = measuresReclaimable && item.node == 0
        let needsNode = isDirectory || isMeasuredItem
            || max(entry.allocatedSize, entry.logicalSize) >= options.minimumNodeSize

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
                let link = entry.linkCount > 1
                    ? ObjectKey(device: entry.deviceID, identifier: entry.fileID, isClone: false) : nil
                batch.folders.append((batch.nodes.count - 1, path, link))
            }
        } else {
            batch.folded.allocated += entry.allocatedSize
            batch.folded.logical = clampedSum(batch.folded.logical, entry.logicalSize)
            if entry.isDataless {
                batch.folded.cloudOnly = clampedSum(batch.folded.cloudOnly, entry.logicalSize)
            }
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
                        device: entry.deviceID, identifier: isClone ? entry.cloneID : entry.fileID,
                        isClone: isClone),
                    total: isClone ? entry.cloneCount : entry.linkCount,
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
        let firstChild = UInt32(nodes.count)

        // Count shared blocks once: keep the first hard link or clone, set the others to zero.
        for shared in batch.shared {
            let node = shared.node.map { firstChild + UInt32($0) } ?? item.node
            guard !isFirst(shared, node: node) else { continue }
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
        nodes[parent].logical = clampedSum(nodes[parent].logical, batch.folded.logical)
        nodes[parent].cloudOnly = clampedSum(nodes[parent].cloudOnly, batch.folded.cloudOnly)
        nodes[parent].shared += batch.folded.shared
        nodes[parent].fileCount += batch.folded.fileCount
        nodes[parent].modified = max(nodes[parent].modified, batch.folded.modified)
        nodes[parent].accessed = max(nodes[parent].accessed, batch.folded.accessed)

        if let failure, [ENOENT, ENOTDIR, ELOOP].contains(failure.code), item.node != 0 {
            // Another program deleted the folder during the scan.
            nodes[parent].flags.insert(.removed)
        } else if failure != nil {
            nodes[parent].flags.insert(.unreadable)
            unreadableCount += 1
            if unreadablePaths.count < Self.unreadablePathLimit { unreadablePaths.append(item.path) }
        }
        if !isCancelled {
            for folder in batch.folders {
                // Old Time Machine disks have hard links to folders. Read each folder once.
                if let link = folder.link, !seenFolders.insert(link).inserted { continue }
                queue.append(
                    WorkItem(
                        node: firstChild + UInt32(folder.node), path: folder.path, device: item.device))
            }
        }

        progress.itemCount += batch.itemCount
        progress.allocated += batch.allocated
        progress.currentPath = item.path
        var update: ScanProgress?
        if progressHandler != nil, !isCancelled {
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
    private func isFirst(_ shared: Batch.Shared, node: UInt32) -> Bool {
        let isClone = shared.key.isClone
        let new = SharedGroup(
            index: UInt32(sharedGroups.count), isClone: isClone, allocated: shared.allocated,
            total: shared.total)
        var group = sharedGroups[shared.key] ?? new
        group.seen += 1
        group.privateSize = isClone ? group.privateSize + shared.privateSize : shared.privateSize
        sharedGroups[shared.key] = group
        sharedFiles.append(
            FileTree.SharedFile(
                group: group.index, node: node, allocated: shared.allocated,
                isCounted: group.seen == 1))
        return group.seen == 1
    }

    // MARK: Completion

    private func finishThread() {
        condition.lock()
        runningThreads -= 1
        let isLast = runningThreads == 0
        condition.unlock()
        // After a cancellation the completion was already called.
        if isLast { complete(.success(())) }
    }

    private func complete(_ result: Result<Void, any Error>) {
        condition.lock()
        let completion = completion
        self.completion = nil
        condition.unlock()
        completion?(result)
    }

    /// Call this only after the scan is complete. No thread uses the state then.
    func makeReclaimableSize() -> ReclaimableSize {
        var size = ReclaimableSize()
        size.certain = reclaimable
        for group in sharedGroups.values {
            let isComplete = group.total > 0 && group.seen >= group.total
            if group.isClone {
                size.certain += group.privateSize
                if isComplete { size.sharedInside += max(0, group.allocated - group.privateSize) }
            } else if isComplete {
                // The blocks become free only when all links of the file are deleted.
                size.certain += group.privateSize
            }
        }
        let tree = makeResult().tree
        for (offset, path) in measuredPaths.enumerated() {
            let node = FileTree.NodeID(index: UInt32(offset + 1))
            guard !tree.nodes[offset + 1].flags.contains(.removed) else { continue }
            let info = tree.info(node)
            size.items[path] = ReclaimableSize.Item(allocated: info.allocated, modified: info.modified)
        }
        return size
    }

    /// Call this only after the scan is complete. No thread uses the state then.
    func makeResult() -> ScanResult {
        // Children come after their parent, so one reverse pass adds up all the totals.
        for index in stride(from: nodes.count - 1, to: 0, by: -1) {
            let node = nodes[index]
            guard !node.flags.contains(.removed) else { continue }
            let parent = Int(node.parent)
            nodes[parent].allocated += node.allocated
            nodes[parent].logical = clampedSum(nodes[parent].logical, node.logical)
            nodes[parent].cloudOnly = clampedSum(nodes[parent].cloudOnly, node.cloudOnly)
            nodes[parent].shared += node.shared
            nodes[parent].fileCount += node.fileCount
            nodes[parent].modified = max(nodes[parent].modified, node.modified)
            nodes[parent].accessed = max(nodes[parent].accessed, node.accessed)
        }

        // A file that shares its blocks only with files outside the scan needs no record.
        var memberCounts = ContiguousArray<UInt32>(repeating: 0, count: sharedGroups.count)
        for group in sharedGroups.values { memberCounts[Int(group.index)] = group.seen }
        let sharedFiles = sharedFiles.filter { memberCounts[Int($0.group)] > 1 }

        return ScanResult(
            tree: FileTree(
                rootPath: rootPath, nodes: nodes, names: names, sharedFiles: ContiguousArray(sharedFiles)),
            unreadableCount: unreadableCount,
            unreadablePaths: unreadablePaths,
            sharedBytes: sharedBytes,
            duration: Date().timeIntervalSince(startDate),
            date: startDate)
    }
}

/// Sparse files can have an apparent size near the limit of `Int64`, so their sum can be too large.
private func clampedSum(_ first: Int64, _ second: Int64) -> Int64 {
    let (sum, overflow) = first.addingReportingOverflow(max(0, second))
    return overflow ? .max : sum
}
