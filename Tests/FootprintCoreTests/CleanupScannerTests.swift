import Foundation
import XCTest

@testable import FootprintCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

final class CleanupScannerTests: XCTestCase {
    func testEmptyHomeGivesAnEmptyReport() async throws {
        let mac = try CleanupFakeMac()
        let report = try await mac.scanner().scan()
        XCTAssertTrue(report.categories.isEmpty)
        XCTAssertTrue(report.unreadablePaths.isEmpty)
    }

    func testTrashListsTheHomeAndExternalDiskContents() async throws {
        let mac = try CleanupFakeMac()
        try mac.file(".Trash/old.mov")
        try mac.file(".Trash/.secret")
        try mac.file(".Trash/.DS_Store")
        try mac.file(mac.disk + "/.Trashes/501/film/clip.mp4")
        try mac.file(mac.disk + "/.Trashes/502/other-user.mp4")

        let report = try await mac.scanner(external: true).scan()
        let trash = try XCTUnwrap(report.category("trash"))
        XCTAssertTrue(trash.isTrash)
        XCTAssertEqual(trash.risk, .review)
        XCTAssertEqual(Set(trash.items.map(\.name)), ["old.mov", ".secret", "film"])
        XCTAssertEqual(trash.items.first { $0.name == "film" }?.detail, "Backup")
        XCTAssertEqual(trash.items.first { $0.name == "old.mov" }?.detail, "This Mac")
    }

    func testTrashSkipsReadOnlyAndNetworkDisks() async throws {
        let mac = try CleanupFakeMac()
        try mac.file(mac.disk + "/.Trashes/501/file")
        for volume in [
            mac.volume("NAS", mac.disk, .network), mac.volume("CD", mac.disk, .external, readOnly: true),
        ] {
            var scanner = CleanupScanner(home: mac.home, volumes: [volume], userID: 501)
            scanner.applications = mac.applications
            let report = try await scanner.scan()
            XCTAssertNil(report.category("trash"), volume.name)
        }
    }

    func testAppCachesHaveReadableNamesAndSkipProtectedAndSmallOnes() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Caches/com.spotify.client/data")
        try mac.file("Library/Caches/Adobe/data")
        try mac.file("Library/Caches/com.apple.HomeKit/data")
        try mac.file("Library/Caches/com.apple.ap.adprivacyd/data")
        try mac.file("Library/Caches/tiny/data", size: 1)
        try mac.file("Library/Caches/com.tiny.app.data/empty", size: 0)
        try mac.file("Library/Containers/com.acme.Editor/Data/Library/Caches/com.acme.Editor/data")
        try mac.file("Library/Containers/com.apple.CloudDocs.x/Data/Library/Caches/images/data")
        var scanner = mac.scanner()
        scanner.limits.appCache = 5000

        let report = try await scanner.scan()
        XCTAssertEqual(
            report.paths("app-caches", in: mac),
            [
                "Library/Caches/Adobe", "Library/Caches/com.spotify.client",
                "Library/Containers/com.acme.Editor/Data/Library/Caches/com.acme.Editor",
            ])
        let items = try XCTUnwrap(report.category("app-caches")?.items)
        XCTAssertEqual(Set(items.map(\.name)), ["Adobe", "Spotify", "Editor"])
        XCTAssertEqual(items.first { $0.name == "Editor" }?.detail, "com.acme.Editor")
    }

    func testDefaultLimits() {
        let limits = CleanupScanner.Limits()
        XCTAssertEqual(limits.appCache, 1_000_000)
        XCTAssertEqual(limits.projectDependency, 20_000_000)
        XCTAssertEqual(limits.oldDownload, 100_000_000)
        XCTAssertEqual(limits.oldDownloadAge, 90 * 86_400)
        XCTAssertEqual(limits.incompleteDownloadAge, 86_400)
    }

    func testLogsAndMailAndFirmware() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Logs/DiagnosticReports/crash.ips")
        try mac.file("Library/Logs/app.log")
        try mac.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/A1/report.pdf")
        try mac.file("Library/iTunes/iPhone Software Updates/a.ipsw")
        try mac.file("Library/iTunes/iPad Software Updates/b.ipsw")
        let configurator = "Library/Group Containers/K36BKF7T3D.group.com.apple.configurator"
        try mac.file(configurator + "/Library/Caches/Firmware/c.ipsw")
        try mac.file(configurator + "/Library/Caches/Firmware/index.db")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("logs", in: mac), ["Library/Logs/DiagnosticReports", "Library/Logs/app.log"])
        XCTAssertEqual(
            report.paths("mail-downloads", in: mac),
            ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads/A1"])
        XCTAssertEqual(
            report.paths("device-firmware", in: mac),
            [
                configurator + "/Library/Caches/Firmware/c.ipsw",
                "Library/iTunes/iPad Software Updates/b.ipsw",
                "Library/iTunes/iPhone Software Updates/a.ipsw",
            ])
    }

    func testInstallers() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/a.DMG")
        try mac.file("Downloads/sub/b.pkg")
        try mac.file("Desktop/c.iso")
        try mac.file("Downloads/sub/deeper/d.dmg")
        try mac.file("Downloads/notes.txt")
        try mac.file("Documents/e.dmg")
        try mac.file(mac.applications + "/Install macOS Sonoma.app/Contents/data")
        try mac.file(mac.applications + "/Editor.app/Contents/data")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("installers", in: mac),
            [
                mac.applications + "/Install macOS Sonoma.app", "Desktop/c.iso", "Downloads/a.DMG",
                "Downloads/sub/b.pkg",
            ].sorted())
    }

    func testIncompleteDownloadsMustBeOlderThanADay() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/old.crdownload")
        try mac.file("Downloads/old.download/data")
        try mac.file("Downloads/new.part")
        try mac.age("Downloads/old.crdownload", days: 2)
        try mac.age("Downloads/old.download", days: 2)

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("incomplete-downloads", in: mac),
            ["Downloads/old.crdownload", "Downloads/old.download"])
        XCTAssertFalse(report.allPaths.contains(mac.home + "/Downloads/new.part"))
    }

    func testOldDownloadsMustBeLargeAndUnused() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/film.mov", size: 100_000)
        try mac.file("Downloads/project/asset", size: 100_000)
        try mac.file("Downloads/small.mov", size: 100)
        try mac.file("Downloads/recent.mov", size: 100_000)
        try mac.file("Downloads/opened.mov", size: 100_000)
        try mac.file("Downloads/arrived.mov", size: 100_000)
        for name in ["film.mov", "project", "small.mov", "opened.mov", "arrived.mov"] {
            try mac.age("Downloads/" + name, days: 120)
        }
        // Read yesterday, but not changed.
        var times = [timeval(), timeval()]
        times[0].tv_sec = .init(Date().timeIntervalSince1970 - 86_400)
        times[1].tv_sec = .init(Date().timeIntervalSince1970 - 120 * 86_400)
        XCTAssertEqual(utimes(mac.home + "/Downloads/opened.mov", &times), 0)
        var scanner = mac.scanner()
        scanner.usageDates = { $0.hasSuffix("arrived.mov") ? [Date()] : [] }

        let report = try await scanner.scan()
        XCTAssertEqual(
            report.paths("old-downloads", in: mac), ["Downloads/film.mov", "Downloads/project"])
    }

    func testAnItemIsNeverCountedTwiceInDownloads() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/big.dmg", size: 100_000)
        try mac.file("Downloads/bundle/setup.dmg", size: 100_000)
        try mac.file("Downloads/bundle/other", size: 100_000)
        try mac.age("Downloads", days: 120)

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("installers", in: mac), ["Downloads/big.dmg", "Downloads/bundle/setup.dmg"])
        XCTAssertNil(report.category("old-downloads"))
    }

    func testDeviceBackupsUseTheNameAndDateOfTheDevice() async throws {
        let mac = try CleanupFakeMac()
        let backups = "Library/Application Support/MobileSync/Backup/"
        try mac.file(backups + "abc/Manifest.db")
        try mac.propertyList(
            backups + "abc/Info.plist",
            ["Device Name": "Ana's iPhone", "Last Backup Date": Date(timeIntervalSince1970: 86_400 * 40)])
        try mac.file(backups + "def/Manifest.db")

        let report = try await mac.scanner().scan()
        let items = try XCTUnwrap(report.category("device-backups")?.items)
        XCTAssertEqual(Set(items.map(\.name)), ["Ana's iPhone", "def"])
        XCTAssertEqual(items.first { $0.name == "Ana's iPhone" }?.detail, "Last backup: Feb 10, 1970")
    }

    func testXcodeCategories() async throws {
        let mac = try CleanupFakeMac()
        let developer = "Library/Developer/"
        let expected = [
            "xcode-derived-data": [developer + "Xcode/DerivedData/App-abc"],
            "xcode-device-support": [
                developer + "Xcode/iOS DeviceSupport/17.0",
                developer + "Xcode/watchOS DeviceSupport/10.0",
            ],
            "xcode-archives": [developer + "Xcode/Archives/2026-01-01/App.xcarchive"],
            "xcode-previews": [
                developer + "XCPGDevices/1234", developer + "Xcode/UserData/Previews/Simulator Devices",
            ],
            "simulator-caches": [developer + "CoreSimulator/Caches/dyld"],
        ]
        for path in expected.values.flatMap({ $0 }) { try mac.file(path + "/data") }

        let report = try await mac.scanner().scan()
        for (id, paths) in expected {
            XCTAssertEqual(report.paths(id, in: mac), paths.sorted(), id)
        }
        XCTAssertEqual(report.category("xcode-archives")?.items.first?.detail, "2026-01-01")
    }

    func testSimulatorsNeedADevicePropertyList() async throws {
        let mac = try CleanupFakeMac()
        let devices = "Library/Developer/CoreSimulator/Devices/"
        let device = devices + "0A1B2C3D-0000-1111-2222-333344445555"
        try mac.file(device + "/data/file")
        try mac.propertyList(
            device + "/device.plist",
            ["name": "iPhone 15", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-17-5"])
        try mac.file(devices + "11111111-0000-1111-2222-333344445555/data/file")
        try mac.file(devices + "device_set.plist")

        let report = try await mac.scanner().scan()
        let items = try XCTUnwrap(report.category("simulators")?.items)
        XCTAssertEqual(items.map(\.name), ["iPhone 15"])
        XCTAssertEqual(items.first?.detail, "iOS 17.5")
    }

    func testPackageCachesWinOverTheGeneralCaches() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Caches/Homebrew/a.tar.gz")
        try mac.file("Library/Caches/pip/x")
        try mac.file(".npm/_cacache/x")
        try mac.file(".cache/uv/x")
        try mac.file(".cache/torch/x")
        try mac.file(".cache/huggingface/hub/model")
        try mac.file(".cache/huggingface/token")
        try mac.file(".ollama/models/blob")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("package-caches", in: mac),
            [
                ".cache/huggingface/hub", ".cache/torch", ".cache/uv", ".npm/_cacache",
                "Library/Caches/Homebrew", "Library/Caches/pip",
            ])
        XCTAssertNil(report.category("app-caches"))
        XCTAssertEqual(report.category("local-models")?.risk, .review)
        XCTAssertEqual(report.category("package-caches")?.risk, .slowToRestore)
    }

    func testAToolFolderThatIsALinkStillCounts() async throws {
        let mac = try CleanupFakeMac()
        try mac.file(mac.disk + "/cargo/registry/crate")
        try FileManager.default.createSymbolicLink(
            atPath: mac.home + "/.cargo", withDestinationPath: mac.disk + "/cargo")
        // A link as the last component is not an item.
        try FileManager.default.createDirectory(
            atPath: mac.home + "/.npm", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: mac.home + "/.npm/_cacache", withDestinationPath: mac.disk + "/cargo")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.paths("package-caches", in: mac), [".cargo/registry"])
    }

    func testContainerDisks() async throws {
        let mac = try CleanupFakeMac()
        let expected = [
            "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
            "Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img.raw",
            ".colima/_lima/colima/diffdisk",
            ".colima/_lima/_disks/colima/datadisk",
            ".local/share/containers/podman/machine/applehv/machine.raw",
        ]
        for path in expected { try mac.file(path) }
        try mac.file(".colima/_lima/colima/basedisk")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.paths("containers", in: mac), expected.sorted())
    }

    func testProjectDependenciesNeedAProjectFileNextToThem() async throws {
        let mac = try CleanupFakeMac()
        let expected = [
            "code/web/node_modules", "code/web/.next", "code/rust/target", "code/swift/.build",
            "code/android/build", "code/android/.gradle", "code/php/vendor", "code/ios/Pods",
            "code/py/.venv",
        ]
        for path in expected { try mac.file(path + "/data") }
        for marker in [
            "web/package.json", "rust/Cargo.toml", "swift/Package.swift", "android/build.gradle.kts",
            "php/composer.json", "ios/Podfile", "py/pyproject.toml",
            // Signs that a tool made the folder.
            "rust/target/.rustc_info.json", "android/build/tmp/a", "php/vendor/autoload.php",
            "ios/Pods/Manifest.lock", "py/.venv/pyvenv.cfg",
        ] {
            try mac.file("code/" + marker)
        }
        // No marker file, or a place that the search must not enter.
        for path in [
            "code/other/node_modules", "code/other/target", "code/other/build", "code/other/vendor",
            "code/other/venv", "code/web/node_modules/dep/node_modules",
        ] {
            try mac.file(path + "/data")
        }
        try mac.file("code/web/node_modules/dep/package.json")
        for project in [
            "Library/x", "Dropbox (Work)/x", "OneDrive - Acme/x", ".tool/x", "Some.app/x",
            "a/b/c/d/e/f/g",
        ] {
            try mac.file(project + "/package.json")
            try mac.file(project + "/node_modules/data")
        }
        try mac.file("build.gradle")
        try mac.file(".gradle/wrapper/data")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.paths("project-dependencies", in: mac), expected.sorted())
        let item = report.category("project-dependencies")?.items.first { $0.path.hasSuffix(".next") }
        XCTAssertEqual(item?.name, "web (.next)")
        XCTAssertEqual(item?.detail, "~/code/web")
    }

    func testProjectSearchReachesDepthSevenAndSkipsSmallFolders() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("a/b/c/d/e/f/package.json")
        try mac.file("a/b/c/d/e/f/node_modules/data")
        try mac.file("small/package.json")
        try mac.file("small/node_modules/data", size: 10)
        var scanner = mac.scanner()
        scanner.limits.projectDependency = 5000

        let report = try await scanner.scan()
        XCTAssertEqual(report.paths("project-dependencies", in: mac), ["a/b/c/d/e/f/node_modules"])
    }

    func testItemsThatThePolicyRejectsAreDropped() async throws {
        let mac = try CleanupFakeMac()
        // Both paths are inside a folder that looks like a package.
        try mac.file("Library/Containers/com.example.framework/Data/Library/Caches/a/data")
        try mac.file("Downloads/Tool.app/setup.dmg")
        try mac.file("Downloads/ok.dmg")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [mac.home + "/Downloads/ok.dmg"])
    }

    func testNoPathAppearsTwiceAndTheLargestComesFirst() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Caches/Homebrew/a", size: 200_000)
        try mac.file("Library/Caches/org.swift.swiftpm/a")
        try mac.file("Library/Caches/com.acme.big/a", size: 100_000)
        try mac.file("Library/Caches/com.acme.small/a")
        try mac.file("Downloads/a.dmg", size: 20_000)
        try mac.age("Downloads/a.dmg", days: 200)

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths.count, Set(report.allPaths).count)
        XCTAssertEqual(report.allPaths.count, 5)
        XCTAssertEqual(report.categories.map(\.id), ["package-caches", "app-caches", "installers"])
        XCTAssertEqual(report.category("app-caches")?.items.map(\.name), ["Big", "Small"])
    }

    func testUnreadableFoldersAreReported() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        let mac = try CleanupFakeMac()
        try mac.file(".Trash/file")
        try mac.file("Library/Caches/com.acme.big/locked/a")
        try mac.file("Library/Caches/com.acme.big/a")
        let locked = [mac.home + "/.Trash", mac.home + "/Library/Caches/com.acme.big/locked"]
        for path in locked { XCTAssertEqual(chmod(path, 0), 0) }
        defer { for path in locked { _ = chmod(path, 0o755) } }

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.unreadablePaths, locked.sorted())
        XCTAssertEqual(report.paths("app-caches", in: mac), ["Library/Caches/com.acme.big"])
    }

    func testProgressCountsEveryMeasurement() async throws {
        let mac = try CleanupFakeMac()
        for index in 0..<9 { try mac.file("Library/Logs/\(index).log") }
        let steps = Recorder()
        _ = try await mac.scanner().scan { steps.add($0, $1) }
        XCTAssertEqual(steps.values.map(\.0), Array(1...9))
        XCTAssertEqual(Set(steps.values.map(\.1)), [9])
    }

    func testCancellationStopsTheScan() async throws {
        let mac = try CleanupFakeMac()
        for index in 0..<20 { try mac.file("Library/Logs/\(index).log") }
        let scanner = mac.scanner()
        let steps = Recorder()
        let task = Task {
            try await scanner.scan { completed, total in
                steps.add(completed, total)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("The scan did not stop.")
        } catch is CancellationError {}
        XCTAssertEqual(steps.values.count, 1)
    }

    func testCancelledTaskDoesNotStartTheScan() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Logs/a.log")
        let scanner = mac.scanner()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await scanner.scan()
        }
        do {
            _ = try await task.value
            XCTFail("The scan did not stop.")
        } catch is CancellationError {}
    }

    func testRuntimeNames() {
        let watch = "com.apple.CoreSimulator.SimRuntime.watchOS-10-0"
        XCTAssertEqual(CleanupNaming.runtime(watch), "watchOS 10.0")
        XCTAssertEqual(CleanupNaming.runtime(""), "")
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(Int, Int)] = []

    var values: [(Int, Int)] { lock.withLock { stored } }
    func add(_ completed: Int, _ total: Int) { lock.withLock { stored.append((completed, total)) } }
}
