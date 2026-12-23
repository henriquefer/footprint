import Foundation

/// Reads the identifiers and the names of an app bundle and of everything inside it.
struct BundleReader {
    private let reader = FolderReader()

    /// Folders of a bundle that contain other bundles with their own identifier.
    private static let partFolders = [
        "Library/LoginItems", "Library/SystemExtensions", "Library/Spotlight", "Library/QuickLook",
        "PlugIns", "Extensions", "XPCServices", "Helpers", "Watch",
    ]
    /// Folders with many other files. Only the apps in them count.
    private static let appFolders = ["Frameworks", "Resources", "MacOS", "SharedSupport", "Applications"]
    private static let maximumNesting = 3

    /// A folder such as `com.example.app` ends like an app, but it is an ordinary folder. A folder that
    /// is not readable counts as a bundle.
    static func isBundle(_ path: String) -> Bool {
        ["/Contents", "/Wrapper", "/Info.plist", "/Resources/Info.plist"].contains {
            if case .missing = PathTarget(path + $0) { return false }
            return true
        }
    }

    /// The bundle that has the code signature. An iPhone app is inside a folder without one.
    static func signedBundle(atPath path: String) -> String { Content(path).bundle }

    func app(atPath path: String) -> InstalledApp {
        let content = Content(path)
        let info = PropertyListFile.dictionary(atPath: content.infoPath) ?? [:]
        var app = InstalledApp(
            bundleID: info["CFBundleIdentifier"] as? String ?? "",
            names: Self.names(info: info, path: path), path: path)
        collectParts(of: content, info: info, nesting: 0, into: &app)
        app.embeddedIDs.remove(app.bundleID)
        return app
    }

    /// Parts that can have shared containers of their own.
    func signedParts(ofBundle path: String) -> [String] {
        let content = Content(path)
        return ["PlugIns", "Extensions", "Library/LoginItems"].flatMap { folder in
            reader.entriesIfReadable(of: content.path + "/" + folder)
                .filter { $0.kind == .directory }
                .map { "\(content.path)/\(folder)/\($0.name)" }
        }
    }

    // MARK: Parts

    private func collectParts(
        of content: Content, info: [String: Any], nesting: Int, into app: inout InstalledApp
    ) {
        if let tools = info["SMPrivilegedExecutables"] as? [String: Any] {
            app.embeddedIDs.formUnion(tools.keys)
        }
        for folder in ["Library/LaunchAgents", "Library/LaunchDaemons"] {
            for entry in entries(content, folder) where entry.name.hasSuffix(".plist") {
                app.embeddedIDs.insert(String(entry.name.dropLast(6)))
                let job = PropertyListFile.dictionary(atPath: "\(content.path)/\(folder)/\(entry.name)")
                if let label = job?["Label"] as? String { app.embeddedIDs.insert(label) }
            }
        }
        // The name of a privileged helper tool is its identifier.
        app.embeddedIDs.formUnion(entries(content, "Library/LaunchServices").map(\.name))
        app.names.formUnion(updaterNames(content))

        guard nesting < Self.maximumNesting else { return }
        for folder in Self.partFolders {
            for entry in entries(content, folder) where entry.kind == .directory {
                collectPart("\(content.path)/\(folder)/\(entry.name)", nesting: nesting, into: &app)
            }
        }
        for folder in Self.appFolders {
            for entry in entries(content, folder)
            where entry.kind == .directory && entry.name.hasSuffix(".app") {
                collectPart("\(content.path)/\(folder)/\(entry.name)", nesting: nesting, into: &app)
            }
        }
    }

    private func collectPart(_ path: String, nesting: Int, into app: inout InstalledApp) {
        let content = Content(path)
        guard let info = PropertyListFile.dictionary(atPath: content.infoPath) else { return }
        if let identifier = info["CFBundleIdentifier"] as? String { app.embeddedIDs.insert(identifier) }
        collectParts(of: content, info: info, nesting: nesting + 1, into: &app)
    }

    private func entries(_ content: Content, _ folder: String) -> [FolderReader.Entry] {
        reader.entriesIfReadable(of: content.path + "/" + folder)
    }

    // MARK: Names

    private static func names(info: [String: Any], path: String) -> Set<String> {
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let keys = ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"]
        let names = [fileName] + keys.compactMap { info[$0] as? String }
        return Set(names.filter { !$0.isEmpty })
    }

    /// Electron apps write the name of their update cache in this file.
    private func updaterNames(_ content: Content) -> [String] {
        let data = FileManager.default.contents(atPath: content.path + "/Resources/app-update.yml")
        let prefix = "updaterCacheDirName:"
        return String(decoding: data ?? Data(), as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix(prefix) }
            .map { $0.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) }
    }
}

/// The layout of a bundle. macOS and iOS use different folders.
private struct Content {
    let bundle: String
    /// The folder that contains `PlugIns` and similar folders.
    let path: String
    let infoPath: String

    init(_ bundle: String) {
        // An iOS app on a Mac is in a folder with the name of the app.
        let wrapper = bundle + "/Wrapper"
        let wrapped = PathTools.exists(wrapper)
            ? FolderReader().entriesIfReadable(of: wrapper).first { $0.name.hasSuffix(".app") } : nil
        let bundle = wrapped.map { "\(wrapper)/\($0.name)" } ?? bundle
        self.bundle = bundle
        if PathTools.exists(bundle + "/Contents") {
            path = bundle + "/Contents"
            infoPath = path + "/Info.plist"
        } else {
            path = bundle
            let isFramework = !PathTools.exists(bundle + "/Info.plist")
            infoPath = bundle + (isFramework ? "/Resources/Info.plist" : "/Info.plist")
        }
    }
}
