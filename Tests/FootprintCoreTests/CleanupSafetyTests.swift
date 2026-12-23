import Foundation
import XCTest

@testable import FootprintCore

/// Homes that look like real Macs. Each test covers a way to lose data or to mislead a person.
final class CleanupSafetyTests: XCTestCase {
    /// Paths that "Select Safe Items" selects.
    private func safePaths(_ report: CleanupReport) -> [String] {
        report.categories.filter { $0.risk == .safe }.flatMap(\.items).map(\.path)
    }

    private func holds(_ path: String, _ items: [String]) -> Bool {
        items.contains { PathTools.contains(folder: $0, path: path) }
    }

    // MARK: A whole Mac

    func testAMacWithManyAppsListsOnlyWhatItMust() async throws {
        let mac = try CleanupFakeMac()
        let support = "Library/Application Support/"
        let groups = "Library/Group Containers/"
        let containers = "Library/Containers/"
        // Settings, documents and logins of installed apps.
        for path in [
            support + "Google/Chrome/Default/History", support + "Google/DriveFS/123/content_cache/unsynced",
            support + "Slack/storage/a", support + "zoom.us/data/zoomus.db", support + "Code/User/history/a",
            support + "Code/Backups/unsaved", support + "obsidian/obsidian.json",
            support + "Notion/notion.db",
            support + "Arc/User Data/Default/History", support + "Steam/steamapps/common/Game/save",
            support + "Adobe/Common/Media Cache Files/a",
            support + "JetBrains/IntelliJIdea2026.2/scratches/a",
            support + "Spotify/PersistentCache/Storage/a", support + "com.raycast.macos/raycast.sqlite",
            support + "Setapp/a", support + "Logitech/config", support + "Telegram Desktop/tdata/key",
            groups + "UBF8T346G9.Office/Outlook/Outlook 15 Profiles/Main/a",
            groups + "UBF8T346G9.OneDriveStandaloneSuite/a", groups + "2BUA8C4S2C.com.1password/db",
            groups + "6N38VWS5BX.ru.keepcoder.Telegram/account/a",
            groups + "group.net.whatsapp.WhatsApp.shared/a",
            groups + "group.com.apple.notes/NoteStore.sqlite",
            containers + "com.microsoft.Word/Data/Library/Preferences/AutoRecovery/a.asd",
            containers + "com.microsoft.Excel/Data/Documents/a.xlsx",
            containers + "com.apple.Safari/Data/Library/Safari/a",
            containers + "com.docker.docker/Data/log/a",
            containers + "com.utmapp.UTM/Data/Documents/a.utm/disk",
            "Library/CloudStorage/GoogleDrive-me/My Drive/setup.dmg", "Library/Preferences/a.plist",
            "Library/Mobile Documents/com~apple~CloudDocs/setup.dmg", "Documents/setup.dmg",
            "Pictures/Photos Library.photoslibrary/originals/a", "Music/Music/a", "Applications/A.app/a",
            ".ssh/id_ed25519", ".cargo/bin/tool", ".cargo/credentials.toml", ".npmrc", ".docker/config.json",
            ".gradle/gradle.properties", ".m2/settings.xml", ".conda/environments.txt", ".ollama/id_ed25519",
            ".config/gh/hosts.yml", ".local/share/virtualenvs/a/bin/python", "miniconda3/envs/lab/bin/python",
            "go/bin/tool", "go/src/app/main.go", ".vscode/extensions/a/node_modules/a", ".nvm/versions/a",
        ] {
            try mac.file(path)
        }
        try mac.file(mac.applications + "/Slack.app/Contents/a")
        try mac.file(mac.disk + "/Applications/Final Cut Pro.app/Contents/a")
        try mac.file(mac.disk + "/Downloads/setup.dmg")
        // Caches of the same apps.
        let caches = [
            "Library/Caches/Google/Chrome", "Library/Caches/Google/Chrome Canary", "Library/Caches/Adobe",
            "Library/Caches/com.microsoft.VSCode.ShipIt", "Library/Caches/us.zoom.xos",
            "Library/Caches/com.spotify.client", "Library/Caches/company.thebrowser.Browser",
            "Library/Caches/ru.keepcoder.Telegram", "Library/Caches/md.obsidian", "Library/Caches/notion.id",
            containers + "com.microsoft.Word/Data/Library/Caches/com.microsoft.Word",
            containers + "net.whatsapp.WhatsApp/Data/Library/Caches/net.whatsapp.WhatsApp",
        ]
        for path in caches { try mac.file(path + "/data") }

        let report = try await mac.scanner(external: true).scan()
        XCTAssertEqual(report.paths("app-caches", in: mac), caches.sorted())
        XCTAssertEqual(report.categories.map(\.id), ["app-caches"])
    }

    // MARK: Unique data inside cache folders

    func testLocalHistoryOfIDEsIsNeverSafe() async throws {
        let mac = try CleanupFakeMac()
        let histories = [
            "Library/Caches/JetBrains/IntelliJIdea2026.2/LocalHistory/changes.storageData",
            "Library/Caches/Google/AndroidStudio2025.1/LocalHistory/changes.storageData",
        ]
        for path in histories { try mac.file(path) }
        try mac.file("Library/Caches/Google/Chrome/Default/Cache/data")

        let report = try await mac.scanner().scan()
        for path in histories {
            XCTAssertFalse(holds(mac.home + "/" + path, safePaths(report)), path)
        }
        XCTAssertEqual(
            report.paths("tool-folders", in: mac),
            ["Library/Caches/Google/AndroidStudio2025.1", "Library/Caches/JetBrains/IntelliJIdea2026.2"])
        XCTAssertEqual(report.category("tool-folders")?.risk, .review)
        // The cache of Chrome is next to Android Studio, and it is still a normal cache.
        XCTAssertEqual(report.paths("app-caches", in: mac), ["Library/Caches/Google/Chrome"])
        XCTAssertEqual(report.category("app-caches")?.items.first?.name, "Chrome")
        XCTAssertEqual(report.category("app-caches")?.items.first?.detail, "Google")
    }

    func testFilesThatWaitForAnUploadAreNotListed() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Caches/rclone/vfs/drive/thesis.docx")
        try mac.file(".cache/rclone/vfs/drive/thesis.docx")
        let editorCaches = "Library/Containers/com.acme.Editor/Data/Library/Caches"
        try mac.file(editorCaches + "/com.apple.nsurlsessiond/Uploads/a")
        try mac.file(editorCaches + "/CloudKit/Assets/a")
        try mac.file("Library/Caches/TemporaryItems/unsaved.doc")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [])
    }

    func testHistoryAndChatsInTheCommandLineCacheAreNotListed() async throws {
        let mac = try CleanupFakeMac()
        for path in ["zsh/history", "vim/undo/file", "emacs/auto-save/a", "lm-studio/conversations/a.json"] {
            try mac.file(".cache/" + path)
        }
        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [])
    }

    func testUnknownToolFoldersNeedAReview() async throws {
        let mac = try CleanupFakeMac()
        try mac.file(".cache/some-new-tool/data")
        try mac.file(".cache/tiny-tool/data", size: 1)
        try mac.file(".cache/puppeteer/chrome")
        // `mvn install:install-file` puts jars there that no server has.
        try mac.file(".m2/repository/com/acme/driver/1.0/driver.jar")

        var scanner = mac.scanner()
        scanner.limits.appCache = 5000

        let report = try await scanner.scan()
        XCTAssertEqual(
            report.paths("tool-folders", in: mac), [".cache/some-new-tool", ".m2/repository"])
        XCTAssertEqual(report.paths("package-caches", in: mac), [".cache/puppeteer"])
    }

    func testVirtualEnvironmentsOfPoetryAreNotSafe() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Library/Caches/pypoetry/virtualenvs/app-py3.13/pyvenv.cfg")
        try mac.file("Library/Caches/Cypress/15.0/Cypress.app/Contents/data")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(safePaths(report), [])
        XCTAssertEqual(
            report.paths("package-caches", in: mac), ["Library/Caches/Cypress", "Library/Caches/pypoetry"])
    }

    func testPrivatePodRepositoriesAreNotListed() async throws {
        let mac = try CleanupFakeMac()
        try mac.file(".cocoapods/repos/trunk/spec")
        try mac.file(".cocoapods/repos/acme-private/Specs/unpushed.podspec")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [mac.home + "/.cocoapods/repos/trunk"])
    }

    // MARK: Containers

    func testTheCacheFolderOfAContainerStays() async throws {
        let mac = try CleanupFakeMac()
        let caches = "Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Caches"
        try mac.file(caches + "/com.tinyspeck.slackmacgap/Cache/data", size: 20_000)
        try mac.file(caches + "/SentryCrash/report")
        try mac.file("Library/Containers/com.tinyspeck.slackmacgap/Data/Documents/unique")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.allPaths.map { $0.replacingOccurrences(of: mac.home + "/", with: "") },
            [caches + "/com.tinyspeck.slackmacgap", caches + "/SentryCrash"])
        let items = try XCTUnwrap(report.category("app-caches")?.items)
        XCTAssertEqual(items.map(\.name), ["Slackmacgap", "Slackmacgap"])
        XCTAssertEqual(
            items.map(\.detail),
            ["com.tinyspeck.slackmacgap", "com.tinyspeck.slackmacgap, SentryCrash"])
    }

    func testContainersOfIPadAppsShowTheApp() async throws {
        let mac = try CleanupFakeMac()
        let known = "Library/Containers/7B1C2D3E-0000-1111-2222-333344445555"
        try mac.propertyList(
            known + "/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.acme.Recipes"])
        try mac.file(known + "/Data/Library/Caches/images/a", size: 20_000)
        let unknown = "8C1C2D3E-0000-1111-2222-333344445555"
        try mac.file("Library/Containers/\(unknown)/Data/Library/Caches/images/a")
        let home = "Library/Containers/9D1C2D3E-0000-1111-2222-333344445555"
        try mac.propertyList(
            home + "/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.apple.homed.helper"])
        try mac.file(home + "/Data/Library/Caches/images/a")

        let items = try await mac.scanner().scan().category("app-caches")?.items ?? []
        XCTAssertEqual(items.map(\.name), ["Recipes", "Unknown App"])
        XCTAssertEqual(items.first?.detail, "com.acme.Recipes, images")
        XCTAssertEqual(items.last?.detail, unknown + ", images")
    }

    // MARK: Names

    func testNamesOfHelpersShowTheirApp() {
        let expected = [
            "com.microsoft.VSCode.ShipIt": "VSCode", "com.google.Keystone.Agent": "Keystone",
            "com.google.Chrome.helper": "Chrome", "com.jetbrains.intellij.ce": "Intellij",
            "com.raycast.macos": "Raycast", "com.spotify.client": "Spotify",
            "com.acme.12345678": "Acme", "net.whatsapp.WhatsApp": "WhatsApp",
            // A guess would be wrong for these, so the identifier itself is the name.
            "us.zoom.xos": "us.zoom.xos", "md.obsidian": "md.obsidian", "notion.id": "notion.id",
            "company.thebrowser.Browser": "company.thebrowser.Browser", "Adobe": "Adobe", "...": "...",
        ]
        for (identifier, name) in expected {
            XCTAssertEqual(CleanupNaming.app(identifier).name, name, identifier)
        }
    }

    // MARK: Downloads

    func testOnlyBrowserFilesCountAsUnfinished() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/Engine assembly.part/model")
        try mac.file("Downloads/film.part")
        try mac.file("Downloads/page.download/data")
        try mac.age("Downloads", days: 5)

        let report = try await mac.scanner().scan()
        XCTAssertEqual(
            report.paths("incomplete-downloads", in: mac), ["Downloads/film.part", "Downloads/page.download"])
    }

    func testAnOldDownloadWithAnUnreadablePartIsNotListed() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        let mac = try CleanupFakeMac()
        try mac.file("Downloads/project/asset", size: 100_000)
        try mac.file("Downloads/project/locked/recent")
        try mac.age("Downloads", days: 120)
        let locked = mac.home + "/Downloads/project/locked"
        XCTAssertEqual(chmod(locked, 0), 0)
        defer { _ = chmod(locked, 0o755) }

        let report = try await mac.scanner().scan()
        XCTAssertNil(report.category("old-downloads"))
        XCTAssertEqual(report.unreadablePaths, [locked])
    }

    func testTheDateOfTheLastOpeningIsRead() {
        // 2026-01-01 00:00:00 and 5 nanoseconds.
        let attribute: [UInt8] = [0x00, 0xB9, 0x55, 0x69, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(CleanupScanner.dateOpened(attribute), Date(timeIntervalSince1970: 1_767_225_600))
        XCTAssertNil(CleanupScanner.dateOpened([1, 2]))
    }

    func testDiskImagesCanHoldPersonalFilesAndTheTextSaysSo() {
        XCTAssertTrue(CleanupCatalog.installers.explanation.contains("your own files"))
    }

    // MARK: Projects

    func testFoldersWithCommonNamesNeedProofOfTheirTool() async throws {
        let mac = try CleanupFakeMac()
        for marker in ["Cargo.toml", "build.gradle", "composer.json", "Podfile"] {
            try mac.file("code/app/" + marker)
        }
        // Work of a person in folders that only share a name with build output.
        try mac.file("code/app/target/photos-of-the-target.psd")
        try mac.file("code/app/build/release-scripts.sh")
        try mac.file("code/app/vendor/contracts-with-vendors.pdf")
        try mac.file("code/app/Pods/podcast.wav")
        // Nothing says which packages to install again.
        try mac.file("code/lab/.venv/pyvenv.cfg")
        try mac.file("code/lab/.venv/lib/package")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [])
    }

    func testTheProjectSearchDoesNotEnterCloudFolders() async throws {
        let mac = try CleanupFakeMac()
        for folder in [
            "Dropbox", "Google Drive", "OneDrive - Acme", "pCloud Drive", "Nextcloud", "ownCloud", "MEGA",
            "MEGAsync", "Sync", "SynologyDrive", "Proton Drive", "Tresorit", "Seafile", "Box", "Syncthing",
            "kDrive", "Yandex.Disk",
        ] {
            try mac.file(folder + "/app/package.json")
            try mac.file(folder + "/app/node_modules/data")
        }
        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [])
    }

    func testTheProjectSearchDoesNotEnterItemsOfOtherCategories() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("go/pkg/mod/example.com/web/package.json")
        try mac.file("go/pkg/mod/example.com/web/node_modules/data")
        try mac.file("code/env/lib/python3.13/site-packages/lab/package.json")
        try mac.file("code/env/lib/python3.13/site-packages/lab/node_modules/data")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [mac.home + "/go/pkg/mod"])
    }

    // MARK: Odd input

    func testBrokenPropertyListsAndNames() async throws {
        let mac = try CleanupFakeMac()
        let device = "Library/Developer/CoreSimulator/Devices/0A1B2C3D-0000-1111-2222-33334444555"
        try mac.file(device + "1/device.plist", data: Data("not a plist".utf8))
        try mac.propertyList(device + "2/device.plist", ["name": 7])
        try mac.propertyList(device + "3/device.plist", ["name": "iPhone", "runtime": 5])
        try mac.file(device + "4/device.plist", data: Data())
        let backup = "Library/Application Support/MobileSync/Backup/"
        try mac.propertyList(backup + "a/Info.plist", ["Device Name": 1, "Last Backup Date": "today"])
        try mac.file(backup + "b/Info.plist", data: Data([0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30]))
        try mac.file(".Trash/\u{1F4F7} férias \u{0301}|*.mov")
        try mac.file(".Trash/line\nbreak")
        try mac.file("Library/Caches/com.\u{1F600}.\u{1F600}/a")
        try mac.file("Library/Containers/\u{0301}x/Data/Library/Caches/a/b")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.category("simulators")?.items.map(\.name), ["iPhone"])
        XCTAssertEqual(Set(report.category("device-backups")?.items.map(\.name) ?? []), ["a", "b"])
        XCTAssertEqual(report.category("trash")?.items.count, 2)
        XCTAssertEqual(report.category("app-caches")?.items.count, 2)
    }

    func testAMissingHomeGivesAnEmptyReport() async throws {
        let report = try await CleanupScanner(home: "/missing/home", volumes: [], userID: 501).scan()
        XCTAssertFalse(report.allPaths.contains { $0.hasPrefix("/missing") })
        XCTAssertTrue(report.unreadablePaths.isEmpty)
    }

    func testLinksAreNeverItems() async throws {
        let mac = try CleanupFakeMac()
        try mac.file("Documents/thesis/draft.docx")
        for link in [
            ".Trash/thesis", "Library/Caches/com.acme.link", "Library/Logs/thesis", "Downloads/a.dmg",
            ".cache/thesis", "Library/Developer/Xcode/DerivedData/thesis", "Downloads/thesis",
        ] {
            try mac.file(link + ".neighbour", size: 0)
            try FileManager.default.createSymbolicLink(
                atPath: mac.home + "/" + link, withDestinationPath: mac.home + "/Documents/thesis")
        }
        // The parent of the projects links to itself.
        try mac.file("code/app/package.json")
        try FileManager.default.createSymbolicLink(
            atPath: mac.home + "/code/app/node_modules", withDestinationPath: mac.home + "/code")

        let report = try await mac.scanner().scan()
        XCTAssertEqual(report.allPaths, [])
    }
}
