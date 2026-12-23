import FootprintCore
import Foundation
import Observation

/// One item that the person wants to delete.
struct ReviewItem: Identifiable, Hashable {
    var id: String { path }
    /// The path that Finder shows.
    let path: String
    var allocated: Int64
    /// The date of the scan that found the item. `nil` when later changes do not matter.
    var scanDate: Date?
    /// The item is already in a Trash folder.
    var isInTrash = false
    /// A clearer name than the file name, for example the app that owns a folder named "Caches".
    var title: String?

    var name: String { title ?? (path as NSString).lastPathComponent }
}

/// Collects what the person must know before a deletion.
@MainActor
@Observable
final class ReviewModel: Identifiable {
    struct Row: Identifiable {
        var id: String { item.path }
        var item: ReviewItem
        let verdict: DeletionPolicy.Verdict
        /// iCloud keeps the item, so macOS can remove only the local copy.
        let isInICloud: Bool
        /// The item is not the same as in the scan.
        var hasChanged = false
        var isBlocked: Bool {
            if case .blocked = verdict { return true }
            return false
        }
    }

    private(set) var rows: [Row]
    /// Bytes that become free at once with a permanent deletion. `nil` while the app measures them.
    private(set) var reclaimable: Int64?
    private(set) var isWorking = false

    @ObservationIgnored private let volumes: [VolumeInfo]

    init(items: [ReviewItem], policy: DeletionPolicy, volumes: [VolumeInfo]) {
        self.volumes = volumes
        rows = items
            .sorted { $0.allocated > $1.allocated }
            .map { item in
                var item = item
                item.isInTrash = item.isInTrash || policy.isInTrash(item.path)
                return Row(
                    item: item, verdict: policy.verdict(for: item.path),
                    isInICloud: policy.isInICloud(item.path),
                    // Look at once, because the measurement of a large folder takes longer.
                    hasChanged: Self.hasChanged(item, modified: Self.modificationDate(of: item)))
            }
    }

    var allowed: [ReviewItem] { rows.filter { !$0.isBlocked }.map(\.item) }
    var allocated: Int64 { allowed.reduce(0) { $0 + $1.allocated } }

    /// Items in the Trash cannot move to the Trash again.
    var canMoveToTrash: Bool { !allowed.isEmpty && !allowed.contains(where: \.isInTrash) }

    var hasSyncedItems: Bool { rows.contains { $0.verdict == .caution(.syncedWithCloud) } }

    var iCloudItems: [ReviewItem] {
        rows.filter { $0.isInICloud && !$0.isBlocked && !$0.item.isInTrash }.map(\.item)
    }

    /// Asks the file system what the deletion really frees. Blocks that a clone, a hard link or a
    /// snapshot still uses do not become free.
    func measure() async {
        let paths = FileActions.withoutNestedPaths(allowed.map(\.path))
        guard let size = try? await DiskScanner().measureReclaimable(paths) else { return }
        // Blocks of clones that go away together become free, unless a snapshot also uses them.
        let hasSnapshots = size.sharedInside > 0 ? await hasSnapshots(of: paths) : false
        guard !Task.isCancelled, !isWorking else { return }

        for index in rows.indices {
            guard let current = size.items[rows[index].item.path],
                Self.hasChanged(rows[index].item, modified: current.modified)
            else { continue }
            rows[index].hasChanged = true
            rows[index].item.allocated = current.allocated
        }
        reclaimable = size.certain + (hasSnapshots ? 0 : size.sharedInside)
    }

    private func hasSnapshots(of paths: [String]) async -> Bool {
        for volume in volumes where volume.fileSystem == "APFS" {
            guard paths.contains(where: volume.contains) else { continue }
            if await !SnapshotStore.list(mountPath: volume.mountPath).isEmpty { return true }
        }
        return false
    }

    private static func hasChanged(_ item: ReviewItem, modified: Date?) -> Bool {
        guard let scanDate = item.scanDate, let modified else { return false }
        return modified > scanDate
    }

    private static func modificationDate(of item: ReviewItem) -> Date? {
        guard item.scanDate != nil else { return nil }
        var info = stat()
        guard lstat(item.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
    }

    func perform(_ action: FileAction, in model: AppModel) async {
        guard !isWorking else { return }
        isWorking = true
        await model.perform(action, on: action == .removeDownload ? iCloudItems : allowed)
        isWorking = false
    }
}

extension VolumeInfo {
    /// Returns `true` for an item that is on this volume and not on a disk that is mounted in it.
    func contains(_ path: String) -> Bool {
        mountPath == "/" ? !path.hasPrefix("/Volumes/") : path.isInside(mountPath)
    }
}
