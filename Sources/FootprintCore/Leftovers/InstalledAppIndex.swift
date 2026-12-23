import Foundation

/// Answers one question: does an installed app own this identifier or this name?
///
/// The answer is "yes" more often than strictly correct. A missed leftover costs some disk space,
/// but the deletion of data that is in use costs the person's work.
public struct InstalledAppIndex: Sendable {
    /// How an identifier that no installed app owns relates to the installed apps.
    enum Relation: Int, Comparable {
        case none
        /// Another app of the same developer is installed.
        case sameVendor
        /// An installed app with another identifier has the same name.
        case sameName

        static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
    }

    /// No app was found. A Mac always has apps, so the search itself failed.
    let isEmpty: Bool

    private let isKnownToSystem: @Sendable (String) -> Bool
    /// Every folder that contains an app, at any depth.
    private var appFolders: Set<String> = []

    /// Identifiers of apps, of their parts and of their shared containers.
    private var identifiers: Set<String> = []
    /// Every shorter identifier that one of `identifiers` continues.
    private var ancestors: Set<String> = []
    private var vendors: Set<String> = []
    private var teams: Set<String> = []
    /// Names that must match completely.
    private var exactNames: Set<String> = []
    /// Names of apps and developers, but not of Apple. The start of the name is enough for a match.
    private var names: Set<String> = []
    /// `names` in order, to find the names that start with some letters.
    private var sortedNames: [String] = []
    /// Names of apps that are not from Apple, without the names of their developers.
    private var productNames: Set<String> = []

    /// - Parameters:
    ///   - apps: The apps that are installed now.
    ///   - isKnownToSystem: Returns `true` when macOS can open an app with this identifier. It finds
    ///     apps in unusual places.
    public init(
        apps: [InstalledApp],
        isKnownToSystem: @escaping @Sendable (String) -> Bool = { _ in false }
    ) {
        self.isKnownToSystem = isKnownToSystem
        isEmpty = apps.isEmpty
        for app in apps { add(app) }
        sortedNames = names.sorted()
    }

    // MARK: Building

    private mutating func add(_ app: InstalledApp) {
        var folder = PathTools.comparable(app.path)
        while let slash = folder.lastIndex(of: "/"), slash != folder.startIndex {
            folder = String(folder[..<slash])
            guard appFolders.insert(folder).inserted else { break }
        }
        if let team = app.teamID, !team.isEmpty { teams.insert(team) }
        for text in [app.bundleID] + app.embeddedIDs + app.appGroups where !text.isEmpty {
            add(identifier: text)
        }

        let main = LeftoverIdentifier(app.bundleID)
        let isApple = main.map(LeftoverExclusions.isApple) ?? app.bundleID.lowercased().hasPrefix("com.apple")
        for text in app.embeddedIDs { exactNames.formUnion(Self.lastLabelNames(text)) }
        for name in app.names {
            let words = name.split { !$0.isLetter && !$0.isNumber }.map { NameKey.normalized($0) }
            exactNames.formUnion(words.filter { $0.count >= 4 })
        }

        var own = Set(app.names.flatMap { NameKey.variants(of: $0) })
        if !isApple { productNames.formUnion(own) }
        let label = app.bundleID.split(separator: ".").last ?? ""
        // Words such as `client` and `browser` also start the names of other apps.
        if LeftoverIdentifier.isGeneric(label) {
            exactNames.formUnion(NameKey.variants(of: label))
        } else {
            own.formUnion(NameKey.variants(of: label))
        }
        if isApple {
            // Short words such as Notes or Music start the names of many other apps.
            exactNames.formUnion(own)
        } else {
            if let main { own.formUnion(NameKey.variants(of: main.vendorName)) }
            names.formUnion(own)
        }
    }

    private mutating func add(identifier text: String) {
        identifiers.insert(text.lowercased())
        guard let identifier = LeftoverIdentifier(text) else { return }
        if let team = identifier.team { teams.insert(team) }
        vendors.insert(identifier.vendor)
        for key in [identifier.key, identifier.fullKey] {
            identifiers.insert(key)
            ancestors.formUnion(LeftoverIdentifier.ancestors(of: key))
        }
    }

    private static func lastLabelNames(_ identifier: String) -> [String] {
        identifier.split(separator: ".").last.map { NameKey.variants(of: $0) } ?? []
    }

    // MARK: Identifiers

    func isInUse(_ identifier: LeftoverIdentifier) -> Bool {
        if let team = identifier.team, teams.contains(team) { return true }
        let keys = Set(identifier.ownerKeys + [identifier.fullKey])
        for key in keys {
            if identifiers.contains(key) || ancestors.contains(key) { return true }
            if LeftoverIdentifier.ancestors(of: key).contains(where: identifiers.contains) { return true }
        }
        if vendors.contains(identifier.vendor), isPartOfVendorInstallation(identifier) { return true }
        if isNamedAfterApp(identifier) { return true }

        // Ask about the app that owns the part too: macOS does not know the identifiers of helpers.
        let own = [identifier.text] + LeftoverIdentifier.ancestors(of: identifier.text).reversed()
        return own.contains(where: isKnownToSystem)
    }

    /// Finds a name that is not an identifier by the rules, such as `abnerworks.Typora.ShipIt`, but
    /// that is or continues the identifier of an installed app.
    func isIdentifierOfApp(_ text: String) -> Bool {
        if identifiers.contains(text.lowercased()) { return true }
        guard text.contains(".") else { return false }
        let own = [text] + LeftoverIdentifier.ancestors(of: text).reversed()
        return own.contains { identifiers.contains($0.lowercased()) || isKnownToSystem($0) }
    }

    /// `com.dropbox` belongs to an app with the name Dropbox, whatever identifier the app has.
    private func isNamedAfterApp(_ identifier: LeftoverIdentifier) -> Bool {
        let labels = identifier.labels
        // `zoom.us` is the name of the app `us.zoom.xos`.
        var owners = [identifier.vendorName, "\(labels[1]).\(labels[0])"]
        if let app = KnownApps.name(of: identifier.fullKey) { owners.append(app) }
        if identifier.isUnusual, isNameInUse(String(labels[0])) { return true }
        return owners.flatMap { NameKey.variants(of: $0) }
            .contains { $0.count >= 3 && productNames.contains($0) }
    }

    func hasTeam(_ team: String) -> Bool { teams.contains(team) }

    func relation(to identifier: LeftoverIdentifier) -> Relation {
        let isNameOfApp = { (label: String) in
            NameKey.variants(of: label).contains { $0.count >= 4 && isStartOfName($0) }
        }
        let product = identifier.product.filter { !LeftoverIdentifier.isGeneric($0) }
        if product.contains(where: { isNameOfApp(String($0)) }) { return .sameName }
        if vendors.contains(identifier.vendor) { return .sameVendor }
        // Some developers use two domains, for example `com.dropbox` and `com.getdropbox`.
        return isNameOfApp(identifier.vendorName) ? .sameName : .none
    }

    /// Some developers install parts that all their apps use, for example licences and updaters.
    private func isPartOfVendorInstallation(_ identifier: LeftoverIdentifier) -> Bool {
        if Self.suiteVendors.contains(identifier.vendor) { return true }
        guard var part = identifier.product.first.map(String.init) else { return false }
        // `com.google.GoogleUpdater` is an updater.
        if part.hasPrefix(identifier.vendorName) { part.removeFirst(identifier.vendorName.count) }
        return Self.sharedParts.contains(part)
    }

    private static let suiteVendors: Set<String> = [
        "com.adobe", "com.jetbrains", "com.autodesk", "com.native-instruments",
    ]

    /// Folders whose names do not show their developer.
    private static let vendorsOfFolders = [
        "acrobat": "com.adobe", "cep": "com.adobe", "creativecloud": "com.adobe", "csxs": "com.adobe",
        "lghub": "com.logi", "mau2": "com.microsoft", "vsapps": "com.microsoft",
    ]

    private static let sharedParts: Set<String> = [
        "shared", "common", "core", "office", "sdk", "framework", "update", "updater", "updates",
        "autoupdate", "autoupdate2", "autoupdater", "macupdate", "softwareupdate", "keystone", "agent",
        "helper", "daemon", "service", "services", "installer", "install", "uninstaller", "launcher",
        "license", "licensing", "account", "accounts", "settings", "preferences", "crashreporter",
        "analytics", "telemetry",
    ]

    // MARK: Names and paths

    func isNameInUse(_ name: String) -> Bool {
        for key in Self.nameKeys(ofFolder: name) {
            if exactNames.contains(key) || names.contains(key) { return true }
            if key.count >= 4, isStartOfName(key) { return true }
            if let vendor = Self.vendorsOfFolders[key], vendors.contains(vendor) { return true }
        }
        return false
    }

    /// Returns `true` when an installed name starts with `key`, or when `key` starts with an
    /// installed name of at least four characters.
    private func isStartOfName(_ key: String) -> Bool {
        if key.indices.dropFirst(4).contains(where: { names.contains(String(key[..<$0])) }) { return true }
        // The first name that is not smaller than the key is the first one that can start with it.
        var low = 0
        var high = sortedNames.count
        while low < high {
            let middle = (low + high) / 2
            if sortedNames[middle] < key { low = middle + 1 } else { high = middle }
        }
        return low < sortedNames.count && sortedNames[low].hasPrefix(key)
    }

    /// The names that a folder can stand for. `example-updater` belongs to `example`.
    static func nameKeys(ofFolder name: String) -> [String] {
        var keys = NameKey.variants(of: name)
        for suffix in ["updater", "helper"] {
            for key in keys where key.hasSuffix(suffix) && key.count >= suffix.count + 3 {
                keys.append(String(key.dropLast(suffix.count)))
            }
        }
        return keys
    }

    func containsApp(inFolder path: String) -> Bool { appFolders.contains(PathTools.comparable(path)) }
}
