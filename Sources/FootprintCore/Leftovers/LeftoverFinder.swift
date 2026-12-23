import Foundation

public struct LeftoverReport: Sendable {
    /// Largest first.
    public var groups: [LeftoverGroup]
    /// Folders that need Full Disk Access. Their leftovers are missing from `groups`, or their size
    /// is too small.
    public var unreadablePaths: [String]

    public init(groups: [LeftoverGroup] = [], unreadablePaths: [String] = []) {
        self.groups = groups
        self.unreadablePaths = unreadablePaths
    }
}

/// Finds files that uninstalled apps left in `~/Library` and `/Library`.
///
/// The finder only reads. It never deletes anything.
public struct LeftoverFinder: Sendable {
    /// A small folder with only a name as proof is not worth the risk.
    private static let minimumSizeForLowConfidence: Int64 = 1_000_000
    private static let recentChange: TimeInterval = 24 * 60 * 60
    private static let concurrentScans = 4

    private let home: String
    private let systemRoot: String
    private let index: InstalledAppIndex

    var now: @Sendable () -> Date = { Date() }
    var allowsDeletion: @Sendable (String) -> Bool

    /// - Parameters:
    ///   - home: The home folder of the current user.
    ///   - systemRoot: The folder that contains the system-wide `Library`.
    ///   - index: The installed apps. With an empty index the finder reports nothing.
    public init(home: String, systemRoot: String = "/", index: InstalledAppIndex) {
        self.home = PathTools.removingTrailingSlashes(home)
        self.systemRoot = PathTools.removingTrailingSlashes(systemRoot)
        self.index = index
        let policy = DeletionPolicy(home: home)
        allowsDeletion = { policy.allowsDeletion(of: $0) }
    }

    /// - Parameter progress: Receives the number of measured items and the number of all items.
    public func find(
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async throws -> LeftoverReport {
        // Without apps everything looks like a leftover.
        guard !index.isEmpty else { return LeftoverReport() }

        let library = try LibraryReader(home: home, root: systemRoot == "/" ? "" : systemRoot)
        let matcher = LeftoverMatcher(
            index: index, commands: InstalledCommands(home: home, systemRoot: systemRoot),
            systemNames: SystemNames(systemRoot: systemRoot))
        let drafts = try matcher.drafts(from: library.candidates.filter { allowsDeletion($0.path) })

        let measured = try await measure(drafts.flatMap(\.members), progress: progress)
        let groups = drafts.compactMap { makeGroup($0, facts: measured.facts) }
            .sorted { ($0.allocated, $1.id) > ($1.allocated, $0.id) }
        return LeftoverReport(
            groups: groups, unreadablePaths: library.unreadablePaths + measured.unreadablePaths.sorted())
    }

    // MARK: Sizes

    private struct Facts: Sendable {
        let allocated: Int64
        let modified: Date?
        let hasPersonalFiles: Bool
    }

    private struct Measurement: Sendable {
        let path: String
        /// `nil` when the item no longer exists.
        let facts: Facts?
        var unreadablePaths: [String] = []
    }

    private func measure(
        _ items: [LeftoverCandidate], progress: (@Sendable (Int, Int) -> Void)?
    ) async throws -> (facts: [String: Facts], unreadablePaths: [String]) {
        var facts: [String: Facts] = [:]
        var unreadable: [String] = []
        var completed = 0
        progress?(0, items.count)

        try await withThrowingTaskGroup(of: Measurement.self) { group in
            var next = items.makeIterator()
            for _ in 0..<Self.concurrentScans {
                if let item = next.next() { group.addTask { try await Self.measure(item) } }
            }
            while let result = try await group.next() {
                facts[result.path] = result.facts
                unreadable += result.unreadablePaths
                completed += 1
                progress?(completed, items.count)
                try Task.checkCancellation()
                if let item = next.next() { group.addTask { try await Self.measure(item) } }
            }
        }
        return (facts, unreadable)
    }

    private static func measure(_ item: LeftoverCandidate) async throws -> Measurement {
        let hasPersonalFiles = PersonalFiles.canBe(in: item)
        if let file = item.fileSize {
            let facts = Facts(
                allocated: file.allocated, modified: file.modified, hasPersonalFiles: hasPersonalFiles)
            return Measurement(path: item.path, facts: facts)
        }
        var options = ScanOptions()
        options.minimumNodeSize = .max
        options.threadCount = 2
        do {
            let result = try await DiskScanner(options: options).scan(item.path)
            let info = result.tree.info(.root)
            // Full Disk Access does not help with folders that belong to the administrator.
            return Measurement(
                path: item.path,
                facts: Facts(
                    allocated: info.allocated, modified: info.modified, hasPersonalFiles: hasPersonalFiles),
                unreadablePaths: item.isSystemWide ? [] : result.unreadablePaths)
        } catch is ScanError {
            return Measurement(path: item.path, facts: nil)
        }
    }

    // MARK: Groups

    private func makeGroup(_ draft: LeftoverDraft, facts: [String: Facts]) -> LeftoverGroup? {
        var draft = draft
        draft.hasPersonalFiles = draft.members.contains { facts[$0.path]?.hasPersonalFiles ?? false }
        let items = draft.members.compactMap { member in
            facts[member.path].map { facts in
                LeftoverItem(
                    path: member.path, location: member.location, allocated: facts.allocated,
                    modified: facts.modified, isSystemWide: member.isSystemWide)
            }
        }.sorted { ($0.allocated, $1.path) > ($1.allocated, $0.path) }

        let allocated = items.reduce(0) { $0 + $1.allocated }
        let lastChange = items.compactMap(\.modified).max() ?? .distantPast
        let isRecent = now().timeIntervalSince(lastChange) < Self.recentChange
        guard allocated > 0, let assessment = LeftoverAssessment(draft, isRecent: isRecent) else {
            return nil
        }
        if assessment.confidence == .low, allocated < Self.minimumSizeForLowConfidence { return nil }
        return LeftoverGroup(
            id: draft.id, name: draft.name, confidence: assessment.confidence, reason: assessment.reason,
            items: items)
    }
}
