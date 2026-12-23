import Foundation

#if canImport(Darwin)
import Darwin
#endif

public struct CleanupReport: Sendable {
    /// Largest first. Categories without items are not included.
    public var categories: [CleanupCategory]
    /// Folders that the app could not read, so the report can be incomplete.
    public var unreadablePaths: [String]
}

/// Finds known kinds of data that are normally safe or useful to clean.
///
/// It only reads. No item appears twice, and every item passes `DeletionPolicy`.
public struct CleanupScanner: Sendable {
    /// Items below these sizes are not worth the attention of a person.
    struct Limits: Sendable {
        /// Also for the folders of tools.
        var appCache: Int64 = 1_000_000
        var projectDependency: Int64 = 20_000_000
        var oldDownload: Int64 = 100_000_000
        var oldDownloadAge: TimeInterval = 90 * 86_400
        var incompleteDownloadAge: TimeInterval = 86_400
    }

    private struct Measured: Sendable {
        var candidate: CleanupCandidate
        var allocated: Int64 = 0
        var modified: Date?
        var accessed: Date?
        var unreadable: [String] = []
    }

    private static let concurrentScans = 4

    private let home: String
    private let volumes: [VolumeInfo]
    private let userID: UInt32
    var limits = Limits()
    var applications = "/Applications"
    /// Dates that only macOS knows: when the item arrived in its folder, and when a person opened it.
    /// An unzipped item can have old file dates, and APFS does not record every access.
    var usageDates: @Sendable (String) -> [Date] = CleanupScanner.systemUsageDates

    public init(home: String, volumes: [VolumeInfo], userID: UInt32) {
        self.home = PathTools.removingTrailingSlashes(PathTools.resolvingSymbolicLinks(home))
        self.volumes = volumes
        self.userID = userID
    }

    public func scan(
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async throws -> CleanupReport {
        let found = try await discover()
        let measured = try await measure(found.candidates, progress: progress)
        let policy = DeletionPolicy(home: home, mountPoints: volumes.map(\.mountPath))
        // The policy is the slower check, and most small items never need it.
        let listed = measured.filter { isWorthListing($0) && policy.allowsDeletion(of: $0.candidate.path) }
        try Task.checkCancellation()

        let kept = Self.withoutSharedData(listed)
        let unreadable = found.unreadable.union(measured.flatMap(\.unreadable))
        return CleanupReport(categories: Self.categories(kept), unreadablePaths: unreadable.sorted())
    }

    // MARK: Discovery

    private struct Found: Sendable {
        var candidates: [CleanupCandidate]
        var unreadable: Set<String>
    }

    /// Lists folders on a thread of its own, because the thread gets a special I/O policy.
    private func discover() async throws -> Found {
        let cancellation = CancellationFlag()
        let (home, applications, volumes, userID) = (home, applications, volumes, userID)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread {
                    ThreadPolicy.preventSideEffects()
                    var discovery = CleanupDiscovery(
                        home: home, applications: applications, volumes: volumes, userID: userID,
                        isCancelled: { cancellation.isSet })
                    continuation.resume(
                        with: Result {
                            let candidates = try discovery.candidates()
                            return Found(candidates: candidates, unreadable: discovery.lister.unreadable)
                        })
                }
                thread.name = "Footprint cleanup"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: {
            cancellation.set()
        }
    }

    // MARK: Measuring

    private func measure(
        _ candidates: [CleanupCandidate],
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)?
    ) async throws -> [Measured] {
        // Some rules find the same path. One measurement is enough.
        let first = Dictionary(candidates.map { ($0.path, $0) }) { first, _ in first }

        var sizes: [String: Measured] = [:]
        try await withThrowingTaskGroup(of: (String, Measured).self) { group in
            var waiting = first.values.makeIterator()
            func startNext() {
                guard let candidate = waiting.next() else { return }
                group.addTask { (candidate.path, try await Self.measure(candidate)) }
            }
            for _ in 0..<Self.concurrentScans { startNext() }
            while let (path, result) = try await group.next() {
                sizes[path] = result
                progress?(sizes.count, first.count)
                try Task.checkCancellation()
                startNext()
            }
        }
        return candidates.compactMap { candidate in
            guard var result = sizes[candidate.path] else { return nil }
            result.candidate = candidate
            return result
        }
    }

    private static func measure(_ candidate: CleanupCandidate) async throws -> Measured {
        var options = ScanOptions()
        options.minimumNodeSize = .max
        options.threadCount = max(1, ScanOptions.defaultThreadCount / 2)
        var result = Measured(candidate: candidate)
        do {
            let scan = try await DiskScanner(options: options).scan(candidate.path)
            let info = scan.tree.info(.root)
            result.allocated = info.allocated
            result.modified = info.modified
            result.accessed = info.accessed
            result.unreadable = scan.unreadablePaths
        } catch ScanError.cannotOpen(let path, let code) {
            // The item can disappear during the scan. Only a refusal is worth a report.
            if code == EACCES || code == EPERM { result.unreadable = [path] }
        }
        return result
    }

    // MARK: Selection

    private func isWorthListing(_ item: Measured) -> Bool {
        guard item.allocated > 0 else { return false }
        let now = Date()
        switch item.candidate.category.id {
        case CleanupCatalog.appCaches.id, CleanupCatalog.toolFolders.id:
            return item.allocated >= limits.appCache
        case CleanupCatalog.projectDependencies.id:
            return item.allocated > limits.projectDependency
        case CleanupCatalog.incompleteDownloads.id:
            guard let modified = item.modified else { return false }
            return now.timeIntervalSince(modified) > limits.incompleteDownloadAge
        case CleanupCatalog.oldDownloads.id:
            // The dates of an unreadable part are not known.
            guard item.allocated > limits.oldDownload, item.unreadable.isEmpty else { return false }
            let dates = [item.modified, item.accessed].compactMap { $0 } + usageDates(item.candidate.path)
            guard let lastUse = dates.max() else { return false }
            return now.timeIntervalSince(lastUse) > limits.oldDownloadAge
        default:
            return true
        }
    }

    /// Drops every item that is, holds or is inside an item of a more specific category.
    private static func withoutSharedData(_ items: [Measured]) -> [Measured] {
        var claimed: Set<String> = []
        /// Folders that have a claimed item somewhere inside.
        var holders: Set<String> = []
        return items.sorted { $0.candidate.priority < $1.candidate.priority }.filter { item in
            // Links in a parent folder can give one item two paths.
            let path = PathTools.comparable(PathTools.resolvingParent(of: item.candidate.path))
            var parents: [String] = []
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                parents.append(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
            if claimed.contains(path) || holders.contains(path) || parents.contains(where: claimed.contains) {
                return false
            }
            claimed.insert(path)
            holders.formUnion(parents)
            return true
        }
    }

    private static func categories(_ items: [Measured]) -> [CleanupCategory] {
        let groups = Dictionary(grouping: items) { $0.candidate.category.id }
        let result = groups.values.map { group -> CleanupCategory in
            let category = group[0].candidate.category
            let items = group.map { item in
                CleanupItem(
                    path: item.candidate.path, name: item.candidate.name, detail: item.candidate.detail,
                    allocated: item.allocated, modified: item.modified)
            }
            return CleanupCategory(
                id: category.id, section: category.section, title: category.title,
                explanation: category.explanation, symbolName: category.symbolName,
                risk: category.risk, isTrash: category.isTrash,
                items: items.sorted { ($0.allocated, $1.path) > ($1.allocated, $0.path) })
        }
        return result.sorted { ($0.allocated, $1.id) > ($1.allocated, $0.id) }
    }

    // MARK: Dates of use

    private static let systemUsageDates: @Sendable (String) -> [Date] = { path in
        #if os(macOS)
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey])
        // Finder and `open` write this attribute.
        var attribute = [UInt8](repeating: 0, count: 16)
        let size = getxattr(
            path, "com.apple.lastuseddate#PS", &attribute, attribute.count, 0, XATTR_NOFOLLOW)
        let opened = size == attribute.count ? CleanupScanner.dateOpened(attribute) : nil
        return [values?.addedToDirectoryDate, opened].compactMap { $0 }
        #else
        return []
        #endif
    }

    /// Reads a `timespec`: the seconds, then the nanoseconds, as two little-endian 64-bit numbers.
    static func dateOpened(_ attribute: [UInt8]) -> Date? {
        guard attribute.count == 16 else { return nil }
        let seconds = attribute.prefix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return Date(timeIntervalSince1970: Double(Int64(bitPattern: seconds)))
    }
}

/// Carries a task cancellation to a thread that is not part of the task.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
