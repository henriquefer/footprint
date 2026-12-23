import XCTest

@testable import FootprintCore

final class VolumeRulesTests: XCTestCase {
    func testFileSystemNames() {
        let names = ["apfs", "hfs", "exfat", "msdos", "ntfs", "ufsd_NTFS", "smbfs"].map {
            VolumeRules.fileSystemName(type: $0, description: nil)
        }
        XCTAssertEqual(
            names, ["APFS", "Mac OS Extended", "ExFAT", "MS-DOS (FAT)", "NTFS", "NTFS", "SMB"])
        XCTAssertEqual(VolumeRules.fileSystemName(type: "fskit", description: "ext4"), "ext4")
        XCTAssertEqual(VolumeRules.fileSystemName(type: "zfs", description: ""), "ZFS")
    }

    func testDeviceName() {
        XCTAssertEqual(VolumeRules.deviceName(mountedFrom: "/dev/disk2s1s1"), "disk2s1")
        XCTAssertEqual(VolumeRules.deviceName(mountedFrom: "/dev/disk4s2"), "disk4s2")
        XCTAssertEqual(VolumeRules.deviceName(mountedFrom: "//me@server/share"), "")
        XCTAssertEqual(VolumeRules.deviceName(mountedFrom: "map auto_home"), "")
    }

    func testShowsOnlyDisksThatAPersonCanUse() {
        func isVisible(_ path: String, type: String = "apfs", isLocal: Bool = true, isHidden: Bool) -> Bool {
            VolumeRules.isVisible(
                VolumeRules.Mount(path: path, source: "", type: type, isLocal: isLocal, isHidden: isHidden))
        }
        XCTAssertTrue(isVisible("/", isHidden: false))
        XCTAssertTrue(isVisible("/Volumes/Photos", type: "exfat", isHidden: false))
        XCTAssertTrue(isVisible("/Volumes/share", type: "smbfs", isLocal: false, isHidden: false))
        // The files of a bootable copy are on its hidden data volume.
        XCTAssertTrue(isVisible("/Volumes/Clone - Data", isHidden: true))

        XCTAssertFalse(isVisible("/dev", type: "devfs", isHidden: true))
        XCTAssertFalse(isVisible("/System/Volumes/Data", isHidden: true))
        XCTAssertFalse(isVisible("/System/Volumes/Data/home", type: "autofs", isLocal: false, isHidden: true))
        XCTAssertFalse(isVisible("/Volumes/hidden", type: "smbfs", isLocal: false, isHidden: true))
        XCTAssertFalse(isVisible("/Volumes/a/b", isHidden: true))
    }

    func testDiskImage() {
        XCTAssertTrue(VolumeRules.isDiskImage(deviceModel: "Disk Image", deviceProtocol: nil))
        XCTAssertTrue(VolumeRules.isDiskImage(deviceModel: nil, deviceProtocol: "Virtual Interface"))
        XCTAssertFalse(VolumeRules.isDiskImage(deviceModel: "Portable SSD", deviceProtocol: "USB"))
    }

    func testKind() {
        func kind(startup: Bool = false, local: Bool = true, image: Bool = false, inside: Bool = false)
            -> VolumeInfo.Kind
        {
            VolumeRules.kind(isStartup: startup, isLocal: local, isDiskImage: image, isInternal: inside)
        }
        XCTAssertEqual(kind(startup: true, inside: true), .startup)
        XCTAssertEqual(kind(local: false), .network)
        XCTAssertEqual(kind(image: true, inside: true), .diskImage)
        XCTAssertEqual(kind(inside: true), .internalDisk)
        XCTAssertEqual(kind(), .external)
    }

    func testPurgeable() {
        XCTAssertEqual(VolumeRules.purgeable(available: 100, importantUsage: 150), 50)
        XCTAssertEqual(VolumeRules.purgeable(available: 100, importantUsage: 0), 0)
        XCTAssertEqual(VolumeRules.purgeable(available: 100, importantUsage: 80), 0)
    }

    func testOrder() {
        func volume(_ name: String, _ kind: VolumeInfo.Kind) -> VolumeInfo {
            VolumeInfo(
                name: name, mountPath: "/Volumes/\(name)", scanPath: "/Volumes/\(name)", deviceID: "",
                kind: kind, fileSystem: "APFS", capacity: 0, free: 0, purgeable: 0, isReadOnly: false)
        }
        let sorted = VolumeRules.sorted([
            volume("Share", .network), volume("Installer", .diskImage), volume("Disk 10", .external),
            volume("Disk 2", .external), volume("Second", .internalDisk), volume("Macintosh HD", .startup),
        ])
        XCTAssertEqual(
            sorted.map(\.name), ["Macintosh HD", "Second", "Disk 2", "Disk 10", "Installer", "Share"])
    }
}
