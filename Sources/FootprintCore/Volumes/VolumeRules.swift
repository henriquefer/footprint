import Foundation

/// The decisions of `VolumeLister` that do not need macOS.
enum VolumeRules {
    /// A short name for a `statfs` type such as `msdos`.
    static func fileSystemName(type: String, description: String?) -> String {
        let type = type.lowercased()
        switch type {
        case "apfs": return "APFS"
        case "hfs": return "Mac OS Extended"
        case "exfat": return "ExFAT"
        case "msdos": return "MS-DOS (FAT)"
        case "smbfs": return "SMB"
        case "nfs": return "NFS"
        case "afpfs": return "AFP"
        case "webdav": return "WebDAV"
        case "cd9660": return "ISO 9660"
        case "udf": return "UDF"
        default:
            // Other companies ship NTFS drivers under their own type names.
            if type.contains("ntfs") { return "NTFS" }
            if let description, !description.isEmpty { return description }
            return type.uppercased()
        }
    }

    /// `/dev/disk3s5` gives `disk3s5`. A network source such as `//me@server/share` gives nothing.
    static func deviceName(mountedFrom source: String) -> String {
        if source.hasPrefix("/dev/") { return String(source.dropFirst(5)) }
        return source.hasPrefix("disk") ? source : ""
    }

    static func isDiskImage(deviceModel: String?, deviceProtocol: String?) -> Bool {
        deviceModel?.trimmingCharacters(in: .whitespaces) == "Disk Image"
            || deviceProtocol == "Virtual Interface"
    }

    static func kind(isStartup: Bool, isLocal: Bool, isDiskImage: Bool, isInternal: Bool) -> VolumeInfo.Kind {
        if isStartup { return .startup }
        if !isLocal { return .network }
        if isDiskImage { return .diskImage }
        return isInternal ? .internalDisk : .external
    }

    /// Many external disks report no space for important use. That does not mean a negative amount.
    static func purgeable(available: Int64, importantUsage: Int64) -> Int64 {
        importantUsage > 0 ? max(0, importantUsage - available) : 0
    }

    static func sorted(_ volumes: [VolumeInfo]) -> [VolumeInfo] {
        volumes.sorted { first, second in
            let ranks = (rank(first.kind), rank(second.kind))
            if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
            let order = first.name.localizedStandardCompare(second.name)
            if order != .orderedSame { return order == .orderedAscending }
            return first.mountPath < second.mountPath
        }
    }

    private static func rank(_ kind: VolumeInfo.Kind) -> Int {
        switch kind {
        case .startup: 0
        case .internalDisk: 1
        case .external: 2
        case .diskImage: 3
        case .network: 4
        }
    }
}
