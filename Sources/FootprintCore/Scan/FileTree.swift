import Foundation

/// The result of a scan: a compact, read-optimized tree of folders and files.
///
/// The tree keeps one small record per node in a flat array. A node's children are contiguous and
/// always come after the node itself. This keeps millions of files in a small amount of memory and
/// makes totals a single reverse pass.
public struct FileTree: Sendable {
    public struct NodeID: Hashable, Sendable {
        let index: UInt32

        public static let root = NodeID(index: 0)
    }

    struct Flags: OptionSet, Sendable {
        let rawValue: UInt16

        static let directory = Flags(rawValue: 1 << 0)
        static let package = Flags(rawValue: 1 << 1)
        static let dataless = Flags(rawValue: 1 << 2)
        static let unreadable = Flags(rawValue: 1 << 3)
        static let removed = Flags(rawValue: 1 << 4)
        static let symbolicLink = Flags(rawValue: 1 << 5)
    }

    struct Node: Sendable {
        var parent: UInt32
        var firstChild: UInt32 = 0
        var childCount: UInt32 = 0
        var nameOffset: UInt32
        var nameLength: UInt16
        var flags: Flags
        var fileCount: UInt32 = 0
        var modified: UInt32 = 0
        var accessed: UInt32 = 0
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var cloudOnly: Int64 = 0
        var shared: Int64 = 0
    }

    /// One hard link or clone of a file that has more than one in the tree.
    struct SharedFile: Sendable {
        /// Files with the same number share their blocks.
        var group: UInt32
        /// The node of the file, or the node of its folder when the file is too small for a node.
        var node: UInt32
        var allocated: Int64
        /// The blocks of the group count in this node. In the other nodes they count as `shared`.
        var isCounted: Bool
    }

    /// A read-only view of one node.
    public struct Info: Sendable {
        /// Bytes on the disk. Hard links and APFS clones count once.
        public let allocated: Int64
        /// Apparent size, including content that is only in the cloud.
        public let logical: Int64
        /// Bytes that exist only in the cloud.
        public let cloudOnly: Int64
        /// Bytes that `allocated` leaves out, because another file with the same blocks counts them.
        public let shared: Int64
        public let fileCount: Int
        /// The latest change of the item or of anything inside it.
        public let modified: Date?
        /// The latest access to a file.
        public let accessed: Date?
        public let isDirectory: Bool
        /// A folder that Finder shows as one item, for example an app or a photo library.
        public let isPackage: Bool
        /// The folder's content was not readable, so its size is not known.
        public let isUnreadable: Bool
        /// The item itself is only in the cloud.
        public let isDataless: Bool
    }

    /// The scanned folder, as an absolute path.
    public let rootPath: String

    var nodes: ContiguousArray<Node>
    var names: ContiguousArray<UInt8>
    var sharedFiles: ContiguousArray<SharedFile>

    // MARK: Reading

    /// The number of nodes in the tree. Files below the size limit of the scan have no node.
    public var nodeCount: Int { nodes.count }

    public func info(_ id: NodeID) -> Info {
        let node = nodes[Int(id.index)]
        return Info(
            allocated: node.allocated,
            logical: node.logical,
            cloudOnly: node.cloudOnly,
            shared: node.shared,
            fileCount: Int(node.fileCount),
            modified: node.modified == 0 ? nil : Date(timeIntervalSince1970: Double(node.modified)),
            accessed: node.accessed == 0 ? nil : Date(timeIntervalSince1970: Double(node.accessed)),
            isDirectory: node.flags.contains(.directory),
            isPackage: node.flags.contains(.package),
            isUnreadable: node.flags.contains(.unreadable),
            isDataless: node.flags.contains(.dataless))
    }

    public func allocated(_ id: NodeID) -> Int64 { nodes[Int(id.index)].allocated }

    /// The file name. For the root, the whole path.
    public func name(of id: NodeID) -> String {
        guard id != .root else { return rootPath }
        return String(decoding: nameBytes(of: nodes[Int(id.index)]), as: UTF8.self)
    }

    public func path(of id: NodeID) -> String {
        guard id != .root else { return rootPath }
        var indices: [UInt32] = []
        var current = id.index
        while current != 0 {
            indices.append(current)
            current = nodes[Int(current)].parent
        }
        var path = rootPath == "/" ? "" : rootPath
        for index in indices.reversed() {
            path += "/"
            path += String(decoding: nameBytes(of: nodes[Int(index)]), as: UTF8.self)
        }
        return path
    }

    public func parent(of id: NodeID) -> NodeID? {
        id == .root ? nil : NodeID(index: nodes[Int(id.index)].parent)
    }

    /// The path from the root to the node, both included.
    public func ancestry(of id: NodeID) -> [NodeID] {
        var result = [id]
        while let parent = parent(of: result[result.count - 1]) { result.append(parent) }
        return result.reversed()
    }

    public func children(of id: NodeID) -> [NodeID] {
        childRange(of: id).compactMap { index in
            nodes[Int(index)].flags.contains(.removed) ? nil : NodeID(index: index)
        }
    }

    public func childrenBySize(of id: NodeID) -> [NodeID] {
        children(of: id).sorted { left, right in
            let a = nodes[Int(left.index)]
            let b = nodes[Int(right.index)]
            return (a.allocated, a.logical, right.index) > (b.allocated, b.logical, left.index)
        }
    }

    /// Files that were too small to get a node of their own, directly inside a folder.
    public func smallFiles(in id: NodeID) -> (count: Int, allocated: Int64) {
        let node = nodes[Int(id.index)]
        guard node.flags.contains(.directory) else { return (0, 0) }
        var count = Int(node.fileCount)
        var allocated = node.allocated
        for index in childRange(of: id) where !nodes[Int(index)].flags.contains(.removed) {
            count -= Int(nodes[Int(index)].fileCount)
            allocated -= nodes[Int(index)].allocated
        }
        return (max(0, count), max(0, allocated))
    }

    /// Finds the node for an absolute path. Returns `nil` for small files, which have no node.
    public func node(atPath path: String) -> NodeID? {
        let base = rootPath == "/" ? "" : rootPath
        if path == rootPath { return .root }
        guard path.hasPrefix(base + "/") else { return nil }
        var current = NodeID.root
        for component in path.dropFirst(base.count).split(separator: "/") {
            let wanted = Array(component.utf8)
            let live = childRange(of: current).filter { !nodes[Int($0)].flags.contains(.removed) }
            let match =
                live.first { nameBytes(of: nodes[Int($0)]).elementsEqual(wanted) }
                // One accented letter has two encodings, and the disk can use the other one.
                // `String` compares the letters, not the bytes.
                ?? (wanted.allSatisfy { $0 < 0x80 }
                    ? nil : live.first { name(of: NodeID(index: $0)) == component })
            guard let match else { return nil }
            current = NodeID(index: match)
        }
        return current
    }

    /// Finds the nodes for many paths. Reads each folder once, so a full folder stays fast.
    public func nodes(atPaths paths: [String]) -> [NodeID] {
        let groups = Dictionary(grouping: paths) { ($0 as NSString).deletingLastPathComponent }
        return groups.flatMap { parentPath, paths -> [NodeID] in
            guard paths.count > 8, let parent = node(atPath: parentPath) else {
                return paths.compactMap(node(atPath:))
            }
            let wanted = Set(paths.map { ($0 as NSString).lastPathComponent })
            return children(of: parent).filter { wanted.contains(name(of: $0)) }
        }
    }

    /// Visits every live node in top-down order. Return `false` to skip the node's descendants.
    func visit(_ body: (NodeID, Node) -> Bool) {
        var skipped = ContiguousArray(repeating: false, count: nodes.count)
        for index in nodes.indices {
            let node = nodes[index]
            if index != 0, skipped[Int(node.parent)] {
                skipped[index] = true
                continue
            }
            if node.flags.contains(.removed) || !body(NodeID(index: UInt32(index)), node) {
                skipped[index] = true
            }
        }
    }

    func nameBytes(of node: Node) -> ContiguousArray<UInt8>.SubSequence {
        let start = Int(node.nameOffset)
        return names[start..<start + Int(node.nameLength)]
    }

    private func childRange(of id: NodeID) -> Range<UInt32> {
        let node = nodes[Int(id.index)]
        return node.firstChild..<node.firstChild + node.childCount
    }

    // MARK: Updating

    /// Removes a node after its item left the disk. Every ancestor's total becomes smaller.
    public mutating func remove(_ id: NodeID) { remove([id]) }

    public mutating func remove(_ ids: [NodeID]) {
        for id in ids { removeNode(id) }
        countRemainingCopies()
    }

    private mutating func removeNode(_ id: NodeID) {
        let node = nodes[Int(id.index)]
        guard id != .root, !isRemoved(id.index) else { return }
        nodes[Int(id.index)].flags.insert(.removed)
        updateAncestors(of: id) { ancestor in
            ancestor.allocated -= node.allocated
            ancestor.logical -= node.logical
            ancestor.cloudOnly -= node.cloudOnly
            ancestor.shared -= node.shared
            ancestor.fileCount -= min(ancestor.fileCount, node.fileCount)
        }
    }

    /// The removed item can be the one that counted the blocks of a clone or a hard link. Then the
    /// blocks are still in use, so count them in another copy.
    private mutating func countRemainingCopies() {
        var uncounted: Set<UInt32> = []
        for index in sharedFiles.indices where sharedFiles[index].isCounted {
            guard isRemoved(sharedFiles[index].node) else { continue }
            sharedFiles[index].isCounted = false
            uncounted.insert(sharedFiles[index].group)
        }
        guard !uncounted.isEmpty else { return }
        for index in sharedFiles.indices where uncounted.contains(sharedFiles[index].group) {
            let file = sharedFiles[index]
            guard !isRemoved(file.node) else { continue }
            uncounted.remove(file.group)
            sharedFiles[index].isCounted = true
            updateBranch(from: file.node) { node in
                node.allocated += file.allocated
                node.shared -= file.allocated
            }
        }
    }

    private func isRemoved(_ index: UInt32) -> Bool {
        var current = index
        while current != 0 {
            let node = nodes[Int(current)]
            if node.flags.contains(.removed) { return true }
            current = node.parent
        }
        return false
    }

    /// Updates an item after its local copies were removed and only the cloud copies remain.
    public mutating func markCloudOnly(_ id: NodeID) {
        let before = nodes[Int(id.index)]
        markSubtreeCloudOnly(id)
        let after = nodes[Int(id.index)]
        updateAncestors(of: id) { ancestor in
            ancestor.allocated += after.allocated - before.allocated
            ancestor.cloudOnly += after.cloudOnly - before.cloudOnly
            ancestor.shared += after.shared - before.shared
        }
    }

    private mutating func markSubtreeCloudOnly(_ id: NodeID) {
        var pending = [id]
        while let current = pending.popLast() {
            nodes[Int(current.index)].allocated = 0
            nodes[Int(current.index)].cloudOnly = nodes[Int(current.index)].logical
            nodes[Int(current.index)].shared = 0
            if nodes[Int(current.index)].flags.contains(.directory) {
                pending += children(of: current)
            } else {
                nodes[Int(current.index)].flags.insert(.dataless)
            }
        }
    }

    private mutating func updateBranch(from index: UInt32, _ change: (inout Node) -> Void) {
        change(&nodes[Int(index)])
        updateAncestors(of: NodeID(index: index), change)
    }

    private mutating func updateAncestors(of id: NodeID, _ change: (inout Node) -> Void) {
        var current = id.index
        while current != 0 {
            current = nodes[Int(current)].parent
            change(&nodes[Int(current)])
        }
    }
}
