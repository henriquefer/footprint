import Foundation

/// What happens to an item when the person cleans it.
public enum CleanupRisk: Int, Comparable, Sendable {
    /// Apps create the data again when they need it.
    case safe
    /// The data comes back, but only after a long download or a slow build.
    case slowToRestore
    /// The data can be unique. The person must look at it first.
    case review

    public static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
}

public struct CleanupItem: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    /// Extra information, for example the owner app or the disk. Can be empty.
    public let detail: String
    /// Bytes on the disk.
    public let allocated: Int64
    public let modified: Date?

    public init(path: String, name: String, detail: String = "", allocated: Int64, modified: Date?) {
        self.path = path
        self.name = name
        self.detail = detail
        self.allocated = allocated
        self.modified = modified
    }
}

public struct CleanupCategory: Identifiable, Hashable, Sendable {
    public enum Section: String, Sendable, CaseIterable {
        case everyday = "Everyday"
        case developer = "Developer"
    }

    /// Stable identifier, for example `user-caches`.
    public let id: String
    public let section: Section
    public let title: String
    /// One or two short sentences: what the data is and what happens after the deletion.
    public let explanation: String
    /// The name of an SF Symbol that exists on macOS 14.
    public let symbolName: String
    public let risk: CleanupRisk
    /// The items are already in a Trash folder, so the only useful action is a permanent deletion.
    public let isTrash: Bool
    /// Largest first.
    public let items: [CleanupItem]

    public var allocated: Int64 { items.reduce(0) { $0 + $1.allocated } }

    public init(
        id: String, section: Section, title: String, explanation: String, symbolName: String,
        risk: CleanupRisk, isTrash: Bool = false, items: [CleanupItem]
    ) {
        self.id = id
        self.section = section
        self.title = title
        self.explanation = explanation
        self.symbolName = symbolName
        self.risk = risk
        self.isTrash = isTrash
        self.items = items
    }
}
