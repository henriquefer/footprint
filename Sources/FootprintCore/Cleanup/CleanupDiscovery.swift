import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// An item that a rule found. It has no size yet.
struct CleanupCandidate: Sendable {
    let category: CleanupCatalog.Category
    /// A lower value wins when two items share data.
    let priority: Int
    let path: String
    var name: String
    var detail = ""
}

/// Lists folders without side effects: links are not followed and cloud content is not downloaded.
///
/// Use it from one thread only.
struct FolderLister {
    struct Entry {
        let name: String
        let kind: EntryKind
        let isDataless: Bool
    }

    private let reader = DirectoryReaders.make(includePrivateSize: false)
    private var cache: [String: [Entry]] = [:]
    /// Folders that exist, but that the app is not allowed to read.
    private(set) var unreadable: Set<String> = []

    /// Lists a folder that many rules need, and remembers the result.
    mutating func entries(of folder: String) -> [Entry] {
        if let known = cache[folder] { return known }
        let found = read(folder)
        cache[folder] = found
        return found
    }

    func entry(at path: String) -> Entry? {
        let name = (path as NSString).lastPathComponent
        return try? reader.probe(path: path) {
            Entry(name: name, kind: $0.kind, isDataless: $0.isDataless)
        }
    }

    /// The content of a folder. Empty when the folder is missing, a link or only in the cloud.
    mutating func read(_ folder: String) -> [Entry] {
        do throws(ReadFailure) {
            let root = try reader.probe(path: folder) {
                (kind: $0.kind, device: $0.deviceID, isDataless: $0.isDataless)
            }
            guard root.kind == .directory, !root.isDataless else { return [] }
            var result: [Entry] = []
            try reader.read(path: folder) { entry in
                // A mounted volume is not part of the folder that holds it.
                guard !entry.isMountPoint, entry.kind != .directory || entry.deviceID == root.device
                else { return }
                let name = String(decoding: entry.name, as: UTF8.self)
                result.append(Entry(name: name, kind: entry.kind, isDataless: entry.isDataless))
            }
            return result.sorted { $0.name < $1.name }
        } catch {
            if error.code == EACCES || error.code == EPERM { unreadable.insert(folder) }
            return []
        }
    }
}

/// One component of a rule pattern.
struct NameMatcher {
    private let alternatives: [Substring]

    init(_ component: Substring) {
        alternatives = component.split(separator: "|")
    }

    var literal: String? {
        guard alternatives.count == 1, !alternatives[0].contains("*") else { return nil }
        return String(alternatives[0])
    }

    /// Ignores case, as APFS does.
    func matches(_ name: String) -> Bool {
        let name = name.lowercased()
        return alternatives.contains { alternative in
            let pattern = alternative.lowercased()
            guard let star = pattern.firstIndex(of: "*") else { return name == pattern }
            let prefix = pattern[..<star]
            let suffix = pattern[pattern.index(after: star)...]
            return !name.hasPrefix(".") && name.count >= prefix.count + suffix.count
                && name.hasPrefix(prefix) && name.hasSuffix(suffix)
        }
    }
}

/// Finds the items of every category. Runs on one thread.
struct CleanupDiscovery {
    let home: String
    let applications: String
    let volumes: [VolumeInfo]
    let userID: UInt32
    let isCancelled: () -> Bool
    var lister = FolderLister()

    mutating func candidates() throws -> [CleanupCandidate] {
        var result = trashItems()
        for (index, rule) in CleanupCatalog.rules.enumerated() {
            try checkCancellation()
            for path in paths(matching: rule) {
                if let item = candidate(at: path, rule: rule, priority: index + 1) { result.append(item) }
            }
        }
        let afterRules = CleanupCatalog.rules.count + 1
        result += try projectItems(priority: afterRules, skipping: Set(result.map(\.path)))
        // Old downloads are what no other category explains, so they come last.
        result += downloadItems(priority: afterRules + 1)
        return result
    }

    func checkCancellation() throws {
        if isCancelled() { throw CancellationError() }
    }

    // MARK: Rules

    private mutating func paths(matching rule: CleanupCatalog.Rule) -> [String] {
        let matchers = rule.pattern.split(separator: "/").map(NameMatcher.init)
        var folders = [rule.base == .home ? home : applications]
        for (index, matcher) in matchers.enumerated() {
            let isLast = index == matchers.count - 1
            let kind = isLast ? rule.kind : .folder
            var next: [String] = []
            for folder in folders {
                // A literal name needs no listing, which some protected folders do not allow.
                if let name = matcher.literal {
                    let path = folder + "/" + name
                    guard let entry = lister.entry(at: path) else { continue }
                    // People move tool folders to other disks and leave a link with the same name.
                    let isLink = !isLast && entry.kind == .symbolicLink
                    if isLink || Self.accepts(entry, kind: kind) { next.append(path) }
                } else {
                    next += lister.entries(of: folder)
                        .filter { matcher.matches($0.name) && Self.accepts($0, kind: kind) }
                        .map { folder + "/" + $0.name }
                }
            }
            folders = next
        }
        return folders
    }

    /// Links are never items, because their size says nothing about their target.
    private static func accepts(_ entry: FolderLister.Entry, kind: CleanupCatalog.Kind) -> Bool {
        switch kind {
        case .any: return entry.kind == .directory || entry.kind == .file
        case .file: return entry.kind == .file
        case .folder: return entry.kind == .directory
        }
    }

    private func candidate(
        at path: String, rule: CleanupCatalog.Rule, priority: Int
    ) -> CleanupCandidate? {
        let fileName = (path as NSString).lastPathComponent
        var item = CleanupCandidate(
            category: rule.category, priority: priority, path: path, name: fileName)
        switch rule.naming {
        case .fileName:
            break
        case .fixed(let name):
            item.name = name
        case .owner(let levelsUp):
            var owner = path as NSString
            for _ in 0..<levelsUp { owner = owner.deletingLastPathComponent as NSString }
            item.detail = owner.lastPathComponent
        case .appCache:
            guard !CleanupCatalog.isProtectedCache(fileName) else { return nil }
            (item.name, item.detail) = CleanupNaming.app(fileName)
        case .containerCache:
            guard let names = CleanupNaming.containerCache(path) else { return nil }
            (item.name, item.detail) = names
        case .deviceBackup:
            (item.name, item.detail) = CleanupNaming.deviceBackup(path)
        case .simulator:
            guard let names = CleanupNaming.simulator(path) else { return nil }
            (item.name, item.detail) = names
        }
        if (path as NSString).deletingLastPathComponent == home + "/.cache",
            CleanupCatalog.mixedToolFolders.contains(fileName.lowercased())
        {
            return nil
        }
        return item
    }

    // MARK: Trash

    private mutating func trashItems() -> [CleanupCandidate] {
        let startup = volumes.first { $0.kind == .startup }?.name ?? "This Mac"
        var folders = [(path: home + "/.Trash", disk: startup)]
        for volume in volumes
        where volume.kind != .startup && volume.kind != .network && !volume.isReadOnly {
            let mount = PathTools.removingTrailingSlashes(volume.mountPath)
            folders.append((mount + "/.Trashes/\(userID)", volume.name))
        }

        let metadata: Set<String> = [".DS_Store", ".localized"]
        return folders.flatMap { folder in
            lister.entries(of: folder.path)
                .filter { !metadata.contains($0.name) && !$0.name.hasPrefix("._") }
                .filter { $0.kind == .file || $0.kind == .directory }
                .map { entry in
                    CleanupCandidate(
                        category: CleanupCatalog.trash, priority: 0,
                        path: folder.path + "/" + entry.name, name: entry.name, detail: folder.disk)
                }
        }
    }

    // MARK: Downloads

    private mutating func downloadItems(priority: Int) -> [CleanupCandidate] {
        let downloads = home + "/Downloads"
        return lister.entries(of: downloads)
            .filter { !$0.name.hasPrefix(".") && ($0.kind == .file || $0.kind == .directory) }
            .map { entry in
                CleanupCandidate(
                    category: CleanupCatalog.oldDownloads, priority: priority,
                    path: downloads + "/" + entry.name, name: entry.name)
            }
    }
}
