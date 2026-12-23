import Foundation
import FootprintCore
import Observation

/// One disk: its scan, and the place where the person looks at it.
@MainActor
@Observable
final class DiskModel: Identifiable {
    enum State {
        case idle
        case scanning(ScanProgress)
        case ready(Summary)
        case failed(String)
    }

    struct Summary {
        var date: Date
        var duration: TimeInterval
        var unreadableCount: Int
        var unreadablePaths: [String]
        var sharedBytes: Int64
    }

    nonisolated let id: VolumeInfo.ID
    var volume: VolumeInfo
    private(set) var state = State.idle
    private(set) var tree: FileTree?
    private(set) var usage: ContainerUsage?
    private(set) var snapshots: [LocalSnapshot] = []

    private(set) var folder = FileTree.NodeID.root
    /// The items of the open folder, largest first. Kept here, because the sort is slow for a folder
    /// with many items and the views need the order often.
    private(set) var children: [FileTree.NodeID] = []
    var selection: Set<FileTree.NodeID> = []

    /// Bytes that moved to the Trash after the scan. They are still in use.
    private var trashedBytes: Int64 = 0
    /// The part of the used space that no file explains, right after the scan.
    private var hiddenAfterScan: Int64?

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// The scan can have read an item before the app deleted it.
    @ObservationIgnored private var changesDuringScan: [Change] = []

    private struct Change {
        let action: FileAction
        let items: [ReviewItem]
    }

    init(volume: VolumeInfo) {
        id = volume.id
        self.volume = volume
    }

    var isScanning: Bool {
        if case .scanning = state { return true }
        return false
    }

    var scanDate: Date? {
        if case .ready(let summary) = state { return summary.date }
        return nil
    }

    // MARK: Scan

    func scan() {
        guard !isScanning else { return }
        let previousState = state
        state = .scanning(ScanProgress())
        changesDuringScan = []
        let path = volume.scanPath
        scanTask = Task {
            do {
                let result = try await DiskScanner().scan(path) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.isScanning else { return }
                        self.state = .scanning(progress)
                    }
                }
                finish(result)
            } catch is CancellationError {
                state = previousState
            } catch {
                state = .failed(Self.message(for: error))
            }
            scanTask = nil
            await loadUsage()
        }
    }

    func stop() {
        scanTask?.cancel()
    }

    private func finish(_ result: ScanResult) {
        let openPath = tree?.path(of: folder)
        tree = result.tree
        trashedBytes = 0
        hiddenAfterScan = nil
        openFolder(openPath.flatMap(result.tree.node(atPath:)) ?? .root)
        state = .ready(
            Summary(
                date: result.date, duration: result.duration,
                unreadableCount: result.unreadableCount, unreadablePaths: result.unreadablePaths,
                sharedBytes: result.sharedBytes))
        for change in changesDuringScan {
            // An app can already have made the item again.
            let items = change.items.filter { change.action == .removeDownload || !PathTools.exists($0.path) }
            applyToTree(Change(action: change.action, items: items))
        }
        changesDuringScan = []
    }

    private static func message(for error: any Error) -> String {
        guard case .cannotOpen(_, let code) = error as? ScanError else { return error.localizedDescription }
        return String(cString: strerror(code))
    }

    /// Reads the free space, the other volumes of the container and the snapshots again.
    func loadUsage() async {
        var usage: ContainerUsage?
        var snapshots: [LocalSnapshot] = []
        if volume.fileSystem == "APFS", !volume.deviceID.isEmpty {
            usage = await ContainerUsage.load(deviceID: volume.deviceID)
            snapshots = await SnapshotStore.list(mountPath: volume.mountPath)
        }
        // The commands stop when the task stops. Do not replace good values with nothing.
        guard !Task.isCancelled else { return }
        if let current = VolumeLister.volume(at: volume.mountPath) { volume = current }
        self.usage = usage
        self.snapshots = snapshots
        if tree != nil, hiddenAfterScan == nil { hiddenAfterScan = hiddenBytes }
    }

    func delete(_ snapshot: LocalSnapshot) async throws {
        try await SnapshotStore.delete(snapshot, mountPath: volume.mountPath)
        await loadUsage()
        // macOS frees the blocks in the background, so look again a little later.
        Task {
            try? await Task.sleep(for: .seconds(5))
            await loadUsage()
        }
    }

    // MARK: Navigation

    var canOpenParent: Bool { tree != nil && folder != .root }

    func open(_ node: FileTree.NodeID) {
        guard let tree, tree.info(node).isDirectory else { return }
        openFolder(node)
    }

    private func openFolder(_ node: FileTree.NodeID, selecting items: Set<FileTree.NodeID> = []) {
        folder = node
        children = tree?.childrenBySize(of: node) ?? []
        selection = items
    }

    func openParent() {
        guard let tree, let parent = tree.parent(of: folder) else { return }
        openFolder(parent, selecting: [folder])
    }

    /// Opens the folder that contains an item and selects the item.
    func show(_ node: FileTree.NodeID) {
        guard let tree else { return }
        openFolder(tree.parent(of: node) ?? .root, selecting: [node])
    }

    // MARK: Paths

    /// The path that Finder shows for a node.
    func path(of node: FileTree.NodeID) -> String {
        guard let tree else { return volume.mountPath }
        if node == .root { return volume.mountPath }
        return PathTools.userVisible(tree.path(of: node))
    }

    /// The path of an item in the scan. The opposite of `path(of:)`.
    private func scannedPath(_ path: String, in tree: FileTree) -> String {
        guard volume.kind == .startup, !path.isInside(tree.rootPath) else { return path }
        return tree.rootPath + path
    }

    // MARK: Changes on the disk

    /// Updates the scan after the app changed items on the disk.
    func apply(_ action: FileAction, to items: [ReviewItem]) {
        let change = Change(action: action, items: items)
        if isScanning { changesDuringScan.append(change) }
        applyToTree(change)
    }

    private func applyToTree(_ change: Change) {
        guard let before = tree else { return }
        let nodes = before.nodes(atPaths: change.items.map { scannedPath($0.path, in: before) })
            .filter { $0 != .root }
        guard !nodes.isEmpty else { return }

        if change.action == .removeDownload {
            nodes.forEach { tree?.markCloudOnly($0) }
            return openFolder(folder, selecting: selection)
        }
        tree?.remove(nodes)
        if change.action == .moveToTrash, let tree {
            trashedBytes += before.allocated(.root) - tree.allocated(.root)
        }
        // Leave a folder that no longer exists.
        let steps = before.ancestry(of: folder)
        if let gone = steps.firstIndex(where: Set(nodes).contains) {
            openFolder(steps[max(0, gone - 1)])
        } else {
            openFolder(folder, selecting: selection.subtracting(nodes))
        }
    }

    // MARK: Space

    struct Segment: Identifiable {
        enum Kind: Int {
            case files, system, swap, hidden, otherVolumes
        }

        var id: Int { kind.rawValue }
        let kind: Kind
        let title: String
        let explanation: String
        let bytes: Int64
    }

    /// The container of the volume, when the bar shows the whole container.
    private var container: ContainerUsage? {
        // A volume with a quota reports the quota as its capacity. Then the other volumes of the
        // container do not fit in the bar.
        guard let usage, usage.capacity <= volume.capacity + volume.capacity / 100 else { return nil }
        return usage
    }

    /// The numbers of this volume alone, without the rest of its container.
    private var ownUsage: Int64? {
        usage?.volumes.first { $0.deviceID == volume.deviceID }?.used
    }

    private var usedBytes: Int64 {
        container == nil ? ownUsage ?? volume.used : volume.used
    }

    private func bytes(of roles: Set<ContainerUsage.Volume.Role>) -> Int64 {
        (container?.volumes ?? []).filter { roles.contains($0.role) && $0.deviceID != volume.deviceID }
            .reduce(0) { $0 + $1.used }
    }

    /// Used space that neither the scan nor another volume explains.
    private var hiddenBytes: Int64 {
        guard let tree else { return 0 }
        let others = bytes(of: [.system, .preboot, .recovery, .update, .virtualMemory, .data, .other])
        return max(0, usedBytes - tree.allocated(.root) - others)
    }

    /// Items that moved to the Trash are no longer in the scan, but the disk still holds them. The
    /// growth of the hidden part limits the number, so it is right again when the Trash is empty.
    private var bytesInTrash: Int64 {
        min(trashedBytes, max(0, hiddenBytes - (hiddenAfterScan ?? 0)))
    }

    /// Divides the used space of the disk into parts that a person can understand.
    var segments: [Segment] {
        let scanned = tree.map { $0.allocated(.root) + bytesInTrash }
        let files = min(scanned ?? ownUsage ?? usedBytes, usedBytes)
        let isNetwork = volume.kind == .network
        var result: [Segment] = []

        // A part that is too small to see only makes the legend longer.
        let smallest = volume.capacity / 2000
        func add(_ kind: Segment.Kind, _ title: String, _ bytes: Int64, _ explanation: String) {
            if bytes > smallest {
                result.append(Segment(kind: kind, title: title, explanation: explanation, bytes: bytes))
            }
        }

        if isNetwork, scanned == nil {
            add(
                .files, "Used on the Server", files,
                "The server reports this number. It can include other shares on the same disk.")
        } else {
            add(
                .files, volume.kind == .startup ? "Apps and Files" : "Files", files,
                "Everything that the scan can see. Copies that share the same blocks count once.")
        }
        add(
            .system, "macOS", bytes(of: [.system, .preboot, .recovery, .update]),
            "The system itself, its start-up files and its recovery system. You cannot delete it.")
        add(
            .swap, "Memory on Disk", bytes(of: [.virtualMemory]),
            "Swap files and the sleep image. A restart makes them small again.")
        add(
            .otherVolumes, "Other Volumes", bytes(of: [.data, .other]),
            "Other volumes that share the free space of this disk.")
        if scanned != nil {
            let hidden = hiddenBytes - bytesInTrash
            if isNetwork {
                add(
                    .hidden, "Other Data on the Server", hidden,
                    "Space that other shares or other people use on the same disk of the server.")
            } else {
                add(
                    .hidden, "Snapshots and Protected Data", hidden,
                    """
                    Space that is in use, but not by a file that the scan can see: deleted files that a \
                    snapshot keeps, folders without permission, and file system data.
                    """)
            }
        }
        return result
    }
}
