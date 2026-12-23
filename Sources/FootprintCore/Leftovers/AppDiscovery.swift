import Foundation

/// Finds the apps on this Mac.
///
/// The data of an app that this search misses looks like a leftover. So the search covers every
/// place that installers use, and also bundles that are not apps, such as audio plug-ins.
struct AppDiscovery: Sendable {
    /// Facts from the code signature of a bundle.
    struct Signature: Sendable {
        var teamID: String?
        var appGroups: Set<String> = []
    }

    private struct SearchFolder {
        let path: String
        /// How many levels of folders to enter below `path`.
        let depth: Int
        var extensions = AppDiscovery.appExtensions
    }

    private static let appExtensions: Set<String> = ["app"]
    private static let pluginExtensions: Set<String> = [
        "app", "prefpane", "component", "vst", "vst3", "clap", "aaxplugin", "driver", "plugin", "bundle",
        "qlgenerator", "mdimporter", "saver", "kext", "systemextension", "dext", "fs", "framework",
        "service", "colorpicker", "webplugin", "appex", "fxplug", "osax",
    ]
    private static let concurrentReads = 8

    let home: String
    /// The startup disk without a trailing slash, so it is empty on a real Mac.
    private let root: String
    /// Paths of apps from another source. They can be old, and they can be inside other apps.
    private let otherApps: [String]
    private let signature: @Sendable (_ bundlePath: String) -> Signature

    init(
        home: String, systemRoot: String = "/", otherApps: [String] = [],
        signature: @escaping @Sendable (String) -> Signature
    ) {
        self.home = PathTools.removingTrailingSlashes(home)
        root = systemRoot == "/" ? "" : PathTools.removingTrailingSlashes(systemRoot)
        self.otherApps = otherApps
        self.signature = signature
    }

    /// Returns an empty list when the task was cancelled, and when `/Applications` is not readable.
    /// With a part of the apps, the data of all the others looks like leftovers.
    func apps() async -> [InstalledApp] {
        guard (try? FolderReader().entries(of: root + "/Applications")) != nil else { return [] }
        let bundles = findBundles()
        return await withTaskGroup(of: InstalledApp.self) { group in
            var next = bundles.makeIterator()
            for _ in 0..<Self.concurrentReads {
                if let bundle = next.next() { group.addTask { read(bundle) } }
            }
            var apps = dockApps()
            while let app = await group.next() {
                apps.append(app)
                if let bundle = next.next() { group.addTask { read(bundle) } }
            }
            return Task.isCancelled ? [] : apps.sorted { $0.path < $1.path }
        }
    }

    // MARK: Search

    private struct Bundle: Sendable {
        let path: String
        /// The folder of the app inside the search folder, for example `Python 3.13`.
        let folderName: String?
    }

    private func searchFolders(_ reader: FolderReader) -> [SearchFolder] {
        let plugins = Self.pluginExtensions
        var folders = [
            SearchFolder(path: root + "/Applications", depth: 3),
            SearchFolder(path: root + "/System/Applications", depth: 1),
            SearchFolder(path: root + "/System/Library/CoreServices", depth: 1),
            SearchFolder(path: root + "/Library/Application Support", depth: 3),
            SearchFolder(path: root + "/Library/SystemExtensions", depth: 1, extensions: plugins),
            // Plug-ins of Pro Tools, Premiere, Final Cut Pro and other video editors.
            SearchFolder(
                path: root + "/Library/Application Support/Avid/Audio/Plug-Ins", depth: 2,
                extensions: plugins),
            SearchFolder(
                path: root + "/Library/Application Support/Adobe/Common/Plug-ins", depth: 3,
                extensions: plugins),
            SearchFolder(path: root + "/Library/OFX/Plugins", depth: 2, extensions: plugins),
            SearchFolder(path: root + "/Library/Plug-Ins", depth: 2, extensions: plugins),
            SearchFolder(path: root + "/Library/Extensions", depth: 0, extensions: plugins),
            SearchFolder(path: root + "/Library/Filesystems", depth: 0, extensions: plugins),
            SearchFolder(path: root + "/Library/Frameworks", depth: 0, extensions: plugins),
            SearchFolder(path: root + "/Library/CoreMediaIO/Plug-Ins", depth: 2, extensions: plugins),
            SearchFolder(path: root + "/Library/Printers", depth: 3, extensions: plugins),
            SearchFolder(path: root + "/Library/Image Capture", depth: 2, extensions: plugins),
            // Epic and Riot install their games here.
            SearchFolder(path: root + "/Users/Shared", depth: 3),
            SearchFolder(path: home + "/Applications", depth: 3),
            SearchFolder(path: home + "/Applications (Parallels)", depth: 2),
            SearchFolder(path: home + "/Library/Application Support/JetBrains/Toolbox/apps", depth: 3),
        ]
        for homebrew in ["/opt/homebrew", "/usr/local"] {
            folders.append(SearchFolder(path: root + homebrew + "/Caskroom", depth: 2))
            folders.append(SearchFolder(path: root + homebrew + "/Cellar", depth: 2))
        }
        for library in [root + "/Library", home + "/Library"] {
            for (name, depth) in [
                ("PreferencePanes", 0), ("Input Methods", 1), ("Audio/Plug-Ins", 3), ("QuickLook", 0),
                ("Internet Plug-Ins", 0), ("Screen Savers", 0), ("Spotlight", 0), ("Services", 0),
                ("Audio/MIDI Drivers", 0), ("ScriptingAdditions", 0), ("ColorPickers", 0),
            ] {
                folders.append(SearchFolder(path: "\(library)/\(name)", depth: depth, extensions: plugins))
            }
        }
        for library in steamLibraries() {
            folders.append(SearchFolder(path: library + "/steamapps/common", depth: 3))
        }
        // Apps can live on an external disk.
        let startupDisk = PathTools.resolvingSymbolicLinks(root.isEmpty ? "/" : root)
        for volume in reader.entriesIfReadable(of: root + "/Volumes") {
            let path = root + "/Volumes/" + volume.name
            guard PathTools.resolvingSymbolicLinks(path) != startupDisk else { continue }
            folders.append(SearchFolder(path: path, depth: 0))
            folders.append(SearchFolder(path: path + "/Applications", depth: 3))
        }
        return folders
    }

    /// Steam lists its game folders in a file, because they can be on several disks.
    private func steamLibraries() -> [String] {
        let steam = home + "/Library/Application Support/Steam"
        let list = FileManager.default.contents(atPath: steam + "/steamapps/libraryfolders.vdf")
        let lines = String(decoding: list ?? Data(), as: UTF8.self).split(whereSeparator: \.isNewline)
        let others = lines.compactMap { line -> String? in
            // For example: "path"    "/Volumes/Games/SteamLibrary"
            let parts = line.split(separator: "\"").filter { !$0.allSatisfy(\.isWhitespace) }
            return parts.count == 2 && parts[0] == "path" ? String(parts[1]) : nil
        }
        return [steam] + others
    }

    private func findBundles() -> [Bundle] {
        let reader = FolderReader()
        var visited: [String: Int] = [:]
        var bundles: [Bundle] = []
        for folder in searchFolders(reader) {
            search(folder.path, folder: folder, level: 0, reader: reader, visited: &visited, into: &bundles)
        }
        let location = { (path: String) in PathTools.comparable(PathTools.resolvingSymbolicLinks(path)) }
        var known = Set(bundles.map { location($0.path) })
        for path in otherApps where SystemApps.isInstalledLocation(path) && !Self.isInsideApp(path) {
            if known.insert(location(path)).inserted { bundles.append(Bundle(path: path, folderName: nil)) }
        }
        return bundles
    }

    private static func isInsideApp(_ path: String) -> Bool {
        path.split(separator: "/").dropLast().contains { $0.lowercased().hasSuffix(".app") }
    }

    private func search(
        _ path: String, folder: SearchFolder, level: Int, reader: FolderReader,
        visited: inout [String: Int], into bundles: inout [Bundle]
    ) {
        // People move folders to other disks and leave a link, so links count. To end loops, enter a
        // folder again only when there are more levels left than before.
        let levels = folder.depth - level
        let location = PathTools.resolvingSymbolicLinks(path)
        guard !Task.isCancelled, levels > visited[location] ?? -1 else { return }
        visited[location] = levels
        for entry in reader.entriesIfReadable(of: path) {
            guard entry.kind == .directory || entry.kind == .symbolicLink else { continue }
            let item = path + "/" + entry.name
            let suffix = (entry.name as NSString).pathExtension.lowercased()
            if folder.extensions.contains(suffix), MissingDisk.contains(item, root: root) {
                bundles.append(Bundle(path: item, folderName: nil))
                continue
            }
            guard case .folder = PathTarget(item) else { continue }
            if folder.extensions.contains(suffix), BundleReader.isBundle(item) {
                let parent = level == 0 ? nil : (path as NSString).lastPathComponent
                bundles.append(Bundle(path: item, folderName: parent))
            } else if level < folder.depth, !PackageTypes.isPackage(name: entry.name) || suffix == "app" {
                search(
                    item, folder: folder, level: level + 1, reader: reader, visited: &visited,
                    into: &bundles)
            }
        }
    }

    /// Apps in the Dock that are on a disk that is not connected now.
    private func dockApps() -> [InstalledApp] {
        let dock = PropertyListFile.dictionary(atPath: home + "/Library/Preferences/com.apple.dock.plist")
        let tiles = dock?["persistent-apps"] as? [[String: Any]] ?? []
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any],
                let file = data["file-data"] as? [String: Any],
                let path = (file["_CFURLString"] as? String).flatMap({ URL(string: $0)?.path }),
                MissingDisk.contains(path, root: root)
            else { return nil }
            let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let names = [fileName, data["file-label"] as? String ?? ""].filter { !$0.isEmpty }
            return InstalledApp(
                bundleID: data["bundle-identifier"] as? String ?? "", names: Set(names), path: path)
        }
    }

    // MARK: Reading

    private func read(_ bundle: Bundle) -> InstalledApp {
        var app = BundleReader().app(atPath: bundle.path)
        if let folderName = bundle.folderName { app.names.insert(folderName) }
        // Nothing of Apple is ever a leftover, so its signatures do not matter.
        guard !bundle.path.hasPrefix(root + "/System/") else { return app }

        let own = signature(BundleReader.signedBundle(atPath: bundle.path))
        app.teamID = own.teamID
        app.appGroups = own.appGroups
        for part in BundleReader().signedParts(ofBundle: bundle.path) {
            app.appGroups.formUnion(signature(part).appGroups)
        }
        return app
    }
}
