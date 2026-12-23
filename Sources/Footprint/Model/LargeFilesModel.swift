import FootprintCore
import Foundation
import Observation

/// Finds the largest files in the last scan of a disk.
@MainActor
@Observable
final class LargeFilesModel {
    enum Age: Int, CaseIterable, Identifiable {
        case any = 0
        case threeMonths = 90
        case sixMonths = 180
        case oneYear = 365
        case twoYears = 730

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .any: "Any Time"
            case .threeMonths: "Not Used for 3 Months"
            case .sixMonths: "Not Used for 6 Months"
            case .oneYear: "Not Used for 1 Year"
            case .twoYears: "Not Used for 2 Years"
            }
        }
    }

    /// A longer list is slow and helps nobody.
    static let limit = 1000
    static let sizes: [Int64] = [50_000_000, 100_000_000, 500_000_000, 1_000_000_000, 5_000_000_000]

    var diskID: VolumeInfo.ID = "/"
    var minimumSize: Int64 = 100_000_000
    var age = Age.any
    var category: FileCategory?
    var searchText = ""
    var selection: Set<LargeFile.ID> = []
    var sortOrder = [KeyPathComparator(\LargeFile.allocated, order: .reverse)]

    func disk(in model: AppModel) -> DiskModel? {
        model.disk(diskID) ?? model.disks.first
    }

    func files(in tree: FileTree, now: Date = .now) -> [LargeFile] {
        let oldest = now.addingTimeInterval(-Double(age.rawValue) * 86_400)
        return tree.largestFiles(minimumSize: minimumSize, limit: Self.limit) { file in
            if let category, file.category != category { return false }
            if age != .any, let used = file.lastUsed, used > oldest { return false }
            return searchText.isEmpty || file.path.localizedStandardContains(searchText)
        }
        .sorted(using: sortOrder)
    }
}
