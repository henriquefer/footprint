import Foundation

/// How sure the app is that an item belongs to an app that is no longer installed.
public enum LeftoverConfidence: Int, Comparable, Sendable, CaseIterable {
    /// Only the name suggests an app that is not installed. Many of these are still in use.
    case low
    /// The identifier has no installed app, but the same developer has another app installed.
    case medium
    /// The identifier belongs to no installed app and to no installed developer.
    case high

    public static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
}

/// One file or folder that an app left behind.
public struct LeftoverItem: Identifiable, Hashable, Sendable {
    public enum Location: String, Sendable, CaseIterable {
        case applicationSupport = "Application Support"
        case cache = "Cache"
        case container = "Sandbox Container"
        case groupContainer = "Shared Container"
        case preferences = "Preferences"
        case savedState = "Saved Window State"
        case webData = "Web Data"
        case logs = "Logs"
        case script = "Application Scripts"
        case launchItem = "Background Task"
        case helperTool = "Helper Tool"
    }

    public var id: String { path }
    public let path: String
    public let location: Location
    /// Bytes on the disk.
    public let allocated: Int64
    public let modified: Date?
    /// The item is outside the home folder. Its deletion needs an administrator.
    public let isSystemWide: Bool

    public init(
        path: String, location: Location, allocated: Int64, modified: Date?, isSystemWide: Bool
    ) {
        self.path = path
        self.location = location
        self.allocated = allocated
        self.modified = modified
        self.isSystemWide = isSystemWide
    }
}

/// All the leftovers of one app.
public struct LeftoverGroup: Identifiable, Hashable, Sendable {
    /// A bundle identifier such as `com.example.app`, or a folder name such as `Example`.
    public let id: String
    /// A readable name. It comes from the identifier, because the app no longer exists.
    public let name: String
    public let confidence: LeftoverConfidence
    /// One short sentence that explains why the app thinks that these items are leftovers.
    public let reason: String
    /// Largest first.
    public let items: [LeftoverItem]

    public var allocated: Int64 { items.reduce(0) { $0 + $1.allocated } }

    public init(
        id: String, name: String, confidence: LeftoverConfidence, reason: String,
        items: [LeftoverItem]
    ) {
        self.id = id
        self.name = name
        self.confidence = confidence
        self.reason = reason
        self.items = items
    }
}

/// An app that is installed now.
public struct InstalledApp: Hashable, Sendable {
    public var bundleID: String
    /// Every name that the app uses: file name, display name, bundle name and executable name.
    public var names: Set<String>
    public var path: String
    public var teamID: String?
    /// Identifiers from the app's signature that name shared containers.
    public var appGroups: Set<String>
    /// Identifiers of helpers, extensions and login items inside the app.
    public var embeddedIDs: Set<String>

    public init(
        bundleID: String, names: Set<String>, path: String, teamID: String? = nil,
        appGroups: Set<String> = [], embeddedIDs: Set<String> = []
    ) {
        self.bundleID = bundleID
        self.names = names
        self.path = path
        self.teamID = teamID
        self.appGroups = appGroups
        self.embeddedIDs = embeddedIDs
    }
}
