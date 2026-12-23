import Foundation

/// A file or folder in a Library that belongs to one app or to one developer.
struct LeftoverCandidate: Sendable {
    let path: String
    let location: LeftoverItem.Location
    let isSystemWide: Bool
    /// The file name without the parts that every item in its folder has, such as `.plist`.
    let name: String
    /// All the identifiers that name the owner. Empty when the name is an ordinary name.
    var identifiers: [LeftoverIdentifier] = []
    /// The name can be an identifier by accident, for example `io.cache` or `Example.settings.v2`.
    var isWeakIdentifier = false
    var launchItem: LaunchItem?
    /// Known for files. The size of a folder needs a scan.
    var fileSize: (allocated: Int64, modified: Date)?

    /// The team and the name of a shared container without an identifier, such as `UBF8T346G9.Office`.
    var plainName: (team: String?, name: String) {
        let (team, labels) = LeftoverIdentifier.splitPrefix(of: name)
        return (team, labels.joined(separator: "."))
    }
}

/// Finds the candidates in `~/Library` and `/Library`.
struct LibraryReader {
    private(set) var candidates: [LeftoverCandidate] = []
    private(set) var unreadablePaths: [String] = []

    private typealias Entry = FolderReader.Entry
    private typealias Location = LeftoverItem.Location

    private let root: String
    private let reader = FolderReader()

    init(home: String, root: String) throws {
        self.root = root
        try read(library: home + "/Library", isSystemWide: false)
        try read(library: root + "/Library", isSystemWide: true)
    }

    private mutating func read(library: String, isSystemWide: Bool) throws {
        for (folder, location) in [
            ("Application Support", Location.applicationSupport), ("Caches", .cache), ("Logs", .logs),
        ] {
            try read(library, folder, location, isSystemWide) { entry in Self.ordinary(entry) }
        }
        try read(library, "Preferences", .preferences, isSystemWide) { entry in
            Self.suffixed(entry, ".plist", kind: .file).map(Self.weakIfUnusual)
        }
        try read(library, "Preferences/ByHost", .preferences, isSystemWide) { entry in
            Self.suffixed(entry, ".plist", kind: .file).flatMap(Self.withoutHostID).map(Self.weakIfUnusual)
        }
        let root = root
        for folder in ["LaunchAgents", "LaunchDaemons"] {
            let path = "\(library)/\(folder)/"
            try read(library, folder, .launchItem, isSystemWide) { entry in
                Self.launchItem(entry, path: path + entry.name, root: root)
            }
        }
        if isSystemWide {
            try read(library, "PrivilegedHelperTools", .helperTool, true) { entry in Self.exact(entry.name) }
            return
        }

        for (folder, location) in [
            ("Containers", Location.container), ("Group Containers", .groupContainer),
        ] {
            let path = "\(library)/\(folder)/"
            try read(library, folder, location, false) { entry in
                // macOS gives a container the identifier of its app. An app chooses the name of a group.
                let draft = Self.container(entry, path: path + entry.name)
                return location == .groupContainer ? draft.map(Self.weakIfUnusual) : draft
            }
        }
        try read(library, "Application Scripts", .script, false) { entry in
            guard entry.kind == .directory else { return nil }
            // The scripts of a shared container have the name of the container.
            let hasTeam = LeftoverIdentifier.splitPrefix(of: entry.name).team != nil
            return Self.exact(entry.name) ?? (hasTeam ? Draft(name: entry.name) : nil)
        }
        try read(library, "Saved Application State", .savedState, false) { entry in
            Self.suffixed(entry, ".savedState", kind: .directory)
        }
        for folder in ["HTTPStorages", "WebKit", "Cookies"] {
            try read(library, folder, .webData, false) { entry in
                entry.kind == .directory
                    ? Self.exact(entry.name) : Self.suffixed(entry, ".binarycookies", kind: .file)
            }
        }
    }

    private mutating func read(
        _ library: String, _ folder: String, _ location: Location, _ isSystemWide: Bool,
        _ parse: (Entry) -> Draft?
    ) throws {
        try Task.checkCancellation()
        let path = library + "/" + folder
        let entries: [Entry]
        do {
            entries = try reader.entries(of: path)
        } catch {
            // EPERM comes from the privacy protection of macOS. Outside the home folder, EACCES means
            // that the folder belongs to the administrator, and Full Disk Access does not help.
            let needsPermission = error.code == EPERM || (error.code == EACCES && !isSystemWide)
            if needsPermission { unreadablePaths.append(path) }
            return
        }
        // A symbolic link uses no space, and its target can be anything.
        for entry in entries where entry.kind == .file || entry.kind == .directory {
            guard let draft = parse(entry) else { continue }
            candidates.append(
                LeftoverCandidate(
                    path: path + "/" + entry.name, location: location, isSystemWide: isSystemWide,
                    name: draft.name, identifiers: draft.identifiers,
                    isWeakIdentifier: draft.isWeakIdentifier, launchItem: draft.launchItem,
                    fileSize: entry.kind == .file ? (entry.allocated, entry.modified) : nil))
        }
    }

    // MARK: Names

    private struct Draft {
        var name: String
        var identifiers: [LeftoverIdentifier] = []
        var isWeakIdentifier = false
        var launchItem: LaunchItem?
    }

    /// Application Support, Caches and Logs contain identifiers and ordinary names.
    private static func ordinary(_ entry: Entry) -> Draft? {
        if entry.kind == .directory {
            var name = entry.name
            if name.hasSuffix(".localized") { name.removeLast(10) }
            if let identifier = LeftoverIdentifier(name, isStrict: true) {
                let isWeak = identifier.fullKey.filter { $0 == "." }.count == 1 && !identifier.isShared
                return Draft(name: name, identifiers: [identifier], isWeakIdentifier: isWeak)
            }
            return PackageTypes.isPackage(name: name) ? nil : Draft(name: name)
        }
        // A file needs a complete identifier, because `io.log` or `app.v1.db` can belong to anyone.
        let suffixes: Set<String> = ["plist", "log", "db", "sqlite", "json", "cache", "dat", "txt", "lock"]
        let suffix = (entry.name as NSString).pathExtension.lowercased()
        let name = suffixes.contains(suffix) ? (entry.name as NSString).deletingPathExtension : entry.name
        guard name.filter({ $0 == "." }).count >= 2 else { return nil }
        return LeftoverIdentifier(name, isStrict: true).map { Draft(name: name, identifiers: [$0]) }
    }

    /// The whole name is the identifier.
    private static func exact(_ name: String) -> Draft? {
        LeftoverIdentifier(name).map { Draft(name: name, identifiers: [$0]) }
    }

    private static func suffixed(_ entry: Entry, _ suffix: String, kind: EntryKind) -> Draft? {
        guard entry.kind == kind, entry.name.hasSuffix(suffix) else { return nil }
        return exact(String(entry.name.dropLast(suffix.count)))
    }

    /// For folders where an app can use any name.
    private static func weakIfUnusual(_ draft: Draft) -> Draft {
        var draft = draft
        draft.isWeakIdentifier = draft.identifiers.allSatisfy(\.isUnusual)
        return draft
    }

    /// Settings for one Mac have the identifier of the Mac at the end of the name.
    private static func withoutHostID(_ draft: Draft) -> Draft? {
        guard let dot = draft.name.lastIndex(of: ".") else { return nil }
        let last = String(draft.name[draft.name.index(after: dot)...])
        let isNetworkAddress = last.count == 12 && last.allSatisfy(\.isHexDigit)
        guard isNetworkAddress || UUID(uuidString: last) != nil else { return draft }
        let name = String(draft.name[..<dot])
        return LeftoverIdentifier(name).map { Draft(name: name, identifiers: [$0]) }
    }

    private static func container(_ entry: Entry, path: String) -> Draft? {
        guard entry.kind == .directory else { return nil }
        let folder = LeftoverIdentifier(entry.name)
        // Do not read the containers of Apple. macOS can ask the person for a permission.
        if let folder, LeftoverExclusions.isApple(folder) { return nil }

        let metadata = PropertyListFile.dictionary(
            atPath: path + "/.com.apple.containermanagerd.metadata.plist")
        let real = metadata?["MCMMetadataIdentifier"] as? String
        let identifiers = [real.flatMap { LeftoverIdentifier($0) }, folder].compactMap { $0 }
        if !identifiers.isEmpty { return Draft(name: real ?? entry.name, identifiers: identifiers) }

        // The folder of an iOS app has a random name. Without metadata its owner is not known, and
        // the matcher drops random names.
        return Draft(name: real ?? entry.name)
    }

    private static func launchItem(_ entry: Entry, path: String, root: String) -> Draft? {
        guard entry.kind == .file, entry.name.hasSuffix(".plist") else { return nil }
        guard let item = LaunchItem(path: path, root: root) else { return nil }
        let fileName = String(entry.name.dropLast(6))
        let names = [item.label, fileName].compactMap { $0 }.filter { !$0.isEmpty }
        return Draft(
            name: names[0], identifiers: names.compactMap { LeftoverIdentifier($0) }, launchItem: item)
    }
}
