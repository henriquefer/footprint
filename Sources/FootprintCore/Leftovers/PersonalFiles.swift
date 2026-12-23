import Foundation

/// Looks for files that the person made, such as documents, messages, passwords and saved games.
///
/// Many apps keep them in the Library, and often no other copy exists. When the app is gone, these
/// files still have a value, so nobody may delete them without a look.
enum PersonalFiles {
    private static let maximumDepth = 12
    private static let maximumEntries = 5_000

    /// Returns `true` also when the search ends before it has seen every folder.
    static func canBe(in item: LeftoverCandidate) -> Bool {
        let locations: [LeftoverItem.Location] = [.applicationSupport, .container, .groupContainer]
        guard locations.contains(item.location) else { return false }
        if item.fileSize != nil { return isPersonal(fileName: (item.path as NSString).lastPathComponent) }

        let reader = FolderReader()
        var folders = [item.path]
        var remaining = maximumEntries
        for _ in 0..<maximumDepth {
            var next: [String] = []
            for folder in folders {
                let entries: [FolderReader.Entry]
                do {
                    entries = try reader.entries(of: folder)
                } catch {
                    if error.code == ENOENT { continue }
                    return true
                }
                let isPersonalFolder = personalFolders.contains(
                    NameKey.normalized((folder as NSString).lastPathComponent))
                for entry in entries where entry.kind == .file || entry.kind == .directory {
                    remaining -= 1
                    if remaining < 0 || isPersonalFolder || isPersonal(fileName: entry.name) { return true }
                    if entry.kind == .directory, !ignoredFolders.contains(NameKey.normalized(entry.name)) {
                        next.append(folder + "/" + entry.name)
                    }
                }
            }
            folders = next
        }
        return !folders.isEmpty
    }

    private static func isPersonal(fileName: String) -> Bool {
        let name = fileName.lowercased()
        if ignoredFiles.contains(name) { return false }
        return personalFiles.contains(NameKey.normalized(name))
            || personalExtensions.contains((name as NSString).pathExtension)
    }

    /// Chromium and macOS write these databases for every app.
    private static let ignoredFiles: Set<String> = ["databases.db", "cache.db"]

    /// The app makes this data again, or the person never sees it.
    private static let ignoredFolders: Set<String> = [
        "cache", "caches", "codecache", "gpucache", "shadercache", "dawncache", "cookies", "crashes",
        "crashpad", "crashreports", "httpstorages", "logs", "measurement", "savedapplicationstate",
        "sentry", "serviceworker", "webkit",
    ]

    private static let personalFolders: Set<String> = [
        "attachments", "backup", "backups", "bottles", "documents", "drafts", "exports", "journals",
        "keystore", "keystores", "mail", "messages", "notebooks", "notes", "postbox", "presets",
        "profiles", "projects", "recordings", "savedata", "savedgames", "savegames", "saves",
        "screenshots", "snippets", "userdata", "vault", "vaults", "virtualmachines", "vms", "wallet",
        "wallets", "worlds",
    ]

    /// Names without punctuation: passwords and bookmarks of browsers, wallets, and databases.
    private static let personalFiles: Set<String> = [
        "bookmarks", "dockerraw", "ibdata1", "key4db", "logindata", "loginsjson", "pgversion", "walletdat",
    ]

    private static let personalExtensions: Set<String> = [
        "agilekeychain", "anki2", "db", "doc", "docx", "kdbx", "opvault", "photoslibrary", "pptx",
        "pvm", "qcow2", "realm", "rtf", "rtfd", "sparsebundle", "sparseimage", "sqlite", "sqlite3",
        "storedata", "utm", "vdi", "vmdk", "vmwarevm", "wallet", "xlsx",
    ]
}
