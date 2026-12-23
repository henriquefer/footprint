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

    public static func isPackage(name: String) -> Bool {
        var name = name
        return name.withUTF8 { isPackage(nameBytes: UnsafeRawBufferPointer($0)) }
    }

    static func isPackage(nameBytes: UnsafeRawBufferPointer) -> Bool {
        guard let dot = nameBytes.lastIndex(of: 0x2E), dot > 0, nameBytes.count - dot <= 21 else {
            return false
        }
        let suffix = String(decoding: nameBytes[(dot + 1)...], as: UTF8.self)
        return extensions.contains(suffix.lowercased())
    }
}
