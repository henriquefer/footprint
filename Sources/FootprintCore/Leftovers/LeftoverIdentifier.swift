import Foundation

/// A reverse-DNS identifier, such as `com.example.app`, read from the name of a file or folder.
struct LeftoverIdentifier: Hashable, Sendable {
    /// The developer team in front of a shared container, for example `UBF8T346G9`.
    let team: String?
    /// The identifier without a team, a `group.` prefix or a helper suffix. Keeps the original case.
    let text: String
    /// `text` in lower case, for comparisons.
    let key: String
    /// The identifier with its helper suffix, in lower case.
    let fullKey: String
    /// The item belongs to several apps of one developer, not to one app.
    let isShared: Bool
    /// The number of labels that name the developer.
    let vendorLabelCount: Int
    /// The first label is not a domain, as in `Viewer.settings.v2`. It can be the name of an app.
    let isUnusual: Bool

    /// Reads an identifier. Returns `nil` when the name is an ordinary name.
    ///
    /// - Parameter isStrict: Use `true` for folders that also hold ordinary names. The first label
    ///   must then be a top-level domain, because `Example.v2.data` is not an identifier.
    init?(_ name: String, isStrict: Bool = false) {
        var (team, labels) = Self.splitPrefix(of: name)
        guard Self.isIdentifier(labels, isStrict: isStrict) else { return nil }
        self.team = team
        isShared = labels.count < name.split(separator: ".").count
        fullKey = labels.joined(separator: ".").lowercased()
        while labels.count > 2, Self.helperLabels.contains(labels[labels.count - 1].lowercased()) {
            labels.removeLast()
        }
        text = labels.joined(separator: ".")
        key = text.lowercased()
        vendorLabelCount = min(labels.count, Self.vendorLabelCount(labels.map { $0.lowercased() }))
        isUnusual = !Self.isDomain(labels[0].lowercased())
    }

    var labels: [Substring] { key.split(separator: ".") }

    /// The part that names the developer: `com.example`, or `com.github.someone` on a shared host.
    var vendor: String { labels.prefix(vendorLabelCount).joined(separator: ".") }

    /// The last label of the vendor, for example `example`.
    var vendorName: String { String(labels[vendorLabelCount - 1]) }

    /// The labels after the vendor. Empty when the identifier names only a developer.
    var product: ArraySlice<Substring> { labels.dropFirst(vendorLabelCount) }

    /// The identifier names one app, and not only its developer. On a shared host, such as
    /// `com.googlecode.iterm2`, the name of the developer is the name of the app.
    var namesApp: Bool { !product.isEmpty || vendorLabelCount > 2 }

    /// The key, and the key without a helper word at its end: `com.example.PhotoToolHelper` is a
    /// part of `com.example.PhotoTool`.
    var ownerKeys: [String] {
        guard let last = product.last else { return [key] }
        let suffix = Self.gluedHelperSuffixes.first { last.hasSuffix($0) && last.count >= $0.count + 3 }
        guard let suffix else { return [key] }
        return [key, String(key.dropLast(suffix.count))]
    }

    /// Returns `true` when `long` is `short`, or continues it after a dot or a dash.
    static func extends(_ long: String, _ short: String) -> Bool {
        guard long.utf8.starts(with: short.utf8) else { return false }
        guard let next = long.utf8.dropFirst(short.utf8.count).first else { return true }
        return next == UInt8(ascii: ".") || next == UInt8(ascii: "-")
    }

    /// Every shorter identifier that the given one continues: `com.a.b-c` gives `com.a.b` and `com.a`.
    static func ancestors(of key: String) -> [String] {
        key.indices.compactMap { index in
            guard key[index] == "." || key[index] == "-" else { return nil }
            let ancestor = key[..<index]
            return ancestor.contains(".") ? String(ancestor) : nil
        }
    }

    // MARK: Names

    /// A name for people. `com.example.PhotoTool` becomes `PhotoTool`.
    var readableName: String {
        if let name = KnownApps.name(of: fullKey) { return name }
        let original = text.split(separator: ".").map(String.init)
        let product = original.dropFirst(vendorLabelCount).filter { !Self.isGeneric($0) }
        let source = product.isEmpty ? [original[vendorLabelCount - 1]] : product
        let name = source.map(Self.readable).joined(separator: " ")
        // A label such as `-` has nothing to show.
        return name.contains { $0.isLetter || $0.isNumber || $0.isSymbol } ? name : text
    }

    private static func readable(_ label: String) -> String {
        let words = label.split { $0 == "-" || $0 == "_" }
        // A label with capital letters already has the spelling that the developer chose.
        guard label == label.lowercased() else { return words.joined(separator: " ") }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Words such as `client` say nothing about the app.
    static func isGeneric(_ label: some StringProtocol) -> Bool {
        let label = label.lowercased()
        return genericLabels.contains(label) || helperLabels.contains(label)
            || !label.contains(where: \.isLetter)
    }

    // MARK: Parsing

    private static func isIdentifier(_ labels: [String], isStrict: Bool) -> Bool {
        guard labels.count >= 2, !labels.contains(where: \.isEmpty) else { return false }
        let isPlain = { (label: String) in
            label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
        guard isPlain(labels[0]), isPlain(labels[1]) else { return false }

        let first = labels[0].lowercased()
        if labels.count == 2 { return topLevelDomains.contains(first) }
        if topLevelDomains.contains(first) || moreTopLevelDomains.contains(first) { return true }
        guard labels[1].contains(where: \.isLetter) else { return false }
        return isDomain(first) || (!isStrict && first.first?.isLetter == true)
    }

    private static func isDomain(_ label: String) -> Bool {
        if topLevelDomains.contains(label) || moreTopLevelDomains.contains(label) { return true }
        // Every two-letter domain is a country.
        return label.count == 2 && label.allSatisfy(\.isLetter)
    }

    /// Separates the team and the `group.` prefix of a shared container from the rest of its name.
    static func splitPrefix(of name: String) -> (team: String?, labels: [String]) {
        var labels = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        var team: String?
        while labels.count > 1 {
            if team == nil, isTeamID(labels[0]) {
                team = labels[0]
            } else if !groupLabels.contains(labels[0].lowercased()) {
                break
            }
            labels.removeFirst()
        }
        return (team, labels)
    }

    private static func isTeamID(_ label: String) -> Bool {
        label.utf8.count == 10
            && label.utf8.allSatisfy {
                (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
                    || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
            }
    }

    private static func vendorLabelCount(_ labels: [String]) -> Int {
        guard labels.count > 2 else { return 2 }
        if hostingPrefixes.contains(labels[0] + "." + labels[1]) { return 3 }
        // Country domains such as `jp.co.example` have the company in the third label.
        let isCountry = labels[0].count == 2
        return isCountry && secondLevelDomains.contains(labels[1]) ? 3 : 2
    }

    /// Prefixes of shared containers, and of iPad apps that were rebuilt for the Mac.
    private static let groupLabels: Set<String> = [
        "group", "groups", "systemgroup", "icloud", "maccatalyst",
    ]

    /// Domains that make an identifier with one dot believable.
    private static let topLevelDomains = words(
        """
        com org net edu gov io app dev me co ai tv us uk pt es fr de it nl be ch at eu se no dk fi pl cz
        ru ua br ca au nz jp cn kr in il im sh gg fm is ly cc ws to so md info biz xyz
        """)

    /// Domains that are also ordinary words, so they need two dots.
    private static let moreTopLevelDomains = words(
        "mil mobi pro cloud tech software studio design agency digital systems solutions land ninja team")

    private static let secondLevelDomains: Set<String> = ["co", "com", "org", "net", "ac", "gov", "or", "ne"]

    /// Many developers share these prefixes, so the developer is the third label.
    private static let hostingPrefixes: Set<String> = [
        "com.github", "io.github", "org.github", "com.gitlab", "io.gitlab", "com.googlecode",
        "com.electron", "com.bitbucket", "org.bitbucket", "net.sourceforge", "com.sourceforge",
        "org.sourceforge", "io.itch", "com.wordpress", "com.blogspot", "com.gmail", "com.mac",
        "com.herokuapp", "com.yourcompany", "com.mycompany", "com.todesktop",
    ]

    /// Labels that name a part of an app.
    private static let helperLabels: Set<String> = [
        "shipit", "helper", "helpertool", "privilegedhelper", "launcher", "launchhelper", "launchatlogin",
        "loginitem", "loginhelper", "agent", "daemon", "updater", "renderer", "gpu", "savedstate",
    ]

    private static let gluedHelperSuffixes = [
        "privilegedhelpertool", "privilegedhelper", "helpertool", "launchatlogin", "launchhelper",
        "loginhelper", "loginitem", "helper", "launcher", "agent", "daemon", "updater", "extension",
        "widget",
    ]

    private static let genericLabels: Set<String> = [
        "app", "application", "client", "desktop", "mac", "macos", "macosx", "osx", "main", "mas",
        "setapp", "shared", "common", "group", "extension", "widget", "release", "prod", "production",
        "electron", "gui", "ui", "macapp", "desktopapp", "native", "suite", "standalone", "browser",
        "config", "settings", "preferences", "private",
    ]

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
    }
}

/// Compares names that people read, such as `Photo Tool` and `phototool`.
enum NameKey {
    /// Lower case, letters and digits only.
    static func normalized(_ name: some StringProtocol) -> String {
        String(name.precomposedStringWithCanonicalMapping.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// The normalized name, and the name without a version number at its end.
    static func variants(of name: some StringProtocol) -> [String] {
        let full = normalized(name)
        guard !full.isEmpty else { return [] }
        let digits = full.reversed().prefix { $0.isNumber }.count
        let short = String(full.dropLast(digits))
        return digits > 0 && short.count >= 3 ? [full, short] : [full]
    }
}
