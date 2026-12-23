import Foundation
import XCTest

@testable import FootprintCore

final class DeletionPolicyTests: XCTestCase {
    private let policy = DeletionPolicy(home: "/Users/me", mountPoints: ["/", "/Volumes/Backup", "/mnt/disk"])

    private func assertBlocked(_ path: String, line: UInt = #line) {
        guard case .blocked = policy.verdict(for: path) else {
            return XCTFail("\(path) must be blocked, got \(policy.verdict(for: path))", line: line)
        }
    }

    func testBlocksSystemLocations() {
        for path in [
            "/", "/System", "/System/Library/Fonts", "/bin/ls", "/usr/bin/ssh", "/private/etc/hosts",
            "/private/var/db/dslocal", "/Library/Apple/System", "/Library/Keychains/System.keychain",
            "/System/Volumes/Data", "/System/Volumes/Data/", "/System/Volumes/Preboot",
            "/Volumes/Backup/.Spotlight-V100", "/.fseventsd", "/dev/disk0",
        ] { assertBlocked(path) }
    }

    func testBlocksRequiredFolders() {
        for path in [
            "/Users", "/Users/me", "/Users/me/", "/Users/other", "/Users/me/Library",
            "/Users/me/Documents", "/Users/me/Library/Caches", "/Users/me/Library/Application Support",
            "/Users/me/Library/Mobile Documents", "/Applications", "/Applications/Utilities",
            "/Users/me/Library/Mobile Documents/com~apple~CloudDocs", "/Library/LaunchDaemons",
            "/Users/me/.Trash", "/Volumes/Backup/.Trashes/501", "/opt/homebrew", "/usr/local",
        ] { assertBlocked(path) }
    }

    func testIgnoresCaseLikeTheFileSystem() {
        for path in ["/users/ME/library", "/SYSTEM/Library", "/users/me/LIBRARY/caches", "/volumes/backup"] {
            assertBlocked(path)
        }
    }

    func testDataVolumePathsFollowTheSameRules() {
        for path in [
            "/System/Volumes/Data/Users/me", "/System/Volumes/Data/Users/me/Library",
            "/System/Volumes/Data/private/etc/hosts", "/system/volumes/data/Applications",
        ] { assertBlocked(path) }
        XCTAssertEqual(policy.verdict(for: "/System/Volumes/Data/Users/me/Movies/a.mov"), .allowed)
    }

    func testBlocksVolumeRoots() {
        for path in ["/Volumes", "/Volumes/Backup", "/Volumes/Unknown", "/mnt/disk"] {
            XCTAssertEqual(policy.verdict(for: path), .blocked(.volumeRoot), path)
        }
    }

    func testBlocksRelativeAndEscapingPaths() {
        for path in ["", "Users/me/file", "/Users/me/x/..", "/nonexistent/../System/x", "/a\0b"] {
            assertBlocked(path)
        }
    }

    func testBlocksPartsOfPackages() {
        XCTAssertEqual(
            policy.verdict(for: "/Applications/Foo.app/Contents/MacOS/Foo"),
            .blocked(.insidePackage(name: "Foo.app")))
        XCTAssertEqual(
            policy.verdict(for: "/Users/me/Pictures/Photos Library.photoslibrary/originals/1.heic"),
            .blocked(.insidePackage(name: "Photos Library.photoslibrary")))
        XCTAssertEqual(policy.verdict(for: "/Users/me/.Trash/Foo.app/Contents"), .allowed)
    }

    func testAllowsOrdinaryItems() {
        for path in [
            "/Users/me/Downloads/movie.mov", "/Users/me/Library/Caches/com.example.app",
            "/Users/me/Library/Caches/com.apple.Safari", "/Applications/Foo.app",
            "/Volumes/Backup/old.zip", "/Users/me/Library/Developer/Xcode/DerivedData",
            "/Users/me/Library/Application Support/Example", "/Users/me/project/node_modules",
        ] { XCTAssertEqual(policy.verdict(for: path), .allowed, path) }
    }

    func testWarnsAboutHiddenEffects() {
        let expected: [(String, DeletionPolicy.Caution)] = [
            ("/Users/me/Library/Mobile Documents/com~apple~CloudDocs/a.pdf", .syncedWithCloud),
            ("/Users/me/Library/CloudStorage/Dropbox/a.pdf", .syncedWithCloud),
            ("/Users/me/Pictures/Photos Library.photoslibrary", .personalLibrary),
            ("/Users/me/Library/Application Support/MobileSync/Backup/abc", .deviceBackup),
            ("/Users/me/Library/Containers/com.apple.Notes", .personalLibrary),
            ("/Users/me/Library/Group Containers/group.com.apple.shortcuts", .ownedByApple),
            ("/Library/Application Support/Example", .sharedByAllUsers),
        ]
        for (path, caution) in expected {
            XCTAssertEqual(policy.verdict(for: path), .caution(caution), path)
        }
    }

    func testBlocksFoldersThatHoldTheHomeFolderOrADisk() {
        let policy = DeletionPolicy(home: "/Volumes/Data/Users/me", mountPoints: ["/Volumes/Data", "/data/mnt/disk"])
        for path in [
            "/Volumes/Data/Users", "/Volumes/Data/Users/me", "/Volumes/Data/Users/other", "/data", "/data/mnt",
        ] {
            XCTAssertFalse(policy.allowsDeletion(of: path), path)
        }
        XCTAssertEqual(policy.verdict(for: "/Volumes/Data/Movies"), .allowed)
        XCTAssertEqual(policy.verdict(for: "/Volumes/Data/Users/me/Movies/a.mov"), .allowed)
    }

    func testKeepsTheTemporaryFoldersOfAppsThatAreOpen() {
        for path in [
            "/private/var/folders", "/private/var/folders/ab", "/private/var/folders/ab/c1",
            "/private/var/folders/ab/c1/T", "/private/var/folders/ab/c1/0/com.apple.x",
        ] { assertBlocked(path) }
        XCTAssertEqual(
            policy.verdict(for: "/private/var/folders/ab/c1/T/big.tmp"), .caution(.temporaryData))
    }

    func testWarnsAboutDataInsideContainersOfAppleApps() {
        let library = "/Users/me/Library"
        for path in [
            "Group Containers/group.com.apple.VoiceMemos.shared/Recordings/a.m4a",
            "Group Containers/group.com.apple.notes/NoteStore.sqlite",
            "Containers/com.apple.freeform/Data", "Reminders/x", "Messages/Attachments/a.mov",
        ] { XCTAssertEqual(policy.verdict(for: "\(library)/\(path)"), .caution(.personalLibrary), path) }
        for path in ["HomeKit", "Application Support/CloudDocs", "Containers/com.apple.mail/Data/x"] {
            XCTAssertEqual(policy.verdict(for: "\(library)/\(path)"), .caution(.ownedByApple), path)
        }
        for path in ["Caches/com.apple.Safari", "Containers/com.apple.mail/Data/Library/Caches/x"] {
            XCTAssertEqual(policy.verdict(for: "\(library)/\(path)"), .allowed, path)
        }
    }

    func testWarnsAboutCloudFoldersInTheHomeFolder() {
        for name in ["Dropbox", "Dropbox (Work)", "My Drive", "OneDrive - Acme", "Nextcloud"] {
            XCTAssertEqual(
                policy.verdict(for: "/Users/me/\(name)/a.mov"), .caution(.syncedWithCloud), name)
        }
        XCTAssertEqual(policy.verdict(for: "/Users/me/Movies/Dropbox/a.mov"), .allowed)
    }

    func testFindsItemsInTheTrash() {
        for path in ["/Users/me/.Trash/a", "/Volumes/Backup/.Trashes/501/a", "/System/Volumes/Data/Users/me/.Trash/a"] {
            XCTAssertTrue(policy.isInTrash(path), path)
        }
        XCTAssertFalse(policy.isInTrash("/Users/me/Trash/a"))
    }

    func testIsFastEnoughForThousandsOfItems() {
        let start = Date()
        for index in 0..<10_000 { _ = policy.verdict(for: "/Users/me/.Trash/IMG_\(index).jpg") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testTellsICloudFromOtherServices() {
        let policy = DeletionPolicy(
            home: "/Users/me", iCloudFolders: ["/Users/me/Desktop"], syncedFolders: ["/Volumes/X/Dropbox"])
        for path in ["/Users/me/Desktop/a.pdf", "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/a"] {
            XCTAssertTrue(policy.isInICloud(path), path)
            XCTAssertEqual(policy.verdict(for: path), .caution(.syncedWithCloud))
        }
        for path in ["/Users/me/Library/CloudStorage/Dropbox/a", "/Users/me/OneDrive/a", "/Volumes/X/Dropbox/a"] {
            XCTAssertFalse(policy.isInICloud(path), path)
            XCTAssertEqual(policy.verdict(for: path), .caution(.syncedWithCloud))
        }
    }

    func testWarnsAboutSyncedDesktop() {
        let policy = DeletionPolicy(home: "/Users/me", syncedFolders: ["/Users/me/Desktop"])
        XCTAssertEqual(policy.verdict(for: "/Users/me/Desktop/a.pdf"), .caution(.syncedWithCloud))
        XCTAssertEqual(policy.verdict(for: "/Users/me/Downloads/a.pdf"), .allowed)
    }

    func testContainerWithAnAppLikeIdentifierIsNotAPackage() {
        let path = "/Users/me/Library/Containers/com.example.app/Data/Library/Caches"
        XCTAssertEqual(policy.verdict(for: path), .allowed)
    }

    func testLinkInThePathDoesNotHideAProtectedFolder() throws {
        let folder = try TemporaryFolder()
        try folder.folder("home/Library/Caches")
        try FileManager.default.createSymbolicLink(
            atPath: folder.path + "/shortcut", withDestinationPath: folder.path + "/home/Library")
        let policy = DeletionPolicy(home: folder.path + "/home")

        guard case .blocked(.requiredFolder) = policy.verdict(for: folder.path + "/shortcut/Caches") else {
            return XCTFail("The link must be resolved.")
        }
    }
}
