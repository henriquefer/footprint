import FootprintCore
import Foundation
import Observation

@MainActor
@Observable
final class CleanupModel {
    let search = ScanTask<CleanupReport>()
    var selection: Set<CleanupItem.ID> = []

    var categories: [CleanupCategory] { search.output?.categories ?? [] }

    func scan(volumes: [VolumeInfo]) {
        selection = []
        let scanner = CleanupScanner(home: NSHomeDirectory(), volumes: volumes, userID: getuid())
        search.start { progress in try await scanner.scan(progress: progress) }
    }

    func stop() { search.stop() }

    /// Selects everything that apps create again by themselves.
    func selectSafeItems() {
        for category in categories where category.risk == .safe {
            selection.formUnion(category.items.map(\.id))
        }
    }

    var selectedItems: [ReviewItem] {
        categories.flatMap { category in
            category.items
                .filter { selection.contains($0.id) }
                .map { reviewItem($0, in: category) }
        }
    }

    func removeItems(_ paths: Set<String>) {
        selection = selection.filter { !$0.isInside(anyOf: paths) }
        search.remove(paths) { paths, report in
            report.categories = report.categories.compactMap { category in
                let items = category.items.filter { !$0.path.isInside(anyOf: paths) }
                guard !items.isEmpty else { return nil }
                return CleanupCategory(
                    id: category.id, section: category.section, title: category.title,
                    explanation: category.explanation, symbolName: category.symbolName,
                    risk: category.risk, isTrash: category.isTrash, items: items)
            }
        }
    }

    func reviewItem(_ item: CleanupItem, in category: CleanupCategory) -> ReviewItem {
        ReviewItem(
            path: item.path, allocated: item.allocated,
            // Caches change all the time, so a warning about it is only noise.
            scanDate: category.risk == .safe ? nil : search.date,
            isInTrash: category.isTrash, title: item.name)
    }
}

extension String {
    /// Returns `true` when this path is the given item or is inside it.
    func isInside(_ path: String) -> Bool {
        self == path || hasPrefix(path + "/")
    }

    /// Looks up the path and each of its parent folders, so the number of paths does not matter.
    func isInside(anyOf paths: Set<String>) -> Bool {
        var current = Substring(self)
        while !current.isEmpty {
            if paths.contains(String(current)) { return true }
            guard let slash = current.lastIndex(of: "/") else { return false }
            current = current[..<slash]
        }
        return false
    }
}
