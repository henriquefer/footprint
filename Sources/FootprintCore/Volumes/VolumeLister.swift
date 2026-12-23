#if os(macOS)
import Darwin
import DiskArbitration
import Foundation

/// Reads the mounted disks.
///
/// For a network disk it uses only the numbers that the kernel has in memory. Any other request can
/// wait for a server that no longer answers.
public enum VolumeLister {
    private static let keys: Set<URLResourceKey> = [
        .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey, .volumeIsInternalKey, .volumeIsReadOnlyKey,
        .volumeLocalizedFormatDescriptionKey,
    ]

    /// The disks that a person can use, the startup disk first.
    public static func mountedVolumes() -> [VolumeInfo] {
        let mounts = mounts()
        return VolumeRules.sorted(mounts.compactMap { info(for: $0, in: mounts) })
    }

    public static func volume(at mountPath: String) -> VolumeInfo? {
        let mounts = mounts()
        return mounts.first { $0.path == mountPath }.flatMap { info(for: $0, in: mounts) }
    }

    private static func info(for mount: VolumeRules.Mount, in mounts: [VolumeRules.Mount]) -> VolumeInfo? {
        guard VolumeRules.isVisible(mount) else { return nil }
        guard mount.isLocal else { return networkVolume(mount) }

        // `/` is a read-only snapshot. The files of the person are on the data volume.
        let isStartup = mount.path == "/"
        let data = isStartup ? mounts.first { $0.path == PathTools.dataVolume } : nil
        let written = data ?? mount
        guard let values = resourceValues(mount.path),
            let writtenValues = data == nil ? values : resourceValues(written.path)
        else { return nil }

        let device = VolumeRules.deviceName(mountedFrom: written.source)
        let isDiskImage = !isStartup && isDiskImage(device: device)
        // An installer can mount a hidden disk image for its own use.
        if isDiskImage, mount.isHidden { return nil }
        let free = Int64(writtenValues.volumeAvailableCapacity ?? 0)
        let important: Int64 = writtenValues.volumeAvailableCapacityForImportantUsage ?? 0
        return VolumeInfo(
            name: values.volumeName ?? mount.name,
            mountPath: mount.path,
            scanPath: written.path,
            deviceID: device,
            kind: VolumeRules.kind(
                isStartup: isStartup, isLocal: true, isDiskImage: isDiskImage,
                isInternal: values.volumeIsInternal ?? false),
            fileSystem: VolumeRules.fileSystemName(
                type: written.type, description: values.volumeLocalizedFormatDescription),
            capacity: Int64(values.volumeTotalCapacity ?? 0),
            free: free,
            purgeable: VolumeRules.purgeable(available: free, importantUsage: important),
            isReadOnly: writtenValues.volumeIsReadOnly ?? false)
    }

    private static func networkVolume(_ mount: VolumeRules.Mount) -> VolumeInfo {
        VolumeInfo(
            name: mount.name, mountPath: mount.path, scanPath: mount.path, deviceID: "",
            kind: .network, fileSystem: VolumeRules.fileSystemName(type: mount.type, description: nil),
            capacity: mount.capacity, free: mount.free, purgeable: 0, isReadOnly: mount.isReadOnly)
    }

    private static func resourceValues(_ path: String) -> URLResourceValues? {
        try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: keys)
    }

    private static func mounts() -> [VolumeRules.Mount] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        // Leave room for a disk that arrives between the two calls.
        // `statfs` is also the name of a function, so the type needs its module.
        var buffer = Array(repeating: Darwin.statfs(), count: Int(count) + 8)
        let size = Int32(buffer.count * MemoryLayout<Darwin.statfs>.stride)
        let written = getfsstat(&buffer, size, MNT_NOWAIT)
        return buffer.prefix(Int(max(0, written))).map(mount)
    }

    private static func mount(_ info: Darwin.statfs) -> VolumeRules.Mount {
        let flags = info.f_flags
        let blockSize = Int64(info.f_bsize)
        return VolumeRules.Mount(
            path: string(info.f_mntonname), source: string(info.f_mntfromname),
            type: string(info.f_fstypename),
            isLocal: flags & UInt32(MNT_LOCAL) != 0,
            isHidden: flags & UInt32(MNT_DONTBROWSE) != 0,
            isReadOnly: flags & UInt32(MNT_RDONLY) != 0,
            capacity: size(blocks: info.f_blocks, of: blockSize),
            free: size(blocks: info.f_bavail, of: blockSize))
    }

    /// Some servers report a size that is too large for the multiplication.
    private static func size(blocks: UInt64, of blockSize: Int64) -> Int64 {
        let (size, overflow) = Int64(clamping: blocks).multipliedReportingOverflow(by: blockSize)
        return overflow ? .max : size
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
