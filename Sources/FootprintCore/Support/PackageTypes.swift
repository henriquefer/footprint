import Foundation

/// Folders that Finder shows as one item. Their content must not be deleted piece by piece.
public enum PackageTypes {
    static let extensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "prefpane", "qlgenerator",
        "component", "vst", "vst3", "clap", "saver", "wdgt", "docset", "playground", "xcodeproj",
        "xcworkspace", "xcarchive", "xcresult", "dsym", "photoslibrary", "photolibrary", "aplibrary",
        "migratedphotolibrary", "musiclibrary", "tvlibrary", "theater", "imovielibrary",
        "fcpbundle", "fcpproject", "logicx", "band", "garageband", "lrdata", "lrlibrary",
        "cocatalog", "sparsebundle", "backupbundle", "pvm", "vmwarevm", "utm", "vbox", "rtfd",
        "pages", "numbers", "key", "scriv", "dtbase2", "dtsparse", "bear", "fcpcache", "mpkg", "pkg",
    ]

    /// These endings are also common last labels of an identifier, for example `com.example.app`.
    /// A sandbox container has such a name, and it is not a package.
    private static let ambiguousExtensions: Set<String> = [
        "app", "utm", "key", "pages", "numbers", "band", "theater", "bear", "component", "docset",
    ]
    private static let identifierPrefixes: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "me", "co", "de", "ai", "tv", "us", "uk", "eu", "fr",
        "nl", "it", "es", "pt", "br", "ch", "at", "se", "no", "dk", "fi", "pl", "cz", "ru", "jp", "cn",
        "kr", "in", "au", "ca", "info", "edu", "xyz", "group",
    ]

    public static func isPackage(name: String) -> Bool {
        var name = name
        return name.withUTF8 { isPackage(nameBytes: UnsafeRawBufferPointer($0)) }
    }

    static func isPackage(nameBytes: UnsafeRawBufferPointer) -> Bool {
        guard let dot = nameBytes.lastIndex(of: 0x2E), dot > 0, nameBytes.count - dot <= 21 else {
            return false
        }
        let suffix = String(decoding: nameBytes[(dot + 1)...], as: UTF8.self).lowercased()
        guard extensions.contains(suffix) else { return false }
        return !(ambiguousExtensions.contains(suffix) && isIdentifier(nameBytes))
    }

    /// Returns `true` for names such as `com.example.app`: two dots or more, and no space.
    private static func isIdentifier(_ nameBytes: UnsafeRawBufferPointer) -> Bool {
        guard let firstDot = nameBytes.firstIndex(of: 0x2E), !nameBytes.contains(0x20) else { return false }
        guard nameBytes.lastIndex(of: 0x2E) != firstDot else { return false }
        let first = String(decoding: nameBytes[..<firstDot], as: UTF8.self)
        return identifierPrefixes.contains(first.lowercased())
    }
}
