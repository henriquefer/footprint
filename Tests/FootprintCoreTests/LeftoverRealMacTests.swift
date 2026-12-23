import Foundation
import XCTest

@testable import FootprintCore

/// An app as its developer ships it, with the files that it keeps in the Library.
struct RealApp {
    /// The name that a person knows. The leftovers of the app must show it.
    let name: String
    let path: String
    let bundleID: String
    var info: [String: String] = [:]
    var team = ""
    var groups: Set<String> = []
    /// Paths of bundles inside the app, with their identifiers.
    var parts: [String: String] = [:]
    /// Paths below `~/Library`, or below `/Library` with `/` at the start.
    var files: [String] = []
    /// Apps that the installer puts outside the main app, with their identifiers.
    var companions: [String: String] = [:]
    /// Containers with random names, and the identifiers of their iPhone apps.
    var phoneContainers: [String: String] = [:]
    /// The confidence after the deletion of the app. `nil` when nothing may appear.
    var confidence: LeftoverConfidence? = .high
}

/// A fake Mac with real apps. It builds their bundles, and searches for them as `discover` does.
final class RealMac {
    let disk: LeftoverDisk
    let apps: [InstalledApp]
    let candidates: [LeftoverCandidate]
    /// The owner of each file.
    private(set) var owners: [String: String] = [:]

    init() async throws {
        let disk = try LeftoverDisk()
        var signatures: [String: AppDiscovery.Signature] = [:]
        for app in Self.catalog {
            // An iPhone app has no `Contents` folder.
            let content = app.path.contains("/Wrapper/") ? "" : "/Contents"
            try disk.plist(
                "\(app.path)\(content)/Info.plist",
                app.info.merging(["CFBundleIdentifier": app.bundleID]) { $1 })
            for (part, identifier) in app.parts {
                try disk.plist(
                    "\(app.path)\(content)/\(part)\(content)/Info.plist", ["CFBundleIdentifier": identifier])
            }
            for (path, identifier) in app.companions {
                try disk.plist(path + "/Contents/Info.plist", ["CFBundleIdentifier": identifier])
            }
            signatures["\(disk.root)/\(app.path)"] = .init(teamID: app.team, appGroups: app.groups)
            for file in app.files {
                let path = file.hasPrefix("/") ? "Library" + file : "Users/me/Library/" + file
                owners[path] = app.name
                let isFile = [".plist", ".binarycookies", ".log"].contains(where: path.hasSuffix)
                    || path.contains("/PrivilegedHelperTools/")
                if isFile { try disk.folder.file(path, size: 10) } else { try disk.item(path, size: 10) }
            }
            for (folder, identifier) in app.phoneContainers {
                let path = "Users/me/Library/Containers/" + folder
                owners[path] = app.name
                try disk.plist(
                    path + "/.com.apple.containermanagerd.metadata.plist",
                    ["MCMMetadataIdentifier": identifier])
            }
        }
        let known = signatures
        self.disk = disk
        apps = await AppDiscovery(home: disk.home, systemRoot: disk.root) { known[$0] ?? .init() }.apps()
        candidates = try LibraryReader(home: disk.home, root: disk.root).candidates
    }

    struct Leftover {
        let name: String
        let confidence: LeftoverConfidence
        let paths: [String]
    }

    /// The leftovers on this Mac after the deletion of one app.
    func leftovers(without name: String? = nil) throws -> [Leftover] {
        let gone = Self.catalog.filter { $0.name == name }.flatMap { [$0.path] + $0.companions.keys }
            .map { disk.root + "/" + $0 }
        let index = InstalledAppIndex(
            apps: apps.filter { app in !gone.contains { PathTools.contains(folder: app.path, path: $0) } })
        let matcher = LeftoverMatcher(
            index: index, commands: InstalledCommands(home: disk.home, systemRoot: disk.root),
            systemNames: SystemNames(systemRoot: disk.root))
        return try matcher.drafts(from: candidates).compactMap { draft in
            LeftoverAssessment(draft, isRecent: false).map { assessment in
                Leftover(
                    name: draft.name, confidence: assessment.confidence,
                    paths: draft.members.map { String($0.path.dropFirst(disk.root.count + 1)) })
            }
        }
    }
}

final class LeftoverRealMacTests: XCTestCase {
    func testListsNothingWhenAllAppsAreInstalled() async throws {
        let mac = try await RealMac()
        XCTAssertEqual(mac.apps.count, RealMac.catalog.count + 1)
        let leftovers = try mac.leftovers()
        XCTAssertEqual(leftovers.map(\.paths), [])
    }

    func testFindsOnlyTheFilesOfTheDeletedApp() async throws {
        let mac = try await RealMac()
        for app in RealMac.catalog {
            let leftovers = try mac.leftovers(without: app.name)
            for path in leftovers.flatMap(\.paths) {
                XCTAssertEqual(mac.owners[path], app.name, "Without \(app.name): \(path)")
            }
            XCTAssertEqual(leftovers.first { $0.name == app.name }?.confidence, app.confidence, app.name)
            let names = leftovers.map(\.name)
            XCTAssertEqual(Set(names).count, names.count, "Two groups have one name: \(names)")
        }
    }
}

extension RealMac {
    static let catalog: [RealApp] = [
        RealApp(
            name: "Chrome", path: "Applications/Google Chrome.app", bundleID: "com.google.Chrome",
            info: ["CFBundleName": "Chrome", "CFBundleExecutable": "Google Chrome"], team: "EQHXZ8M8AV",
            parts: ["Frameworks/Google Chrome Helper.app": "com.google.Chrome.helper"],
            files: [
                "Application Support/Google", "Caches/Google", "Caches/com.google.Chrome",
                "Caches/com.google.SoftwareUpdate", "Caches/com.google.Keystone",
                "HTTPStorages/com.google.Keystone", "HTTPStorages/com.google.GoogleUpdater",
                "Preferences/com.google.Chrome.plist", "Preferences/com.google.Keystone.Agent.plist",
                "Preferences/com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan.plist",
                "Saved Application State/com.google.Chrome.savedState",
                "Saved Application State/com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan.savedState",
                "/Google", "/Application Support/Google", "Logs/GoogleSoftwareUpdateAgent.log",
            ],
            confidence: .medium),
        RealApp(
            name: "Google Drive", path: "Applications/Google Drive.app", bundleID: "com.google.drivefs",
            team: "EQHXZ8M8AV",
            groups: ["EQHXZ8M8AV.group.com.google.drivefs"],
            files: [
                "Containers/com.google.drivefs.finderhelper.findersync",
                "Containers/com.google.drivefs.fpext", "Preferences/com.google.drivefs.settings.plist",
                "Group Containers/EQHXZ8M8AV.group.com.google.drivefs",
                "Application Scripts/EQHXZ8M8AV.group.com.google.drivefs",
            ],
            confidence: .medium),
        RealApp(
            name: "Slack", path: "Applications/Slack.app", bundleID: "com.tinyspeck.slackmacgap",
            team: "BQR82RBBHL",
            files: [
                "Application Support/Slack", "Caches/com.tinyspeck.slackmacgap",
                "Caches/com.tinyspeck.slackmacgap.ShipIt", "Containers/com.tinyspeck.slackmacgap",
                "Group Containers/BQR82RBBHL.com.tinyspeck.slackmacgap", "Group Containers/BQR82RBBHL.slack",
                "HTTPStorages/com.tinyspeck.slackmacgap",
                "HTTPStorages/com.tinyspeck.slackmacgap.binarycookies",
                "Preferences/com.tinyspeck.slackmacgap.plist", "Logs/Slack",
                "Preferences/ByHost/com.tinyspeck.slackmacgap.ShipIt.F7AA4825-2366-5C1F-A3A2-7EA98888C66E.plist",
            ]),
        RealApp(
            name: "Zoom", path: "Applications/zoom.us.app", bundleID: "us.zoom.xos",
            info: ["CFBundleName": "zoom.us", "CFBundleDisplayName": "zoom.us"], team: "BJ4HAAB9B3",
            groups: ["BJ4HAAB9B3.ZoomClient3rd"],
            files: [
                "Application Support/zoom.us", "Application Support/ZoomUpdater", "Caches/us.zoom.xos",
                "Logs/zoom.us", "Logs/zoomusinstall.log", "Preferences/us.zoom.xos.plist",
                "Preferences/ZoomChat.plist", "Preferences/us.zoom.airhost.plist",
                "Preferences/us.zoom.caphost.plist", "Preferences/us.zoom.updater.config.plist",
                "Group Containers/BJ4HAAB9B3.ZoomClient3rd", "HTTPStorages/us.zoom.xos",
                "/Application Support/zoom.us",
                "/PrivilegedHelperTools/us.zoom.ZoomDaemon", "/Logs/zoom.us",
            ]),
        RealApp(
            name: "Word", path: "Applications/Microsoft Word.app", bundleID: "com.microsoft.Word",
            team: "UBF8T346G9",
            groups: ["UBF8T346G9.Office", "UBF8T346G9.ms", "UBF8T346G9.com.microsoft.oneauth"],
            parts: [
                "SharedSupport/Microsoft Error Reporting.app": "com.microsoft.errorreporting",
                "SharedSupport/Open XML for Charts.app": "com.microsoft.openxml.chart.app",
                "XPCServices/NetLibWatson.xpc": "com.microsoft.netlib.shipassertprocess",
            ],
            files: [
                "Containers/com.microsoft.Word", "Containers/com.microsoft.errorreporting",
                "Containers/com.microsoft.netlib.shipassertprocess",
                "Containers/com.microsoft.openxml.chart.app", "Group Containers/UBF8T346G9.Office",
                "Group Containers/UBF8T346G9.ms", "Group Containers/UBF8T346G9.OfficeOsfWebHost",
                "Group Containers/UBF8T346G9.com.microsoft.oneauth", "Application Support/Microsoft",
                "Application Support/Microsoft Office", "Preferences/com.microsoft.office.plist",
                "Preferences/com.microsoft.shared.plist", "Preferences/com.microsoft.autoupdate2.plist",
                "Preferences/com.microsoft.autoupdate.fba.plist", "Caches/com.microsoft.autoupdate2",
                "/Application Support/Microsoft", "/Preferences/com.microsoft.office.licensingV2.plist",
                "/PrivilegedHelperTools/com.microsoft.autoupdate.helper",
                "/PrivilegedHelperTools/com.microsoft.office.licensingV2.helper", "/Logs/Microsoft",
            ],
            confidence: .medium),
        RealApp(
            name: "Visual Studio Code", path: "Applications/Visual Studio Code.app",
            bundleID: "com.microsoft.VSCode",
            info: ["CFBundleName": "Code", "CFBundleExecutable": "Electron"], team: "UBF8T346G9",
            files: [
                "Application Support/Code", "Caches/com.microsoft.VSCode",
                "Caches/com.microsoft.VSCode.ShipIt", "HTTPStorages/com.microsoft.VSCode",
                "Preferences/com.microsoft.VSCode.plist", "Application Support/com.microsoft.VSCode.ShipIt",
            ],
            confidence: .medium),
        RealApp(
            name: "Photoshop", path: "Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app",
            bundleID: "com.adobe.Photoshop", info: ["CFBundleName": "Photoshop"], team: "JQ525L2MZD",
            files: [
                "Application Support/Adobe", "Application Support/com.adobe.dunamis", "Caches/Adobe",
                "Caches/com.adobe.Photoshop", "Preferences/Adobe Photoshop 2025 Paths",
                "Preferences/com.adobe.Photoshop.plist", "Preferences/com.Adobe.CSXS.12.plist",
                "Preferences/com.adobe.acc.AdobeCreativeCloud.plist", "Logs/Adobe", "Logs/CreativeCloud",
                "Logs/CSXS", "Group Containers/Adobe-Hub-App", "Group Containers/JQ525L2MZD.com.adobe.scc",
                "/Application Support/Adobe", "/Preferences/com.adobe.PDFAdminSettings.plist",
                "/PrivilegedHelperTools/com.adobe.acc.installer.v2", "/Logs/Adobe", "Application Support/CEF",
            ]),
        RealApp(
            name: "Intellij", path: "Applications/IntelliJ IDEA.app", bundleID: "com.jetbrains.intellij",
            info: ["CFBundleName": "IntelliJ IDEA", "CFBundleExecutable": "idea"], team: "2ZEFAR8TH3",
            files: [
                "Application Support/JetBrains", "Caches/JetBrains", "Logs/JetBrains",
                "Preferences/com.jetbrains.intellij.plist", "Preferences/com.jetbrains.toolbox.plist",
                "Preferences/com.apple.java.util.prefs.plist",
                "Saved Application State/com.jetbrains.intellij.savedState",
                "Preferences/jetbrains.jetprofile.asset.plist",
            ]),
        RealApp(
            name: "Android Studio", path: "Applications/Android Studio.app",
            bundleID: "com.google.android.studio",
            info: ["CFBundleName": "Android Studio", "CFBundleExecutable": "studio"], team: "EQHXZ8M8AV",
            files: [
                "Preferences/com.google.android.studio.plist", "Preferences/com.android.Emulator.plist",
                "Caches/com.google.android.studio", "Logs/Google",
                "Saved Application State/com.google.android.studio.savedState",
            ],
            confidence: .medium),
        RealApp(
            name: "1Password", path: "Applications/1Password.app", bundleID: "com.1password.1password",
            team: "2BUA8C4S2C",
            groups: ["2BUA8C4S2C.com.1password"],
            parts: [
                "Library/LoginItems/1Password Launcher.app": "com.1password.1password-launcher",
                "Library/LoginItems/1Password Browser Helper.app": "com.1password.browser-helper",
            ],
            files: [
                "Application Support/1Password", "Group Containers/2BUA8C4S2C.com.1password",
                "Group Containers/2BUA8C4S2C.com.agilebits", "Containers/com.1password.browser-helper",
                "Preferences/com.1password.1password.plist", "Caches/com.1password.1password.ShipIt",
                "Application Scripts/2BUA8C4S2C.com.1password",
                "Containers/com.1password.1password-launcher",
            ]),
        RealApp(
            name: "Setapp", path: "Applications/Setapp.app", bundleID: "com.setapp.DesktopClient",
            team: "MEHY5QF425",
            files: [
                "Application Support/Setapp", "Caches/com.setapp.DesktopClient", "Logs/Setapp",
                "Group Containers/MEHY5QF425.com.setapp.DesktopClient",
                "Preferences/com.setapp.DesktopClient.plist",
                "Preferences/com.setapp.DesktopClient.SetappAgent.plist",
                "Caches/com.setapp.DesktopClient.SetappUpdater",
            ],
            // The other apps of Setapp need it.
            confidence: nil),
        RealApp(
            name: "Cleanshotx", path: "Applications/Setapp/CleanShot X.app",
            bundleID: "pl.maketheweb.cleanshotx-setapp", team: "85A9C2M5V4",
            files: [
                "Application Support/CleanShot", "Preferences/pl.maketheweb.cleanshotx-setapp.plist",
                "Application Support/pl.maketheweb.cleanshotx", "Caches/pl.maketheweb.cleanshotx-setapp",
            ]),
        RealApp(
            name: "Steam", path: "Applications/Steam.app", bundleID: "com.valvesoftware.steam",
            info: ["CFBundleName": "Steam", "CFBundleExecutable": "steam_osx"], team: "MXGJJ98X76",
            files: [
                "Application Support/Steam", "Preferences/com.valvesoftware.steam.plist",
                "Preferences/com.valvesoftware.steam.helper.plist",
                "Saved Application State/com.valvesoftware.steam.savedState",
                "Preferences/unity.Team Cherry.Hollow Knight.plist",
                "LaunchAgents/com.valvesoftware.steamclean.plist",
                "Caches/com.valvesoftware.steam",
            ]),
        RealApp(
            name: "Docker", path: "Applications/Docker.app", bundleID: "com.docker.docker",
            info: ["CFBundleName": "Docker", "CFBundleDisplayName": "Docker Desktop"], team: "9BNSXJN65R",
            groups: ["group.com.docker"],
            parts: ["MacOS/Docker Desktop.app": "com.electron.dockerdesktop"],
            files: [
                "Containers/com.docker.docker", "Group Containers/group.com.docker",
                "Application Support/Docker Desktop", "Application Support/com.docker.install",
                "Caches/com.docker.docker", "Logs/Docker Desktop", "Preferences/com.docker.docker.plist",
                "Preferences/com.electron.docker-frontend.plist",
                "Preferences/com.electron.dockerdesktop.plist",
                "Saved Application State/com.electron.docker-frontend.savedState",
                "HTTPStorages/com.docker.docker", "/PrivilegedHelperTools/com.docker.vmnetd",
                "/PrivilegedHelperTools/com.docker.socket", "Caches/docker-secrets-engine",
            ]),
        RealApp(
            name: "Spotify", path: "Applications/Spotify.app", bundleID: "com.spotify.client",
            team: "2FNC3A47ZF",
            files: [
                "Application Support/Spotify", "Caches/com.spotify.client", "HTTPStorages/com.spotify.client",
                "Preferences/com.spotify.client.plist", "Preferences/com.spotify.client.helper.plist",
                "Saved Application State/com.spotify.client.savedState", "WebKit/com.spotify.client",
            ]),
        RealApp(
            name: "Raycast", path: "Applications/Raycast.app", bundleID: "com.raycast.macos",
            team: "SY64MV22J9",
            files: [
                "Application Support/com.raycast.macos", "Application Support/com.raycast.shared",
                "Caches/com.raycast.macos", "Preferences/com.raycast.macos.plist",
                "HTTPStorages/com.raycast.macos", "Containers/com.raycast.macos.RaycastAppIntents",
            ]),
        RealApp(
            name: "Obsidian", path: "Applications/Obsidian.app", bundleID: "md.obsidian", team: "6JSW4SJWN9",
            files: [
                "Application Support/obsidian", "Caches/md.obsidian", "Caches/md.obsidian.ShipIt",
                "Preferences/md.obsidian.plist", "Saved Application State/md.obsidian.savedState",
                "Logs/obsidian",
            ]),
        RealApp(
            name: "WhatsApp", path: "Applications/WhatsApp.app", bundleID: "net.whatsapp.WhatsApp",
            team: "57T9237FN3",
            groups: ["group.net.whatsapp.WhatsApp.shared", "group.net.whatsapp.family"],
            parts: ["PlugIns/ServiceExtension.appex": "net.whatsapp.WhatsApp.ServiceExtension"],
            files: [
                "Containers/net.whatsapp.WhatsApp", "Containers/net.whatsapp.WhatsApp.ServiceExtension",
                "Group Containers/group.net.whatsapp.WhatsApp.shared",
                "Group Containers/group.net.whatsapp.family",
                "Group Containers/group.net.whatsapp.WhatsApp.private",
                "Application Scripts/net.whatsapp.WhatsApp", "Application Support/WhatsApp",
                "Preferences/desktop.WhatsApp.plist",
            ]),
        RealApp(
            name: "Notion", path: "Applications/Notion.app", bundleID: "notion.id",
            team: "LBQJ96FQ8D",
            files: [
                "Application Support/Notion", "Caches/notion.id", "Caches/notion.id.ShipIt",
                "Preferences/notion.id.plist", "Preferences/notion.id.helper.plist",
                "Saved Application State/notion.id.savedState", "HTTPStorages/notion.id", "Logs/Notion",
                "Preferences/ByHost/notion.id.ShipIt.F7AA4825-2366-5C1F-A3A2-7EA98888C66E.plist",
            ],
            confidence: .low),
        RealApp(
            name: "Arc", path: "Applications/Arc.app", bundleID: "company.thebrowser.Browser",
            team: "S6N382Y83G",
            files: [
                "Application Support/Arc", "Caches/Arc", "Caches/company.thebrowser.Browser",
                "Application Support/company.thebrowser.Browser",
                "Caches/company.thebrowser.Browser.ShipIt", "HTTPStorages/company.thebrowser.Browser",
                "Preferences/company.thebrowser.Browser.plist", "WebKit/company.thebrowser.Browser",
                "Containers/company.thebrowser.Browser.IntentExtension",
            ]),
        RealApp(
            name: "Telegram", path: "Applications/Telegram.app", bundleID: "ru.keepcoder.Telegram",
            team: "6N38VWS5BX",
            groups: ["6N38VWS5BX.ru.keepcoder.Telegram"],
            files: [
                "Containers/ru.keepcoder.Telegram", "Containers/ru.keepcoder.Telegram.TelegramShare",
                "Group Containers/6N38VWS5BX.ru.keepcoder.Telegram",
                "Application Scripts/6N38VWS5BX.ru.keepcoder.Telegram", "Caches/ru.keepcoder.Telegram",
            ]),
        RealApp(
            name: "Logi Options+", path: "Applications/logioptionsplus.app",
            bundleID: "com.logi.optionsplus",
            info: ["CFBundleName": "Logi Options+"], team: "QED4VVPZWA",
            files: [
                "Application Support/LogiOptionsPlus", "Application Support/com.logi.optionsplus.updater",
                "Preferences/com.logi.optionsplus.plist", "Preferences/com.logi.cp-dev-mgr.plist",
                "Logs/LogiOptionsPlus", "/Application Support/Logitech.localized",
                "/Application Support/Logi", "/PrivilegedHelperTools/com.logi.optionsplus.updater",
            ],
            companions: [
                "Library/Application Support/Logitech.localized/LogiOptionsPlus/agent.app": "com.logi.cp-dev-mgr"
            ]),
        RealApp(
            name: "Firefox", path: "Applications/Firefox.app", bundleID: "org.mozilla.firefox",
            team: "43AQ936H96",
            files: [
                "Application Support/Firefox", "Application Support/Mozilla", "Caches/Firefox",
                "Caches/Mozilla", "Preferences/org.mozilla.firefox.plist",
                "Preferences/org.mozilla.crashreporter.plist", "/Application Support/Mozilla",
                "Saved Application State/org.mozilla.firefox.savedState",
            ]),
        RealApp(
            name: "Dropbox", path: "Applications/Dropbox.app", bundleID: "com.getdropbox.dropbox",
            team: "G7HH3F8CAK",
            groups: ["G7HH3F8CAK.com.getdropbox.dropbox.sync"],
            files: [
                "Application Support/Dropbox", "Containers/com.getdropbox.dropbox.garcon",
                "Containers/com.dropbox.alternatenotificationservice", "Dropbox",
                "Group Containers/G7HH3F8CAK.com.getdropbox.dropbox.sync",
                "Group Containers/com.dropbox.client.crashpad",
                "Preferences/com.dropbox.DropboxMacUpdate.plist",
                "Preferences/com.dropbox.DropboxMonitor.plist", "Caches/com.dropbox.DropboxMacUpdate",
                "Caches/com.getdropbox.dropbox", "Application Support/DropboxElectron",
                "/DropboxHelperTools", "Logs/Dropbox",
            ]),
        RealApp(
            name: "Discord", path: "Applications/Discord.app", bundleID: "com.hnc.Discord",
            team: "53Q6R32WPB",
            files: [
                "Application Support/discord", "Caches/com.hnc.Discord", "Caches/com.hnc.Discord.ShipIt",
                "Preferences/com.hnc.Discord.plist", "Preferences/com.hnc.Discord.helper.plist",
                "Saved Application State/com.hnc.Discord.savedState",
            ]),
        RealApp(
            name: "Cursor", path: "Applications/Cursor.app", bundleID: "com.todesktop.230313mzl4w4u92",
            team: "VDXQ22DGB9",
            files: [
                "Application Support/Cursor", "Caches/com.todesktop.230313mzl4w4u92",
                "Caches/com.todesktop.230313mzl4w4u92.ShipIt", "Caches/cursor-updater",
                "Preferences/com.todesktop.230313mzl4w4u92.plist", "Application Support/Caches",
            ]),
        RealApp(
            name: "Signal", path: "Applications/Signal.app", bundleID: "org.whispersystems.signal-desktop",
            team: "U68MSDN6DR",
            files: [
                "Application Support/Signal", "Caches/org.whispersystems.signal-desktop",
                "Caches/signal-desktop-updater", "Preferences/org.whispersystems.signal-desktop.plist",
                "Logs/Signal",
            ]),
        RealApp(
            name: "iTerm2", path: "Applications/iTerm.app", bundleID: "com.googlecode.iterm2",
            info: ["CFBundleName": "iTerm2"], team: "H7V7XYVQ7D",
            files: [
                "Application Support/iTerm2", "Application Support/iTerm", "Caches/com.googlecode.iterm2",
                "Preferences/com.googlecode.iterm2.plist", "Preferences/com.googlecode.iterm2.private.plist",
                "Saved Application State/com.googlecode.iterm2.savedState",
            ]),
        RealApp(
            name: "VLC", path: "Applications/VLC.app", bundleID: "org.videolan.vlc",
            team: "75GAHG3SZQ",
            files: [
                "Application Support/org.videolan.vlc", "Caches/org.videolan.vlc",
                "Preferences/org.videolan.vlc.plist",
            ]),
        RealApp(
            name: "Bear", path: "Applications/Bear.app", bundleID: "net.shinyfrog.bear",
            team: "9K33E3U3T4", groups: ["9K33E3U3T4.net.shinyfrog.bear"],
            files: [
                "Containers/net.shinyfrog.bear", "Group Containers/9K33E3U3T4.net.shinyfrog.bear",
                "Containers/net.shinyfrog.bear.BearShareExtension",
            ]),
        RealApp(
            name: "Overcast", path: "Applications/Overcast.app/Wrapper/OvercastApp.app",
            bundleID: "fm.overcast.overcast",
            info: ["CFBundleDisplayName": "Overcast"], team: "TX7L5LWRL9",
            groups: ["group.fm.overcast", "group.overcast.widgets"],
            parts: ["PlugIns/Widget.appex": "fm.overcast.overcast.widget"],
            files: [
                "Group Containers/group.fm.overcast", "Group Containers/group.overcast.widgets",
            ],
            phoneContainers: [
                "7E0C2B7A-9D57-4A05-9D1C-0E1B7A0B1D11": "fm.overcast.overcast",
                "1B0C2B7A-9D57-4A05-9D1C-0E1B7A0B1D22": "fm.overcast.overcast.widget",
            ]),
        RealApp(
            name: "Blender", path: "Volumes/External/Applications/Blender.app",
            bundleID: "org.blenderfoundation.blender", team: "68UA947AUU",
            files: [
                "Application Support/Blender", "Caches/Blender",
                "Preferences/org.blenderfoundation.blender.plist",
                "Saved Application State/org.blenderfoundation.blender.savedState",
            ]),
        RealApp(
            name: "Postgres2", path: "Applications/Postgres.app", bundleID: "com.postgresapp.Postgres2",
            team: "9KP5R5F6QM",
            files: ["Application Support/Postgres", "Preferences/com.postgresapp.Postgres2.plist"]),
    ]
}
