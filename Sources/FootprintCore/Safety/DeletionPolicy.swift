import Foundation

/// Decides if an item can be deleted, and what the person must know first.
///
/// Every deletion in the app goes through this type, whatever screen it starts from.
public struct DeletionPolicy: Sendable {
    public enum Verdict: Equatable, Sendable {
        case allowed
        /// The deletion has an effect that is easy to miss.
        case caution(Caution)
        case blocked(Block)
    }

    public enum Caution: Equatable, Sendable {
        /// The deletion also removes the item from iCloud and from every other device.
        case syncedWithCloud
        /// The item can hold data that exists nowhere else, for example a photo library.
        case personalLibrary
        /// The item can be the only backup of an iPhone or iPad.
        case deviceBackup
        /// macOS or an Apple app owns the item.
        case ownedByApple
        /// Apps that are open can use the item now.
        case temporaryData
        /// The item is outside the home folder, so it can affect other users or the whole Mac.
        case sharedByAllUsers
    }

    public enum Block: Equatable, Sendable {
        case systemFile
        /// A folder that macOS or its apps need. The content can be deleted, the folder cannot.
        case requiredFolder
        case volumeRoot
        /// The item is inside an app or a library. Only the whole package can be deleted.
        case insidePackage(name: String)
        /// The item is a relative path or cannot be understood.
        case invalidPath
    }

    private let home: String
    private let mountPoints: [String]
    private let rules: Rules

    /// - Parameters:
    ///   - home: The home folder of the current user.
    ///   - mountPoints: The mount points of all volumes, for example `/Volumes/Backup`.
    ///   - iCloudFolders: Folders outside the iCloud folder that iCloud keeps in sync, for example
    ///     the Desktop.
    ///   - syncedFolders: Folders of other cloud services outside the usual places.
    public init(
        home: String, mountPoints: [String] = [], iCloudFolders: [String] = [],
        syncedFolders: [String] = []
    ) {
        self.home = PathTools.comparable(PathTools.resolvingSymbolicLinks(home))
        self.mountPoints = mountPoints.map(PathTools.comparable)
        rules = Rules(home: self.home, iCloudFolders: iCloudFolders, syncedFolders: syncedFolders)
    }

    public func verdict(for path: String) -> Verdict {
        guard path.hasPrefix("/"), !path.contains("\0") else { return .blocked(.invalidPath) }

        // Look at the real location. A link in the path must not hide a protected folder.
        let resolved = Self.withoutDataVolume(PathTools.resolvingParent(of: path))
        let item = Item(resolved)
        guard !item.components.contains("..") else { return .blocked(.invalidPath) }

        if item.path == "/" || isVolumeRoot(item) { return .blocked(.volumeRoot) }
        if let package = enclosingPackage(of: item, originalPath: resolved) {
            return .blocked(.insidePackage(name: package))
        }
        if isRequiredFolder(item) { return .blocked(.requiredFolder) }
        if isSystemFile(item) { return .blocked(.systemFile) }
        if let caution = caution(for: item) { return .caution(caution) }
        return .allowed
    }

    public func allowsDeletion(of path: String) -> Bool {
        if case .blocked = verdict(for: path) { return false }
        return true
    }

    /// Returns `true` for an item that is already in a Trash folder.
    public func isInTrash(_ path: String) -> Bool {
        isInTrash(Item(Self.withoutDataVolume(PathTools.resolvingParent(of: path))))
    }

    /// Returns `true` for an item that iCloud keeps in sync. Other cloud services do not count.
    public func isInICloud(_ path: String) -> Bool {
        rules.iCloud.contain(Item(Self.withoutDataVolume(PathTools.resolvingParent(of: path))).path)
    }

    // MARK: Rules

    /// A path in the form that all rules use: one encoding for accents, and lowercase.
    private struct Item {
        let path: String
        let components: [Substring]

        init(_ path: String) {
            self.path = PathTools.comparable(path)
            components = self.path.split(separator: "/")
        }

        var name: Substring { components.last ?? "" }
        var parent: String { "/" + components.dropLast().joined(separator: "/") }
    }

    private static func withoutDataVolume(_ path: String) -> String {
        guard PathTools.contains(folder: PathTools.dataVolume, path: path) else { return path }
        let short = String(path.dropFirst(PathTools.dataVolume.count))
        return short.isEmpty ? "/" : short
    }

    private func isVolumeRoot(_ item: Item) -> Bool {
        if mountPoints.contains(item.path) { return true }
        return item.components.first == "volumes" && item.components.count <= 2
    }

    private func isSystemFile(_ item: Item) -> Bool {
        let components = item.components
        if components.starts(with: ["private", "var", "folders"]) {
            // `0` holds data of macOS. The other folders hold temporary files and caches of apps.
            return components.count > 5 && components[5] == "0"
        }
        if rules.systemExceptions.contain(item.path) { return false }
        if rules.system.contain(item.path) { return true }
        // Index, journal and version data at the top of a volume.
        return Rules.volumeData.contains(String(item.name))
            && (components.count == 1 || isVolumeRoot(Item(item.parent)))
    }

    private func isRequiredFolder(_ item: Item) -> Bool {
        if rules.required.contains(item.path) { return true }
        // A folder that holds the home folder or a mounted disk.
        let inside = item.path + "/"
        if home.hasPrefix(inside) || mountPoints.contains(where: { $0.hasPrefix(inside) }) { return true }

        let components = item.components
        // Another user's home folder. It is not in `/Users` when the homes are on another disk.
        if components.count == 2, components[0] == "users" { return true }
        let homes = Item(home).parent
        if homes.hasSuffix("/users"), item.parent == homes { return true }
        // `/private/var/folders/ab/<user>/T`: apps that are open need these folders.
        if components.starts(with: ["private", "var", "folders"]), components.count <= 6 { return true }
        // The Trash folders at the top of each volume.
        return components.last == ".trashes" || components.dropLast().last == ".trashes"
    }

    private func enclosingPackage(of item: Item, originalPath: String) -> String? {
        // Items in the Trash are already deleted, so their structure does not matter.
        if isInTrash(item) { return nil }
        let folders = originalPath.split(separator: "/").dropLast()
        return folders.first { PackageTypes.isPackage(name: String($0)) }.map(String.init)
    }

    private func isInTrash(_ item: Item) -> Bool {
        rules.trash.contain(item.path) || item.components.contains(".trashes")
    }

    private func caution(for item: Item) -> Caution? {
        if isInTrash(item) { return nil }
        if rules.cloud.contain(item.path) { return .syncedWithCloud }
        if rules.deviceBackups.contain(item.path) { return .deviceBackup }
        if Rules.librarySuffixes.contains(where: item.name.hasSuffix) { return .personalLibrary }

        if item.path.hasPrefix(home + "/") {
            let components = item.components.dropFirst(home.split(separator: "/").count)
            guard let first = components.first else { return nil }
            if CloudFolders.isSyncedFolderName(String(first)) { return .syncedWithCloud }
            return first == "library" ? cautionInLibrary(item, components.dropFirst()) : nil
        }
        if item.components.starts(with: ["private", "var", "folders"]) { return .temporaryData }
        if item.components.first == "volumes" { return nil }
        if Self.isAppleIdentifier(String(item.name)) { return .ownedByApple }
        if item.components.first == "applications" { return nil }
        return .sharedByAllUsers
    }

    /// - Parameter components: The path below `~/Library`.
    private func cautionInLibrary(_ item: Item, _ components: ArraySlice<Substring>) -> Caution? {
        // Apps make caches and logs again.
        if ["caches", "logs"].contains(components.first) { return nil }
        if item.path.contains("/data/library/caches/") { return nil }
        if rules.personal.contain(item.path) { return .personalLibrary }

        guard let owner = components.first(where: { Self.isAppleIdentifier(String($0)) }) else {
            return rules.appleData.contain(item.path) ? .ownedByApple : nil
        }
        // The app's own folder and everything inside it, for example a recording in Voice Memos.
        let isPersonal = Rules.personalApps.contains { owner.contains($0) }
        return isPersonal ? .personalLibrary : .ownedByApple
    }

    static func isAppleIdentifier(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["com.apple.", "group.com.apple.", "systemgroup.com.apple.", "243lu875e5.groups.com.apple."]
            .contains(where: name.hasPrefix) || name.contains(".com.apple.")
    }
}

/// The lists of the policy. They are prepared once, because a review can have thousands of items.
private struct Rules: Sendable {
    /// Folders together with everything inside them.
    struct Folders: Sendable {
        private let paths: Set<String>
        private let prefixes: [String]

        init(_ folders: [String]) {
            let folders = folders.map(PathTools.comparable)
            paths = Set(folders)
            prefixes = folders.map { $0 + "/" }
        }

        func contain(_ path: String) -> Bool {
            paths.contains(path) || prefixes.contains(where: path.hasPrefix)
        }
    }

    let trash: Folders
    let iCloud: Folders
    /// The folders of all cloud services, iCloud included.
    let cloud: Folders
    let deviceBackups: Folders
    /// Data of the person that Apple apps keep in the Library.
    let personal: Folders
    /// Data of macOS in folders that do not have an identifier as their name.
    let appleData: Folders
    /// Folders that belong to macOS.
    let system: Folders
    /// Exceptions win over `system`.
    let systemExceptions: Folders
    /// Folders that must exist. A person can delete their content.
    let required: Set<String>

    init(home: String, iCloudFolders: [String], syncedFolders: [String]) {
        let library = home + "/Library"
        trash = Folders([home + "/.Trash"])
        let iCloudPaths = [library + "/Mobile Documents"] + iCloudFolders
        iCloud = Folders(iCloudPaths)
        cloud = Folders(iCloudPaths + [library + "/CloudStorage"] + syncedFolders)
        deviceBackups = Folders([library + "/Application Support/MobileSync"])
        personal = Folders(
            [
                "Mail", "Messages", "Calendars", "Reminders", "Photos",
                "Application Support/AddressBook", "Application Support/CallHistoryDB",
            ].map { "\(library)/\($0)" })
        appleData = Folders(
            [
                "HomeKit", "Passes", "Finance", "Shortcuts", "ContainerManager", "Biome", "Safari",
                "Application Support/CloudDocs", "Application Support/FileProvider",
                "Application Support/Knowledge",
            ].map { "\(library)/\($0)" })
        systemExceptions = Folders(["/usr/local", "/private/tmp", "/private/var/tmp", "/private/var/log"])
        system = Folders([
            "/System", "/bin", "/sbin", "/usr", "/private", "/etc", "/var", "/tmp", "/dev", "/cores",
            "/Network", "/home", "/.vol", "/.file", "/.nofollow", "/.resolve",
            "/Library/Apple", "/Library/Keychains", "/Library/Security",
            "/Library/SystemExtensions", "/Library/DriverExtensions", "/Library/Extensions",
            "/Library/OSAnalytics", "/Library/Filesystems", "/Library/DirectoryServices",
            "/Library/Developer/CoreSimulator/Volumes",
            library + "/Keychains", library + "/Accounts", library + "/IdentityServices",
        ])

        let homeFolders = [
            "", "/Applications", "/Desktop", "/Documents", "/Downloads", "/Library", "/Movies",
            "/Music", "/Pictures", "/Public", "/Sites", "/.Trash", "/.ssh", "/.gnupg", "/.config",
            "/Library/Mobile Documents/com~apple~CloudDocs",
            "/Library/Mobile Documents/com~apple~CloudDocs/Desktop",
            "/Library/Mobile Documents/com~apple~CloudDocs/Documents",
            "/Library/Developer",
        ].map { home + $0 }
        let libraryFolders = [library, "/Library"].flatMap { library in
            Self.standardLibraryFolders.map { "\(library)/\($0)" }
        }
        let shared = [
            "/Applications", "/Applications/Utilities", "/Library", "/Users", "/Users/Shared",
            "/Volumes", "/usr/local", "/opt", "/opt/homebrew", "/private/tmp", "/private/var/tmp",
            "/private/var/log",
        ]
        required = Set((homeFolders + libraryFolders + shared).map(PathTools.comparable))
    }

    static let volumeData: Set<String> = [
        ".spotlight-v100", ".fseventsd", ".documentrevisions-v100", ".temporaryitems",
        ".vol", ".apdisk", ".pkinstallsandboxmanager", ".pkinstallsandboxmanager-systemsoftware",
        ".journal", ".journal_info_block", ".hfs+ private directory data\r",
    ]

    static let librarySuffixes = [
        ".photoslibrary", ".photolibrary", ".aplibrary", ".musiclibrary", ".tvlibrary",
        ".imovielibrary", ".fcpbundle", ".lrlibrary", ".backupbundle", ".sparsebundle", ".pvm",
        ".vmwarevm", ".utm",
    ]

    /// Parts of the identifiers of Apple apps that keep documents of the person in their container.
    static let personalApps = ["notes", "voicememos", "reminders", "freeform", "journal", "ibooks"]

    /// The standard folders in both libraries, for example `~/Library/Caches`.
    private static let standardLibraryFolders = [
        "Accounts", "Application Scripts", "Application Support", "Assistants", "Audio",
        "Autosave Information", "Biome", "Caches", "Calendars", "CloudStorage", "ColorPickers",
        "ColorSync", "Colors", "Compositions", "Containers", "Contacts", "Cookies",
        "Daemon Containers", "Desktop Pictures", "Documentation", "Favorites", "Fonts",
        "Frameworks", "Group Containers", "HTTPStorages", "Input Methods",
        "Internet Plug-Ins", "Keyboard Layouts", "LaunchAgents", "LaunchDaemons", "Logs",
        "Mail", "Messages", "Metadata", "Mobile Documents", "Photos", "PreferencePanes",
        "Preferences", "Preferences/ByHost", "Printers", "PrivilegedHelperTools",
        "PrivateFrameworks", "QuickLook", "Receipts", "Safari", "Saved Application State",
        "Screen Savers", "ScriptingAdditions", "Scripts", "Services", "Shortcuts", "Sounds",
        "Spelling", "Spotlight", "Suggestions", "SyncedPreferences", "User Pictures", "Updates",
        "WebKit", "WebServer",
    ]
}
