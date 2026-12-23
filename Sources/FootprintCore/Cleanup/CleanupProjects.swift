import Foundation

/// The search for dependencies and build output inside the projects of the home folder.
extension CleanupDiscovery {
    /// Deeper folders are rarely projects, and the search must stay short.
    private static let maximumProjectDepth = 7

    private struct Dependency {
        /// One of these names must be next to the folder. It tells the tool what to create again.
        var siblings: Set<String>
        /// One of these names must be inside the folder. A person can also use a name like `build`
        /// or `target`, so this shows that a tool made the folder.
        var contents: Set<String> = []
    }

    private static let gradleFiles: Set<String> = ["build.gradle", "build.gradle.kts"]
    private static let pythonEnvironment = Dependency(
        siblings: ["requirements.txt", "pyproject.toml", "Pipfile", "setup.py"], contents: ["pyvenv.cfg"])

    private static let dependencies: [String: Dependency] = [
        "node_modules": Dependency(siblings: ["package.json"]),
        ".next": Dependency(siblings: ["package.json"]),
        ".nuxt": Dependency(siblings: ["package.json"]),
        "Pods": Dependency(siblings: ["Podfile"], contents: ["Manifest.lock"]),
        ".venv": pythonEnvironment,
        "venv": pythonEnvironment,
        "target": Dependency(siblings: ["Cargo.toml"], contents: [".rustc_info.json", "CACHEDIR.TAG"]),
        ".build": Dependency(siblings: ["Package.swift"]),
        "build": Dependency(siblings: gradleFiles, contents: ["tmp", "intermediates", "classes"]),
        ".gradle": Dependency(siblings: gradleFiles.union(["settings.gradle", "settings.gradle.kts"])),
        "vendor": Dependency(siblings: ["composer.json"], contents: ["autoload.php"]),
    ]

    /// Large folders of tools. A project inside them is not the work of the person.
    private static let toolFolders: Set<String> = ["node_modules", "venv", "site-packages"]

    /// Folders of cloud services. A deletion there also removes the files from the cloud.
    private static let cloudFolderPrefixes = [
        "dropbox", "google drive", "onedrive", "icloud drive", "creative cloud files", "nextcloud",
        "owncloud", "pcloud", "proton drive", "synologydrive", "tresorit", "yandex.disk",
    ]
    private static let cloudFolderNames: Set<String> = [
        "box", "box sync", "kdrive", "mega", "megasync", "seafile", "sync", "syncthing",
    ]

    /// - Parameter known: Items that the rules found. The search does not enter them.
    mutating func projectItems(
        priority: Int, skipping known: Set<String>
    ) throws -> [CleanupCandidate] {
        var result: [CleanupCandidate] = []
        var folders = [(path: home, depth: 0)]
        while let folder = folders.popLast() {
            try checkCancellation()
            // A home folder can have a million files, so nothing remembers these lists.
            let entries = lister.read(folder.path)
            let names = Set(entries.map(\.name))
            for entry in entries where entry.kind == .directory && !entry.isDataless {
                let path = folder.path + "/" + entry.name
                if known.contains(path) { continue }
                if let dependency = Self.dependencies[entry.name],
                    isMatch(dependency, at: path, siblings: names, depth: folder.depth)
                {
                    result.append(projectItem(at: path, priority: priority))
                } else if folder.depth + 1 < Self.maximumProjectDepth,
                    Self.isSearchable(entry.name, depth: folder.depth)
                {
                    folders.append((path, folder.depth + 1))
                }
            }
        }
        return result
    }

    private func isMatch(
        _ dependency: Dependency, at path: String, siblings: Set<String>, depth: Int
    ) -> Bool {
        // Hidden folders at the top of the home folder belong to tools, not to a project.
        if depth == 0, (path as NSString).lastPathComponent.hasPrefix(".") { return false }
        guard !dependency.siblings.isDisjoint(with: siblings) else { return false }
        return dependency.contents.isEmpty
            || dependency.contents.contains { lister.entry(at: path + "/" + $0) != nil }
    }

    private static func isSearchable(_ name: String, depth: Int) -> Bool {
        if name.hasPrefix(".") || toolFolders.contains(name) || PackageTypes.isPackage(name: name) {
            return false
        }
        guard depth == 0 else { return true }
        let lower = name.lowercased()
        return lower != "library" && !cloudFolderNames.contains(lower)
            && !cloudFolderPrefixes.contains(where: lower.hasPrefix)
    }

    private func projectItem(at path: String, priority: Int) -> CleanupCandidate {
        let project = (path as NSString).deletingLastPathComponent
        let folder = (path as NSString).lastPathComponent
        let shortPath = "~" + project.dropFirst(home.count)
        return CleanupCandidate(
            category: CleanupCatalog.projectDependencies, priority: priority, path: path,
            name: "\((project as NSString).lastPathComponent) (\(folder))", detail: shortPath)
    }
}
