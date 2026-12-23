import Foundation
import XCTest

@testable import FootprintCore

final class LeftoverDiscoveryTests: XCTestCase {
    private var disk: TemporaryFolder!

    override func setUpWithError() throws {
        disk = try TemporaryFolder()
        try disk.folder("Applications")
    }

    private func apps(
        otherApps: [String] = [],
        signature: @escaping @Sendable (String) -> AppDiscovery.Signature = { _ in AppDiscovery.Signature() }
    ) async -> [InstalledApp] {
        await AppDiscovery(
            home: disk.path + "/Users/me", systemRoot: disk.path,
            otherApps: otherApps.map { disk.path + "/" + $0 }, signature: signature
        ).apps()
    }

    private func write(_ content: [String: Any], to name: String) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
        try disk.file(name)
        try data.write(to: URL(fileURLWithPath: disk.path + "/" + name))
    }

    private func bundle(_ name: String, _ identifier: String, _ info: [String: Any] = [:]) throws {
        try write(info.merging(["CFBundleIdentifier": identifier]) { $1 }, to: name + "/Contents/Info.plist")
    }

    func testSearchesEveryPlaceThatInstallersUse() async throws {
        let places = [
            "Applications/A.app": "com.test.a", "Applications/Utilities/B.app": "com.test.b",
            "Applications/One/Two/Three/C.app": "com.test.c", "Users/me/Applications/D.app": "com.test.d",
            "System/Applications/E.app": "com.apple.e", "System/Library/CoreServices/F.app": "com.apple.f",
            "Library/Application Support/Vendor/1.0/G.app": "com.test.g",
            "Library/PreferencePanes/H.prefPane": "com.test.h",
            "Users/me/Library/PreferencePanes/I.prefPane": "com.test.i",
            "Library/Input Methods/J.app": "com.test.j",
            "Library/Audio/Plug-Ins/VST3/Vendor/K.vst3": "com.test.k",
            "Library/QuickLook/L.qlgenerator": "com.test.l",
            "opt/homebrew/Caskroom/tool/1.0/M.app": "com.test.m",
            "usr/local/Cellar/tool/1.0/N.app": "com.test.n",
            "Volumes/Disk/O.app": "com.test.o", "Volumes/Disk/Applications/Folder/P.app": "com.test.p",
            "Users/Shared/Games/Q.app": "com.test.q",
            "Users/me/Library/Application Support/Steam/steamapps/common/Game/R.app": "com.test.r",
        ]
        for (path, identifier) in places { try bundle(path, identifier) }
        try bundle("Applications/One/Two/Three/Four/TooDeep.app", "com.test.deep")
        try bundle("Volumes/Disk/Folder/Hidden.app", "com.test.hidden")

        let found = await apps()
        XCTAssertEqual(Set(found.map(\.bundleID)), Set(places.values))
        XCTAssertEqual(found.count, places.count)
    }

    func testFindsPluginsOfOtherApps() async throws {
        let places = [
            "Library/Application Support/Avid/Audio/Plug-Ins/Vendor/A.aaxplugin": "com.test.a",
            "Library/Application Support/Adobe/Common/Plug-ins/7.0/MediaCore/Vendor/B.plugin": "com.test.b",
            "Library/OFX/Plugins/Vendor/C.ofx.bundle": "com.test.c",
            "Library/Plug-Ins/FxPlug/D.fxplug": "com.test.d",
            "Library/Audio/MIDI Drivers/E.plugin": "com.test.e",
        ]
        for (path, identifier) in places { try bundle(path, identifier) }
        let found = await apps()
        XCTAssertEqual(Set(found.map(\.bundleID)), Set(places.values))
    }

    func testReadsAppsThatSpotlightKnows() async throws {
        try bundle("Applications/Main.app", "com.test.main")
        try bundle("Applications/Main.app/Contents/Helpers/Inside.app", "com.test.inside")
        try bundle("Users/me/Downloads/Odd/Place/Loose.app", "com.test.loose")
        try bundle("Users/me/.Trash/Deleted.app", "com.test.deleted")
        let found = await apps(otherApps: [
            "Applications/Main.app", "Applications/Main.app/Contents/Helpers/Inside.app",
            "Users/me/Downloads/Odd/Place/Loose.app", "Users/me/.Trash/Deleted.app",
            "Users/me/Missing.app",
        ])
        XCTAssertEqual(found.map(\.bundleID), ["com.test.main", "com.test.loose"])
    }

    func testAppsOnADisconnectedDiskAreInstalled() async throws {
        try bundle("Applications/Main.app", "com.test.main")
        let manager = FileManager.default
        for (name, target) in [
            ("Linked", "/Volumes/Missing/Linked.app"), ("Broken", "/Applications/Old Folder/Broken.app"),
        ] {
            try manager.createSymbolicLink(
                atPath: "\(disk.path)/Applications/\(name).app", withDestinationPath: target)
        }
        let tile = { (name: String, path: String) -> [String: Any] in
            ["tile-data": [
                "bundle-identifier": "com.test." + name, "file-label": name,
                "file-data": ["_CFURLString": path, "_CFURLStringType": 15] as [String: Any],
            ] as [String: Any]]
        }
        try write(
            ["persistent-apps": [
                tile("docked", "file:///Volumes/Missing/My%20Apps/Docked%20App.app/"),
                tile("deleted", "file:///Applications/Deleted.app/"), ["tile-type": "spacer-tile"],
            ]], to: "Users/me/Library/Preferences/com.apple.dock.plist")

        let found = await apps()
        XCTAssertEqual(found.map(\.bundleID).sorted(), ["", "com.test.docked", "com.test.main"])
        XCTAssertEqual(found.first { $0.bundleID.isEmpty }?.names, ["Linked"])
        XCTAssertEqual(found.first { $0.bundleID == "com.test.docked" }?.names, ["docked", "Docked App"])
    }

    func testFindsNothingWithoutTheApplicationsFolder() async throws {
        // The folder is on a disk that is not connected. All its apps would look uninstalled.
        try bundle("System/Applications/Notes.app", "com.apple.Notes")
        let folder = disk.path + "/Applications"
        try FileManager.default.removeItem(atPath: folder)
        try FileManager.default.createSymbolicLink(
            atPath: folder, withDestinationPath: "/Volumes/Missing/Apps")
        let found = await apps()
        XCTAssertEqual(found, [])
    }

    func testAppThatIsNotReadableStillCounts() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        try bundle("Applications/Private.app", "com.test.private")
        let app = disk.path + "/Applications/Private.app"
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: app)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: app) }
        let found = await apps()
        XCTAssertEqual(found.map(\.names), [["Private"]])
    }

    func testReadsNamesAndFolder() async throws {
        try bundle(
            "Applications/Suite 9/Tool.app", "com.test.tool",
            ["CFBundleName": "T", "CFBundleDisplayName": "The Tool", "CFBundleExecutable": "tool-bin"])
        let app = try await XCTUnwrapAsync(await apps().first)
        XCTAssertEqual(app.names, ["Tool", "T", "The Tool", "tool-bin", "Suite 9"])
        XCTAssertEqual(app.path, disk.path + "/Applications/Suite 9/Tool.app")
    }

    func testReadsEverythingInsideAnApp() async throws {
        let app = "Applications/Main.app"
        try bundle(app, "com.test.main", ["SMPrivilegedExecutables": ["com.test.root-tool": "requirement"]])
        try bundle(app + "/Contents/Library/LoginItems/Login.app", "com.test.login")
        try bundle(app + "/Contents/Library/LoginItems/Login.app/Contents/PlugIns/Deep.appex", "com.test.deep")
        try bundle(app + "/Contents/PlugIns/Share.appex", "com.test.share")
        try bundle(app + "/Contents/Extensions/Intent.appex", "com.test.intent")
        try bundle(app + "/Contents/XPCServices/Service.xpc", "com.test.service")
        try bundle(app + "/Contents/Helpers/Helper.app", "com.test.helpers")
        try bundle(app + "/Contents/Frameworks/Renderer.app", "com.test.renderer")
        try bundle(app + "/Contents/Library/SystemExtensions/Net.systemextension", "com.test.net")
        try bundle(app + "/Contents/Library/Spotlight/Import.mdimporter", "com.test.import")
        try bundle(app + "/Contents/Watch/Watch.app", "com.test.watch")
        try bundle(app + "/Contents/Frameworks/Library.framework", "com.other.framework")
        try write(["Label": "com.test.job"], to: app + "/Contents/Library/LaunchAgents/job-file.plist")
        try write(
            ["Label": "com.test.daemon"], to: app + "/Contents/Library/LaunchDaemons/com.test.daemon.plist")
        try disk.file(app + "/Contents/Library/LaunchServices/com.test.blessed")
        try disk.file(app + "/Contents/Resources/app-update.yml")
        try Data("provider: generic\nupdaterCacheDirName: main-app-updater\n".utf8)
            .write(to: URL(fileURLWithPath: disk.path + "/" + app + "/Contents/Resources/app-update.yml"))

        let found = await apps()
        XCTAssertEqual(found.map(\.bundleID), ["com.test.main"], "The search must not enter the app.")
        XCTAssertEqual(
            found.first?.embeddedIDs,
            [
                "com.test.root-tool", "com.test.login", "com.test.deep", "com.test.share", "com.test.intent",
                "com.test.service", "com.test.helpers", "com.test.renderer", "com.test.net", "com.test.import",
                "com.test.watch", "com.test.job", "job-file", "com.test.daemon", "com.test.blessed",
            ])
        XCTAssertEqual(found.first?.names, ["Main", "main-app-updater"])
    }

    func testReadsAnIPhoneApp() async throws {
        let inner = "Applications/Game.app/Wrapper/GameInternal.app"
        try write(
            ["CFBundleIdentifier": "com.test.game", "CFBundleDisplayName": "The Game"],
            to: inner + "/Info.plist")
        try write(
            ["CFBundleIdentifier": "com.test.game.widget"], to: inner + "/PlugIns/Widget.appex/Info.plist")

        // The outer folder has no signature. Only the app inside it has one.
        let signed = disk.path + "/" + inner
        let app = try await XCTUnwrapAsync(
            await apps { path in
                path == signed ? AppDiscovery.Signature(teamID: "AB12CD34EF", appGroups: ["group.games"])
                    : AppDiscovery.Signature()
            }.first)
        XCTAssertEqual(app.teamID, "AB12CD34EF")
        XCTAssertEqual(app.appGroups, ["group.games"])
        XCTAssertEqual(app.bundleID, "com.test.game")
        XCTAssertEqual(app.embeddedIDs, ["com.test.game.widget"])
        XCTAssertTrue(app.names.isSuperset(of: ["Game", "The Game"]))
    }

    func testFolderThatOnlyLooksLikeAnAppIsNotAnApp() async throws {
        try disk.file("Library/Application Support/com.gone.app/data.bin", size: 10)
        try bundle("Library/Application Support/com.vendor.app/Real.app", "com.test.real")
        let found = await apps()
        XCTAssertEqual(found.map(\.bundleID), ["com.test.real"])
    }

    func testDamagedAppStillCounts() async throws {
        try disk.file("Applications/Broken.app/Contents/MacOS/Broken")
        let found = await apps()
        XCTAssertEqual(found.map(\.names), [["Broken"]])
    }

    func testFollowsLinksAndEndsLoops() async throws {
        try bundle("Volumes/Disk/Moved/Tool.app", "com.test.moved")
        try disk.folder("Applications/Loop")
        let manager = FileManager.default
        try manager.createSymbolicLink(
            atPath: disk.path + "/Applications/Games", withDestinationPath: disk.path + "/Volumes/Disk/Moved")
        try manager.createSymbolicLink(
            atPath: disk.path + "/Applications/Loop/Again", withDestinationPath: disk.path + "/Applications")
        let found = await apps()
        XCTAssertEqual(found.map(\.bundleID), ["com.test.moved"])
    }

    func testFindsSteamGamesOnOtherDisks() async throws {
        let library = disk.path + "/Volumes/Games/SteamLibrary"
        try bundle("Volumes/Games/SteamLibrary/steamapps/common/Knight Game/Knight.app", "unity.Team.Knight")
        let list = "Users/me/Library/Application Support/Steam/steamapps/libraryfolders.vdf"
        try disk.file(list)
        try Data("\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"\(library)\"\n\t}\n}\n".utf8)
            .write(to: URL(fileURLWithPath: disk.path + "/" + list))
        let found = await apps()
        XCTAssertEqual(found.first?.names, ["Knight", "Knight Game"])
    }

    func testReadsSignaturesOfTheAppAndItsExtensions() async throws {
        try bundle("Applications/Main.app", "com.test.main")
        try bundle("Applications/Main.app/Contents/PlugIns/Share.appex", "com.test.main.share")
        try bundle("System/Applications/Notes.app", "com.apple.Notes")
        let found = await apps { path in
            path.hasSuffix(".appex")
                ? AppDiscovery.Signature(teamID: "AB12CD34EF", appGroups: ["group.share"])
                : AppDiscovery.Signature(teamID: "AB12CD34EF", appGroups: ["group.main"])
        }
        XCTAssertEqual(found.map(\.teamID), ["AB12CD34EF", nil])
        XCTAssertEqual(found.first?.appGroups, ["group.main", "group.share"])
    }

    func testCancelledSearchFindsNothing() async throws {
        for index in 0..<20 { try bundle("Applications/App\(index).app", "com.test.app\(index)") }
        let discovery = AppDiscovery(home: disk.path, systemRoot: disk.path) { _ in AppDiscovery.Signature() }
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return await discovery.apps()
        }
        task.cancel()
        let found = await task.value
        XCTAssertEqual(found, [])
    }

    func testReadsTheAnswerOfSpotlight() {
        let output = Data("/Users/me/A.app\0/Users/me/Line\nBreak.app\0/System/Applications/B.app\0".utf8)
        XCTAssertEqual(
            SystemApps.paths(inSpotlightOutput: output), ["/Users/me/A.app", "/Users/me/Line\nBreak.app"])
        XCTAssertEqual(SystemApps.paths(inSpotlightOutput: Data()), [])
    }

    func testDeletedAppsAreNotInstalled() throws {
        try disk.folder("Applications/Here.app")
        try disk.folder("Users/me/.Trash/Gone.app")
        try disk.folder("Volumes/Disk/.Trashes/501/Gone.app")
        try disk.folder("Users/me/Library/Caches/com.test.ShipIt/Gone.app")
        try disk.folder("Volumes/Old/Backups.backupdb/Mac/Gone.app")
        XCTAssertTrue(SystemApps.isInstalledLocation(disk.path + "/Applications/Here.app"))
        for path in [
            "/Users/me/.Trash/Gone.app", "/Volumes/Disk/.Trashes/501/Gone.app", "/Applications/Missing.app",
            "/Users/me/Library/Caches/com.test.ShipIt/Gone.app", "/Volumes/Old/Backups.backupdb/Mac/Gone.app",
        ] { XCTAssertFalse(SystemApps.isInstalledLocation(disk.path + path), path) }
    }
}

/// `XCTUnwrap` does not accept an expression that waits.
func XCTUnwrapAsync<T>(
    _ expression: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line
) async throws -> T {
    let value = try await expression()
    return try XCTUnwrap(value, file: file, line: line)
}
