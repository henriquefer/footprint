import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Finds the folders that cloud services keep in sync. It reads one level and never follows links.
public enum CloudFolders {
    private static let iCloudDriveFolder = "com~apple~CloudDocs"

    private static let providers: [String: String] = [
        "GoogleDrive": "Google Drive",
        "ProtonDrive": "Proton Drive",
    ]

    public static func discover(home: String) -> [CloudFolder] {
        #if os(macOS)
        discover(
            home: home,
            displayName: { FileManager.default.displayName(atPath: $0) },
            isSynced: {
                FileManager.default.isUbiquitousItem(at: URL(fileURLWithPath: $0, isDirectory: true))
            })
        #else
        discover(home: home, displayName: { ($0 as NSString).lastPathComponent }, isSynced: { _ in false })
        #endif
    }

    static func discover(
        home: String, displayName: (String) -> String, isSynced: (String) -> Bool
    ) -> [CloudFolder] {
        let home = PathTools.removingTrailingSlashes(home)
        let documents = home + "/Library/Mobile Documents"
        var folders: [CloudFolder] = []

        let drive = "\(documents)/\(iCloudDriveFolder)"
        if isRealFolder(drive) {
            folders.append(CloudFolder(name: "iCloud Drive", path: drive, service: .iCloudDrive))
        }
        for name in ["Desktop", "Documents"] {
            let path = "\(home)/\(name)"
            if isRealFolder(path), isSynced(path) {
                folders.append(CloudFolder(name: name, path: path, service: .iCloudDrive))
            }
        }

        let apps = children(of: documents)
            .filter { $0.name != iCloudDriveFolder && hasContent($0.path) }
            .map { child in
                CloudFolder(
                    name: appName(fileName: child.name, displayName: displayName(child.path)),
                    path: child.path, service: .iCloudApp)
            }
        // iCloud is listed above. A second entry would count its files twice.
        let others = children(of: home + "/Library/CloudStorage")
            .filter { !$0.name.lowercased().hasPrefix("icloud") }
            .map { CloudFolder(name: providerName($0.name), path: $0.path, service: .thirdParty) }

        return folders + sorted(apps) + sorted(others)
    }

    /// Prefers the name that Finder shows. Else takes the last part of an identifier.
    static func appName(fileName: String, displayName: String) -> String {
        if !displayName.isEmpty, displayName != fileName { return displayName }
        return fileName.split(separator: "~").last.map(String.init) ?? fileName
    }

    /// `OneDrive-Personal` gives `OneDrive (Personal)`.
    static func providerName(_ folder: String) -> String {
        let parts = folder.split(separator: "-", maxSplits: 1).map(String.init)
        guard let first = parts.first else { return folder }
        let provider = providers[first] ?? first
        guard parts.count == 2, parts[1] != first else { return provider }
        return "\(provider) (\(parts[1]))"
    }

    /// The visible folders in `path`, without symbolic links.
    private static func children(of path: String) -> [(name: String, path: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .map { (name: $0, path: "\(path)/\($0)") }
            .filter { isRealFolder($0.path) }
    }

    private static func hasContent(_ path: String) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        // Finder leaves this file in folders that are otherwise empty.
        return names.contains { $0 != ".DS_Store" }
    }

    private static func isRealFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func sorted(_ folders: [CloudFolder]) -> [CloudFolder] {
        folders.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.path < second.path : order == .orderedAscending
        }
    }
}
