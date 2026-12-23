import FootprintCore
import Foundation
import Observation

/// Shows which cloud files use space on this Mac.
@MainActor
@Observable
final class CloudModel {
    struct Report: Sendable {
        var folders: [Folder] = []
        var files: [File] = []
    }

    struct Folder: Identifiable, Sendable {
        var id: String { source.path }
        let source: CloudFolder
        /// Bytes on this Mac.
        var local: Int64
        /// Bytes that are only in the cloud.
        var cloudOnly: Int64
        var isUnreadable: Bool
    }

    struct File: Identifiable, Hashable, Sendable {
        var id: String { path }
        let path: String
        let name: String
        let folder: CloudFolder
        let allocated: Int64
        let lastUsed: Date?
        var lastUsedOrder: Date { lastUsed ?? .distantPast }
        /// macOS can remove downloads of iCloud only. Other services do it in their own apps.
        var canRemoveDownload: Bool { folder.service != .thirdParty }
    }

    let search = ScanTask<Report>()
    var selection: Set<File.ID> = []
    var sortOrder = [KeyPathComparator(\File.allocated, order: .reverse)]

    /// Smaller files are too many to choose from, and they free little space.
    nonisolated private static let minimumFileSize: Int64 = 1_000_000
    nonisolated private static let fileLimit = 1000

    var folders: [Folder] { search.output?.folders ?? [] }
    var files: [File] { (search.output?.files ?? []).sorted(using: sortOrder) }
    var local: Int64 { folders.reduce(0) { $0 + $1.local } }
    var cloudOnly: Int64 { folders.reduce(0) { $0 + $1.cloudOnly } }

    func scan() {
        selection = []
        let home = NSHomeDirectory()
        search.start { progress in try await Self.makeReport(home: home, progress: progress) }
    }

    func stop() { search.stop() }

    var selectedFiles: [File] { files.filter { selection.contains($0.id) } }

    /// The items are no longer on this Mac: they were deleted, or only their download was removed.
    func apply(_ action: FileAction, to paths: Set<String>) {
        selection = selection.filter { !$0.isInside(anyOf: paths) }
        search.remove(paths) { paths, report in
            let changed = report.files.filter { $0.path.isInside(anyOf: paths) }
            guard !changed.isEmpty else { return }
            let sizes = Dictionary(grouping: changed, by: \.folder.path)
                .mapValues { $0.reduce(Int64(0)) { $0 + $1.allocated } }
            report.files.removeAll { $0.path.isInside(anyOf: paths) }
            for index in report.folders.indices {
                let size = sizes[report.folders[index].id] ?? 0
                report.folders[index].local -= size
                if action == .removeDownload { report.folders[index].cloudOnly += size }
            }
        }
    }

    func reviewItem(_ file: File) -> ReviewItem {
        ReviewItem(path: file.path, allocated: file.allocated, scanDate: search.date)
    }

    nonisolated private static func makeReport(
        home: String, progress: @escaping ScanTask<Report>.Progress
    ) async throws -> Report {
        let sources = CloudFolders.discover(home: home)
        var report = Report()
        for (index, source) in sources.enumerated() {
            progress(index, sources.count)
            do {
                let result = try await DiskScanner().scan(source.path)
                let info = result.tree.info(.root)
                report.folders.append(
                    Folder(
                        source: source, local: info.allocated, cloudOnly: info.cloudOnly,
                        isUnreadable: info.isUnreadable))
                report.files += result.tree.largestFiles(minimumSize: minimumFileSize, limit: fileLimit)
                    .map { file in
                        File(
                            path: file.path, name: file.name, folder: source,
                            allocated: file.allocated, lastUsed: file.lastUsed)
                    }
            } catch is ScanError {
                // One folder without permission must not hide the others.
                report.folders.append(
                    Folder(source: source, local: 0, cloudOnly: 0, isUnreadable: true))
            }
        }
        report.folders.sort { ($0.local, $0.cloudOnly) > ($1.local, $1.cloudOnly) }
        report.files.sort { $0.allocated > $1.allocated }
        return report
    }
}
