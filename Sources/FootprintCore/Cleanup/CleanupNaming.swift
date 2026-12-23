import Foundation

/// Readable names for items that have technical names on the disk.
enum CleanupNaming {
    private static let domains: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "me", "co", "de", "uk", "fr", "pt", "ai",
    ]
    /// Last labels that do not tell one app from another. `ShipIt` updates every Electron app.
    private static let vagueLabels: Set<String> = [
        "app", "client", "desktop", "mac", "macos", "osx", "ce", "beta", "agent", "daemon", "extension",
        "helper", "launcher", "menu", "service", "shipit", "updater",
    ]

    /// `com.spotify.client` becomes `Spotify`, with the identifier as the detail.
    static func app(_ identifier: String) -> (name: String, detail: String) {
        var labels = identifier.split(separator: ".")
        guard labels.count >= 3, domains.contains(labels[0].lowercased()) else { return (identifier, "") }
        while labels.count > 2, isVague(labels[labels.count - 1]) { labels.removeLast() }
        let label = labels[labels.count - 1]
        return (label.prefix(1).uppercased() + label.dropFirst(), identifier)
    }

    private static func isVague(_ label: Substring) -> Bool {
        vagueLabels.contains(label.lowercased()) || !label.contains(where: \.isLetter)
    }

    /// Names an item in `<container>/Data/Library/Caches`. `nil` when the person must keep it.
    static func containerCache(_ path: String) -> (name: String, detail: String)? {
        let fileName = (path as NSString).lastPathComponent
        var container = path
        for _ in 0..<4 { container = (container as NSString).deletingLastPathComponent }
        let folder = (container as NSString).lastPathComponent

        // Apps for iPhone and iPad have containers with a random name.
        let isRandomName = UUID(uuidString: folder) != nil
        let metadata = isRandomName
            ? propertyList(container + "/.com.apple.containermanagerd.metadata.plist") : nil
        let identifier = metadata?["MCMMetadataIdentifier"] as? String ?? folder
        guard !CleanupCatalog.isProtectedCache(identifier), !CleanupCatalog.isProtectedCache(fileName)
        else { return nil }

        let name = isRandomName && identifier == folder ? "Unknown App" : app(identifier).name
        let isMainCache = fileName.lowercased() == identifier.lowercased()
        return (name, isMainCache ? identifier : "\(identifier), \(fileName)")
    }

    static func deviceBackup(_ path: String) -> (name: String, detail: String) {
        let info = propertyList(path + "/Info.plist")
        let name = info?["Device Name"] as? String ?? (path as NSString).lastPathComponent
        guard let date = info?["Last Backup Date"] as? Date else { return (name, "") }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return (name, "Last backup: " + formatter.string(from: date))
    }

    /// `nil` when the folder is not a simulator device.
    static func simulator(_ path: String) -> (name: String, detail: String)? {
        guard UUID(uuidString: (path as NSString).lastPathComponent) != nil,
            let device = propertyList(path + "/device.plist"), let name = device["name"] as? String
        else { return nil }
        return (name, runtime(device["runtime"] as? String ?? ""))
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-17-5` becomes `iOS 17.5`.
    static func runtime(_ identifier: String) -> String {
        var parts = (identifier.split(separator: ".").last ?? "").split(separator: "-")
        guard parts.count > 1 else { return parts.first.map(String.init) ?? "" }
        let system = parts.removeFirst()
        return "\(system) \(parts.joined(separator: "."))"
    }

    private static func propertyList(_ path: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return value as? [String: Any]
    }
}
