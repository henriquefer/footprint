import Foundation
import XCTest

@testable import FootprintCore

/// Items that the finder must never show. Each one belongs to something that is in use.
final class LeftoverSafetyTests: XCTestCase {
    private var disk: LeftoverDisk!

    override func setUpWithError() throws {
        disk = try LeftoverDisk()
        // Proof that the finder works in every test: this one item must always be there.
        try disk.support("com.control.Gone")
    }

    private func assertOnlyControlIsListed(
        _ finder: LeftoverFinder? = nil, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let groups = try await (finder ?? disk.finder()).find().groups
        XCTAssertEqual(groups.map(\.id), ["com.control.Gone"], file: file, line: line)
        XCTAssertEqual(groups.first?.items.count, 1, file: file, line: line)
    }

    func testNeverListsDataOfInstalledApps() async throws {
        let user = "Users/me/Library/"
        for path in [
            "Application Support/com.installed.Viewer", "Application Support/Viewer",
            "Caches/COM.INSTALLED.VIEWER",
            "Application Support/Installed", "Caches/com.installed.Viewer.ShipIt", "Caches/viewer-updater",
            "Containers/com.installed.Viewer", "Containers/com.installed.Viewer.Widget",
            "Containers/com.installed.ViewerLogin", "Group Containers/group.com.installed.shared",
            "Group Containers/TEAM000001.anything", "Group Containers/TEAM000001.org.unrelated.name",
            "Application Scripts/com.installed.Viewer",
            "Saved Application State/com.installed.Viewer.savedState",
            "WebKit/com.installed.Viewer", "Logs/Viewer", "Logs/Viewer 2",
        ] { try disk.item(user + path) }
        try disk.preferences("com.installed.Viewer.plist")
        try disk.preferences("ByHost/com.installed.Viewer.F7AA4825-2366-5C1F-A3A2-7EA98888C66E.plist")
        try disk.folder.file("Library/PrivilegedHelperTools/com.installed.Viewer.helper", size: 10)
        try await assertOnlyControlIsListed()
    }

    func testNeverListsAnAppWithAnUnusualIdentifier() async throws {
        disk.apps.append(
            InstalledApp(bundleID: "abnerworks.Typora", names: ["Typora"], path: "/Applications/Typora.app"))
        try disk.support("abnerworks.Typora")
        try disk.item("Users/me/Library/Containers/abnerworks.Typora")
        try await assertOnlyControlIsListed()
    }

    func testNeverListsAppsThatOnlyMacOSKnows() async throws {
        try disk.support("org.elsewhere.App")
        try disk.item("Users/me/Library/Containers/org.elsewhere.App.Extension")
        try await assertOnlyControlIsListed(disk.finder { $0 == "org.elsewhere.App" })
    }

    func testNeverListsAnythingOfApple() async throws {
        for name in [
            "com.apple.TCC", "com.apple.Safari", "MobileSync", "AddressBook", "Animoji", "CallHistoryDB",
            "CallHistoryTransactions", "CloudDocs", "CrashReporter", "DiskImages", "FaceTime", "FileProvider",
            "homeenergyd", "icdd", "Knowledge", "locationaccessstored", "networkserviceproxy", "stickersd",
            "SyncServices", "iLifeMediaBrowser", "FamilyCircle", "BTServer", "ProApps", "Script Editor", "Apple",
            "is.workflow.my.app",
        ] {
            try disk.support(name)
            try disk.item("Library/Application Support/" + name)
        }
        for name in ["CloudKit", "GeoServices", "PassKit", "softwareupdate", "ColorSync", "Desktop Pictures"] {
            try disk.item("Users/me/Library/Caches/" + name)
        }
        for name in [
            "Assistant", "Baseband", "CoreSimulator", "DiagnosticReports", "PhotosSearch.aapbz",
            "SiriTTSService",
        ] {
            try disk.item("Users/me/Library/Logs/" + name)
        }
        for name in ["hidfw-crashlogs", "WindowServer", "Xsan"] { try disk.item("Library/Logs/" + name) }
        for name in [
            "group.com.apple.notes", "243LU875E5.groups.com.apple.podcasts", "74J34U3R6X.com.apple.iWork",
            "74J34U3R6X.Unknown", "group.is.workflow.shortcuts", "systemgroup.com.apple.something",
        ] { try disk.item("Users/me/Library/Group Containers/" + name) }
        for name in [
            "com.apple.dock.plist", "loginwindow.plist", "pbs.plist", "org.cups.PrintingPrefs.plist",
            "systemgroup.com.apple.icloud.searchpartyd.sharedsettings.plist", "ContextStoreAgent.plist",
        ] { try disk.preferences(name) }
        try disk.launchItem("com.apple.gone", program: "/usr/libexec/gone")
        try await assertOnlyControlIsListed()
    }

    func testNeverListsOlderDataOfApple() async throws {
        for name in ["iPhone Updater Logs", "iPad Updater Logs", "iPod Updater Logs"] {
            try disk.item("Users/me/Library/Logs/" + name)
        }
        for name in ["iWork '09", "iLifeAssetManagement", "iLifeSlideshow", "icloudmailagent"] {
            try disk.support(name)
        }
        try await assertOnlyControlIsListed()
    }

    func testNeverListsNamesOfTheRunningSystem() async throws {
        for name in ["futured", "FutureKit", "Future Agent", "futurestored"] { try disk.support(name) }
        try disk.folder.file("usr/libexec/futured")
        try disk.folder.folder("System/Library/PrivateFrameworks/FutureKit.framework")
        try disk.folder.folder("System/Library/CoreServices/Future Agent.app")
        try disk.folder.file("System/Library/LaunchAgents/com.apple.futurestored.plist")
        try await assertOnlyControlIsListed()
    }

    func testNeverListsDataOfCommandLineTools() async throws {
        for name in [
            "Homebrew", "pip", "npm", "node-gyp", "Yarn", "pnpm", "go-build", "go", "bazel", "bazelisk",
            "CocoaPods", "carthage", "deno", "typescript", "ms-playwright", "electron", "uv", "ruff",
            "rust-analyzer", "Java", "XcodeInstall", "some-tool-nodejs", "org.swift.swiftpm",
            "org.carthage.CarthageKit", "com.vercel.cli", "fontconfig", "io.sentry", "SentryCrash",
            "com.crashlytics.data", "org.sparkle-project.Sparkle", "com.android.Emulator",
            "com.revenuecat.user_defaults",
        ] {
            try disk.support(name)
            try disk.item("Users/me/Library/Caches/" + name)
        }
        try disk.preferences("unity.Studio.Some Game.plist")
        try disk.preferences("com.oracle.java.JavaAppletPlugin.plist")
        try disk.item("Library/Application Support/regid.1986-12.com.adobe")
        try await assertOnlyControlIsListed()
    }

    func testNeverListsDataOfInstalledCommands() async throws {
        try disk.folder.file("opt/homebrew/bin/obscuretool")
        try disk.folder.file("Users/me/.cargo/bin/rustything")
        try disk.folder.folder("usr/local/Cellar/some-formula@16")
        try disk.folder.file("usr/bin/systool")
        for name in ["ObscureTool", "org.someone.rustything", "some-formula", "systool", "obscuretool-updater"] {
            try disk.support(name)
        }
        try await assertOnlyControlIsListed()
    }

    func testCommandWithTheNameOfAnAppLowersTheConfidence() async throws {
        try disk.folder.file("usr/local/bin/boxer")
        try disk.item("Users/me/Library/Containers/com.boxer.boxer")
        let summary = try await disk.summary()
        XCTAssertEqual(summary["com.boxer.boxer"], .medium)
    }

    func testBrokenLinkToACommandProvesNothing() async throws {
        try disk.folder.folder("usr/local/bin")
        try FileManager.default.createSymbolicLink(
            atPath: disk.root + "/usr/local/bin/boxer", withDestinationPath: "/Applications/Boxer.app/boxer")
        try disk.support("com.boxer.boxer")
        let summary = try await disk.summary()
        XCTAssertEqual(summary["com.boxer.boxer"], .high)
    }

    func testNeverListsDataOfToolsInOtherFolders() async throws {
        for command in [
            "Users/me/Library/Python/3.12/bin/pythontool", "Users/me/miniconda3/bin/condatool",
            "Library/Frameworks/Python.framework/Versions/3.13/bin/frameworktool", "opt/vendor/bin/vendortool",
        ] { try disk.folder.file(command) }
        try disk.folder.file("etc/paths.d/vendor")
        try Data("/opt/vendor/bin\n".utf8).write(to: URL(fileURLWithPath: disk.root + "/etc/paths.d/vendor"))
        for name in ["io.python.pythontool", "condatool", "org.example.frameworktool", "vendortool"] {
            try disk.support(name)
        }
        try await assertOnlyControlIsListed()
    }

    func testNeverListsNamesWithoutAMeaning() async throws {
        for name in ["ab", "12345", "3F2504E04F89", "Caches", "Logs", "temp", "Crash Reports", "Backups"] {
            try disk.support(name)
        }
        try disk.support("3F2504E0-4F89-41D3-9A0C-0305E82C3301")
        try await assertOnlyControlIsListed()
    }

    func testSuitesProtectAllTheirApps() async throws {
        disk.apps += [
            InstalledApp(bundleID: "com.jetbrains.goland", names: ["GoLand"], path: "/Applications/GoLand.app"),
            InstalledApp(bundleID: "com.adobe.Reader", names: ["Reader"], path: "/Applications/Reader.app"),
        ]
        for name in [
            "JetBrains", "com.jetbrains.intellij", "Adobe", "com.adobe.Photoshop", "Adobe Photoshop 2019",
        ] {
            try disk.support(name)
        }
        try await assertOnlyControlIsListed()
    }

    func testSuiteWithoutAnInstalledAppIsALeftover() async throws {
        try disk.support("JetBrains")
        try disk.support("com.jetbrains.intellij")
        let summary = try await disk.summary()
        XCTAssertEqual(
            summary, ["JetBrains": .low, "com.jetbrains.intellij": .high, "com.control.Gone": .high])
    }

    func testFolderThatContainsAnInstalledAppIsInUse() async throws {
        let folder = "Library/Application Support/Odd Vendor"
        try disk.item(folder)
        disk.apps.append(
            InstalledApp(bundleID: "com.updates.Agent", names: [], path: "\(disk.root)/\(folder)/2.0/Agent.app"))
        try await assertOnlyControlIsListed()
    }

    // MARK: Background tasks

    func testLaunchItemOfInstalledSoftwareIsInUse() async throws {
        // A driver without an app. Its background task protects all the data of its developer.
        try disk.folder.file("usr/local/driver/driverd", size: 10)
        try disk.launchItem("com.driver.driverd", program: "/usr/local/driver/driverd")
        try disk.support("com.driver.driverd")
        try disk.item("Library/Application Support/Driver")
        try await assertOnlyControlIsListed()
    }

    func testBackgroundTaskOfAToolProtectsItsFolder() async throws {
        // The identifier is on the list of shared tools, but the task is still proof.
        try disk.folder.file("usr/local/jamf/bin/jamf", size: 10)
        try disk.launchItem("com.jamf.management.daemon", program: "/usr/local/jamf/bin/jamf")
        try disk.item("Library/Application Support/JAMF")
        try await assertOnlyControlIsListed()
    }

    func testChainOfBackgroundTasksProtectsEachFolder() async throws {
        // The first task protects the folder `Chain`, and that folder has the program of the second.
        try disk.folder.file("usr/local/bin/first", size: 10)
        try disk.launchItem("com.chain.first", program: "/usr/local/bin/first")
        try disk.item("Library/Application Support/Chain")
        try disk.folder.file("Library/Application Support/Chain/second", size: 10)
        try disk.launchItem("net.second.task", program: "/Library/Application Support/Chain/second")
        try disk.support("net.second.task")
        try await assertOnlyControlIsListed()
    }

    func testBackgroundTaskOfAnInstalledAppProtectsTheFolderOfItsProgram() async throws {
        try disk.item("Library/Application Support/Oddly Named")
        try disk.folder.file("Library/Application Support/Oddly Named/agent", size: 10)
        try disk.launchItem(
            "com.installed.Viewer.agent", program: "/Library/Application Support/Oddly Named/agent")
        try await assertOnlyControlIsListed()
    }

    func testDoesNotListLaunchItemsWithoutProof() async throws {
        let folder = "Users/me/Library/LaunchAgents/"
        // The app is a link to a disk that is not connected.
        try disk.folder.folder("Applications")
        try FileManager.default.createSymbolicLink(
            atPath: disk.root + "/Applications/Linked.app",
            withDestinationPath: "/Volumes/Missing/Linked.app")
        try disk.launchItem("com.linked.agent", program: "/Applications/Linked.app/Contents/MacOS/agent")
        try disk.folder.file("bin/sh", size: 10)
        // The program is on a disk that is not connected.
        try disk.launchItem("com.external.agent", program: "/Volumes/Missing/App.app/agent")
        try disk.launchItem("com.relative.agent", program: "agent")
        try disk.plist(folder + "com.script.agent.plist", [
            "Label": "com.script.agent", "ProgramArguments": ["/bin/sh", "/Users/me/missing.sh"],
        ])
        try disk.plist(folder + "com.nothing.agent.plist", ["Label": "com.nothing.agent"])
        try disk.folder.file(folder + "com.damaged.agent.plist", size: 100)
        try await assertOnlyControlIsListed()
    }

    func testMissingScriptProtectsNothing() async throws {
        try disk.folder.file("bin/sh", size: 10)
        try disk.plist("Library/LaunchDaemons/com.script.Tool.plist", [
            "Label": "com.script.Tool", "ProgramArguments": ["/bin/sh", "/usr/local/gone.sh"],
        ])
        let support = try disk.support("com.script.Tool")
        let group = try await disk.groups().first { $0.id == "com.script.Tool" }
        XCTAssertEqual(group?.items.map(\.path), [support])
        XCTAssertEqual(group?.confidence, .high)
    }

    func testLaunchItemOnAConnectedDiskIsProof() async throws {
        try disk.folder.folder("Volumes/Disk")
        try disk.launchItem("com.external.agent", program: "/Volumes/Disk/App.app/agent")
        let summary = try await disk.summary()
        XCTAssertEqual(summary["com.external"], .high)
    }

    func testScriptInALeftoverFolderKeepsTheFolderAlive() async throws {
        try disk.folder.file("bin/sh", size: 10)
        try disk.item("Library/Application Support/Script Home")
        try disk.folder.file("Library/Application Support/Script Home/run.sh", size: 10)
        try disk.plist("Library/LaunchDaemons/local.script.plist", [
            "Label": "local.script",
            "ProgramArguments": ["/bin/sh", "/Library/Application Support/Script Home/run.sh"],
        ])
        let groups = try await disk.groups()
        let group = try XCTUnwrap(groups.first { $0.id == "Script Home" })
        XCTAssertEqual(group.confidence, .low)
        XCTAssertEqual(group.items.count, 2)
        XCTAssertEqual(
            group.reason,
            "No installed app has the name Script Home, but a background task still starts a program "
                + "from this folder.")
    }

    // MARK: Paths

    func testIgnoresLinksHiddenItemsAndPackages() async throws {
        try disk.item("Volumes/Disk/Data")
        try FileManager.default.createSymbolicLink(
            atPath: disk.home + "/Library/Application Support/com.gone.Linked",
            withDestinationPath: disk.root + "/Volumes/Disk/Data")
        try disk.support(".com.gone.Hidden")
        try disk.support("Something.bundle")
        try disk.support("default.store")
        for name in ["store.v1.db", "io.recorder", "app.log"] {
            try disk.folder.file("Users/me/Library/Application Support/" + name, size: 2_000_000)
        }
        try await assertOnlyControlIsListed()
    }

    func testEveryResultPassesTheDeletionPolicy() async throws {
        let blocked = try disk.support("com.gone.Blocked")
        var finder = disk.finder()
        let allows = finder.allowsDeletion
        finder.allowsDeletion = { $0 != blocked && allows($0) }
        try await assertOnlyControlIsListed(finder)
    }

    func testUsesTheDeletionPolicyByDefault() {
        let finder = LeftoverFinder(home: "/Users/me", index: InstalledAppIndex(apps: []))
        XCTAssertFalse(finder.allowsDeletion("/Users/me/Library/Caches"))
        XCTAssertTrue(finder.allowsDeletion("/Users/me/Library/Caches/com.gone.App"))
    }

    func testFindsNothingWhenNoAppsAreKnown() async throws {
        disk.apps = []
        let report = try await disk.finder().find()
        XCTAssertTrue(report.groups.isEmpty)
    }
}
