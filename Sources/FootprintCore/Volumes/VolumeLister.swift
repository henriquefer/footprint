#if os(macOS)
import Darwin
import DiskArbitration
import Foundation

public enum VolumeLister {
    private static let keys: [URLResourceKey] = [
        .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey, .volumeIsInternalKey,
        .volumeIsReadOnlyKey, .volumeIsBrowsableKey, .volumeLocalizedFormatDescriptionKey,
    ]

    /// The disks that Finder shows, the startup disk first.
    public static func mountedVolumes() -> [VolumeInfo] {
        let urls =
            FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return VolumeRules.sorted(urls.compactMap { info(for: $0) })
    }

    private static func info(for url: URL) -> VolumeInfo? {
        let mountPath: String = url.path
        let isStartup = mountPath == "/"
        guard let values = resourceValues(url), isStartup || values.volumeIsBrowsable != false else {
            return nil
        }

        // `/` is a read-only snapshot. The files of the person are on the data volume.
        var scanPath = mountPath
        var written = values
        if isStartup, PathTools.exists(PathTools.dataVolume),
            let data = resourceValues(URL(fileURLWithPath: PathTools.dataVolume, isDirectory: true))
        {
            scanPath = PathTools.dataVolume
            written = data
        }
        guard let mounted = mountSource(scanPath) else { return nil }

        let device = VolumeRules.deviceName(mountedFrom: mounted.source)
        let isLocal: Bool = values.volumeIsLocal ?? true
        let free = Int64(written.volumeAvailableCapacity ?? 0)
        let important: Int64 = written.volumeAvailableCapacityForImportantUsage ?? 0
        return VolumeInfo(
            name: values.volumeName ?? url.lastPathComponent,
            mountPath: mountPath,
            scanPath: scanPath,
            deviceID: isLocal ? device : "",
            kind: VolumeRules.kind(
                isStartup: isStartup, isLocal: isLocal,
                isDiskImage: !isStartup && isLocal && isDiskImage(device: device),
                isInternal: values.volumeIsInternal ?? false),
            fileSystem: VolumeRules.fileSystemName(
                type: mounted.type, description: values.volumeLocalizedFormatDescription),
            capacity: Int64(values.volumeTotalCapacity ?? 0),
            free: free,
            purgeable: VolumeRules.purgeable(available: free, importantUsage: important),
            isReadOnly: written.volumeIsReadOnly ?? false)
    }

    private static func resourceValues(_ url: URL) -> URLResourceValues? {
        try? url.resourceValues(forKeys: Set(keys))
    }

    private static func mountSource(_ path: String) -> (source: String, type: String)? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return (string(info.f_mntfromname), string(info.f_fstypename))
    }

    /// Reads a fixed-size C string field, which Swift imports as a tuple.
    private static func string<Field>(_ field: Field) -> String {
        withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func isDiskImage(device: String) -> Bool {
        guard !device.isEmpty,
            let session = DASessionCreate(kCFAllocatorDefault),
            let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, device),
            let description = DADiskCopyDescription(disk) as? [String: Any]
        else { return false }
        return VolumeRules.isDiskImage(
            deviceModel: description[kDADiskDescriptionDeviceModelKey as String] as? String,
            deviceProtocol: description[kDADiskDescriptionDeviceProtocolKey as String] as? String)
    }
}
#endif
