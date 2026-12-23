import FootprintCore
import Foundation
import Observation

@MainActor
@Observable
final class LeftoversModel {
    let search = ScanTask<LeftoverReport>()
    var selection: Set<LeftoverItem.ID> = []
    var showsUncertain = false

    var groups: [LeftoverGroup] {
        (search.output?.groups ?? []).filter { showsUncertain || $0.confidence > .low }
    }

    var uncertainCount: Int {
        (search.output?.groups ?? []).filter { $0.confidence == .low }.count
    }

    func scan() {
        selection = []
        let home = NSHomeDirectory()
        search.start { progress in
            let index = await InstalledAppIndex.discover(home: home)
            try Task.checkCancellation()
            return try await LeftoverFinder(home: home, index: index).find(progress: progress)
        }
    }

    func stop() { search.stop() }

    /// Selects the groups that the app is sure about.
    func selectCertainItems() {
        for group in groups where group.confidence == .high {
            selection.formUnion(group.items.map(\.id))
        }
    }

    var selectedItems: [ReviewItem] {
        groups.flatMap(\.items)
            .filter { selection.contains($0.id) }
            .map(reviewItem)
    }

    func removeItems(_ paths: Set<String>) {
        selection = selection.filter { !$0.isInside(anyOf: paths) }
        search.remove(paths) { paths, report in
            report.groups = report.groups.compactMap { group in
                let items = group.items.filter { !$0.path.isInside(anyOf: paths) }
                guard !items.isEmpty else { return nil }
                return LeftoverGroup(
                    id: group.id, name: group.name, confidence: group.confidence, reason: group.reason,
                    items: items)
            }
        }
    }

    func reviewItem(_ item: LeftoverItem) -> ReviewItem {
        ReviewItem(path: item.path, allocated: item.allocated, scanDate: search.date)
    }
}
