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
    private let syncedFolders: [String]

    /// - Parameters:
    ///   - home: The home folder of the current user.
    ///   - mountPoints: The mount points of all volumes, for example `/Volumes/Backup`.
    ///   - syncedFolders: Folders outside the usual cloud locations that a cloud service keeps in
    ///     sync, for example the Desktop.
    public init(home: String, mountPoints: [String] = [], syncedFolders: [String] = []) {
        self.home = PathTools.removingTrailingSlashes(PathTools.resolvingSymbolicLinks(home))
        self.mountPoints = mountPoints.map(PathTools.removingTrailingSlashes)
        self.syncedFolders = syncedFolders
    }

    public func verdict(for path: String) -> Verdict {
        guard path.hasPrefix("/"), !path.contains("\0") else { return .blocked(.invalidPath) }

        // Look at the real location. A link in the path must not hide a protected folder.
        let resolved = Self.withoutDataVolume(PathTools.resolvingParent(of: path))
        guard !resolved.split(separator: "/").contains("..") else { return .blocked(.invalidPath) }

        if resolved == "/" || isVolumeRoot(resolved) { return .blocked(.volumeRoot) }
        if let package = enclosingPackage(of: resolved) { return .blocked(.insidePackage(name: package)) }
        if isRequiredFolder(resolved) { return .blocked(.requiredFolder) }
        if isSystemFile(resolved) { return .blocked(.systemFile) }
        if let caution = caution(for: resolved) { return .caution(caution) }
        return .allowed
    }

    public func allowsDeletion(of path: String) -> Bool {
        if case .blocked = verdict(for: path) { return false }
        return true
    }

    // MARK: Rules

    private static func withoutDataVolume(_ path: String) -> String {
        guard PathTools.contains(folder: PathTools.dataVolume, path: path) else { return path }
        let short = String(path.dropFirst(PathTools.dataVolume.count))
        return short.isEmpty ? "/" : short
    }

    private func isVolumeRoot(_ path: String) -> Bool {
        let path = PathTools.comparable(path)
        if mountPoints.contains(where: { PathTools.comparable($0) == path }) { return true }
        let components = path.split(separator: "/")
        return components.first == "volumes" && components.count <= 2
    }

    /// Folders that belong to macOS. Exceptions are listed first, because they win.
    private func isSystemFile(_ path: String) -> Bool {
        let exceptions = [
            "/usr/local", "/private/tmp", "/private/var/tmp", "/private/var/folders",
            "/private/var/log",
        ]
        if exceptions.contains(where: { PathTools.contains(folder: $0, path: path) }) { return false }

        let system = [
            "/System", "/bin", "/sbin", "/usr", "/private", "/etc", "/var", "/tmp", "/dev", "/cores",
            "/Network", "/home", "/.vol", "/.file", "/.nofollow", "/.resolve",
            "/Library/Apple", "/Library/Keychains", "/Library/Security",
            "/Library/SystemExtensions", "/Library/DriverExtensions", "/Library/Extensions",
            "/Library/OSAnalytics", "/Library/Filesystems", "/Library/DirectoryServices",
            "/Library/Developer/CoreSimulator/Volumes",
            home + "/Library/Keychains", home + "/Library/Accounts",
            home + "/Library/IdentityServices",
        ]
        if system.contains(where: { PathTools.contains(folder: $0, path: path) }) { return true }

        // Index, journal and version data at the top of a volume.
        let name = PathTools.comparable(path).split(separator: "/").last.map(String.init) ?? ""
        let volumeData: Set<String> = [
            ".spotlight-v100", ".fseventsd", ".documentrevisions-v100", ".temporaryitems",
            ".vol", ".apdisk", ".pkinstallsandboxmanager", ".pkinstallsandboxmanager-systemsoftware",
            ".journal", ".journal_info_block", ".hfs+ private directory data\r",
        ]
        let parent = String(path[..<(path.lastIndex(of: "/") ?? path.startIndex)])
        return volumeData.contains(name) && (parent.isEmpty || isVolumeRoot(parent))
    }

    private func isRequiredFolder(_ path: String) -> Bool {
        let path = PathTools.comparable(path)
        let homeFolders = [
            "", "/Applications", "/Desktop", "/Documents", "/Downloads", "/Library", "/Movies",
            "/Music", "/Pictures", "/Public", "/Sites", "/.Trash", "/.ssh", "/.gnupg", "/.config",
            "/Library/Mobile Documents/com~apple~CloudDocs",
            "/Library/Mobile Documents/com~apple~CloudDocs/Desktop",
            "/Library/Mobile Documents/com~apple~CloudDocs/Documents",
            "/Library/Developer",
        ].map { PathTools.comparable(home + $0) }
        if homeFolders.contains(path) { return true }

        // The standard folders in both libraries, for example ~/Library/Caches.
        let standard = [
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
        ].map(PathTools.comparable)
        for library in [home + "/Library", "/Library"] {
            let prefix = PathTools.comparable(library) + "/"
            if path.hasPrefix(prefix), standard.contains(String(path.dropFirst(prefix.count))) {
                return true
            }
        }

        let shared = [
            "/Applications", "/Applications/Utilities", "/Library", "/Users", "/Users/Shared",
            "/Volumes", "/usr/local", "/opt", "/opt/homebrew", "/private/tmp", "/private/var/tmp",
            "/private/var/folders", "/private/var/log",
        ].map(PathTools.comparable)
        if shared.contains(path) { return true }

        // Another user's home folder, and the Trash folders at the top of each volume.
        let components = path.split(separator: "/")
        if components.count == 2, components[0] == "users" { return true }
        if components.last == ".trashes" { return true }
        return components.count >= 2 && components[components.count - 2] == ".trashes"
    }

    private func enclosingPackage(of path: String) -> String? {
        // Items in the Trash are already deleted, so their structure does not matter.
        if isInTrash(path) { return nil }
        let folders = path.split(separator: "/").dropLast()
        return folders.first { PackageTypes.isPackage(name: String($0)) }.map(String.init)
    }

    private func isInTrash(_ path: String) -> Bool {
        if PathTools.contains(folder: home + "/.Trash", path: path) { return true }
        return path.split(separator: "/").contains { $0.lowercased() == ".trashes" }
    }

    private func caution(for path: String) -> Caution? {
        if isInTrash(path) { return nil }
        let cloud = [home + "/Library/Mobile Documents", home + "/Library/CloudStorage"] + syncedFolders
        if cloud.contains(where: { PathTools.contains(folder: $0, path: path) }) { return .syncedWithCloud }
        if PathTools.contains(folder: home + "/Library/Application Support/MobileSync", path: path) {
            return .deviceBackup
        }

        let name = PathTools.comparable(path).split(separator: "/").last.map(String.init) ?? ""
        let libraries = [
            ".photoslibrary", ".photolibrary", ".aplibrary", ".musiclibrary", ".tvlibrary",
            ".imovielibrary", ".fcpbundle", ".lrlibrary", ".backupbundle", ".sparsebundle", ".pvm",
            ".vmwarevm", ".utm",
        ]
        if libraries.contains(where: name.hasSuffix) { return .personalLibrary }

        let library = home + "/Library"
        if PathTools.contains(folder: library, path: path) {
            let caches = ["/Caches", "/Logs"].map { library + $0 }
            let isCache = caches.contains { PathTools.contains(folder: $0, path: path) }
            if !isCache, Self.isAppleIdentifier(name) { return .ownedByApple }
            let personal = ["/Mail", "/Messages", "/Calendars", "/Application Support/AddressBook"]
            if personal.contains(where: { PathTools.contains(folder: library + $0, path: path) }) {
                return .personalLibrary
            }
            return nil
        }
        if PathTools.contains(folder: home, path: path) { return nil }
        if path.lowercased().hasPrefix("/volumes/") { return nil }
        if Self.isAppleIdentifier(name) { return .ownedByApple }
        if PathTools.contains(folder: "/Applications", path: path) { return nil }
        return .sharedByAllUsers
    }

    static func isAppleIdentifier(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["com.apple.", "group.com.apple.", "systemgroup.com.apple.", "243lu875e5.groups.com.apple."]
            .contains(where: name.hasPrefix) || name.contains(".com.apple.")
    }
}
