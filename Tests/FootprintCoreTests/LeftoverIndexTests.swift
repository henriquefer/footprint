import Foundation
import XCTest

@testable import FootprintCore

final class LeftoverIndexTests: XCTestCase {
    private func isInUse(_ name: String, _ index: InstalledAppIndex, line: UInt = #line) throws -> Bool {
        index.isInUse(try XCTUnwrap(LeftoverIdentifier(name), name, line: line))
    }

    private func app(
        _ bundleID: String, names: Set<String> = [], team: String? = nil, groups: Set<String> = [],
        parts: Set<String> = []
    ) -> InstalledApp {
        InstalledApp(
            bundleID: bundleID, names: names, path: "/Applications/\(bundleID).app", teamID: team,
            appGroups: groups, embeddedIDs: parts)
    }

    func testIdentifierOfAnInstalledAppIsInUse() throws {
        let index = InstalledAppIndex(apps: [app("com.Example.App")])
        for name in [
            "com.example.app", "COM.EXAMPLE.APP", "com.example.app.ShipIt", "com.example.app.Widget",
            "com.example.app-setapp", "com.example.appHelper", "group.com.example.app", "com.example",
        ] { XCTAssertTrue(try isInUse(name, index), name) }
        for name in ["com.example.application", "com.example.other", "com.examples.app"] {
            XCTAssertFalse(try isInUse(name, index), name)
        }
    }

    func testShorterIdentifierOfAnInstalledPartIsInUse() throws {
        let index = InstalledAppIndex(apps: [app("com.example.suite.editor", parts: ["net.other.service.login"])])
        XCTAssertTrue(try isInUse("com.example.suite", index))
        XCTAssertTrue(try isInUse("net.other.service", index))
        XCTAssertFalse(try isInUse("com.example.sui", index))
    }

    func testTeamAndSharedContainersAreInUse() throws {
        let index = InstalledAppIndex(apps: [
            app("com.example.app", team: "AB12CD34EF", groups: ["group.net.shared.data", "ZZ99YY88XX.suite"])
        ])
        XCTAssertTrue(try isInUse("AB12CD34EF.org.unknown.thing", index))
        XCTAssertTrue(try isInUse("group.net.shared.data", index))
        XCTAssertTrue(try isInUse("ZZ99YY88XX.org.unknown.thing", index) == false)
        XCTAssertTrue(index.isIdentifierOfApp("ZZ99YY88XX.suite"))
        XCTAssertFalse(try isInUse("QQ11QQ11QQ.org.unknown.thing", index))
    }

    func testAsksMacOSAboutTheIdentifierAndItsOwner() throws {
        let index = InstalledAppIndex(apps: [app("com.example.app")]) { $0 == "org.elsewhere.Tool" }
        XCTAssertTrue(try isInUse("org.elsewhere.Tool", index))
        XCTAssertTrue(try isInUse("org.elsewhere.Tool.Extension", index))
        XCTAssertFalse(try isInUse("org.elsewhere.Other", index))
    }

    func testRelationToInstalledApps() throws {
        let index = InstalledAppIndex(apps: [
            app("com.example.Viewer", names: ["Viewer"]), app("com.github.someone.tool"),
            app("com.getfiles.Files", names: ["FileBox"]), app("com.apple.Notes", names: ["Notes"]),
        ])
        let relation = { (name: String) in index.relation(to: try XCTUnwrap(LeftoverIdentifier(name))) }
        XCTAssertEqual(try relation("com.example.Editor"), .sameVendor)
        XCTAssertEqual(try relation("org.different.Viewer"), .sameName)
        XCTAssertEqual(try relation("com.filebox.sync"), .sameName)
        // An older version of `Files Pro` can use such an identifier.
        XCTAssertEqual(try relation("com.electron.filebox-desktop"), .sameName)
        XCTAssertEqual(try relation("com.different.FileBoxPro"), .sameName)
        XCTAssertEqual(try relation("com.github.other.app"), .none)
        XCTAssertEqual(try relation("com.different.Notes"), .none)
    }

    func testPartsThatAllAppsOfAVendorShareAreInUse() throws {
        let index = InstalledAppIndex(apps: [app("com.vendor.Writer"), app("com.adobe.Reader")])
        for name in [
            "com.vendor.office", "com.vendor.shared.data", "com.vendor.VendorUpdater", "com.adobe.Photoshop",
        ] {
            XCTAssertTrue(try isInUse(name, index), name)
        }
        XCTAssertFalse(try isInUse("com.vendor.Vendor", index))
    }

    func testIdentifiersNamedAfterAnInstalledAppAreInUse() throws {
        let index = InstalledAppIndex(apps: [
            app("com.getdropbox.dropbox", names: ["Dropbox"]), app("us.zoom.xos", names: ["zoom.us"]),
            app("com.google.Chrome", names: ["Google Chrome"]),
        ])
        for name in ["com.dropbox.DropboxMonitor", "us.zoom.airhost", "com.dropbox.client.crashpad"] {
            XCTAssertTrue(try isInUse(name, index), name)
        }
        // The developer has other apps, so this one can be gone.
        XCTAssertFalse(try isInUse("com.google.android.studio", index))
    }

    func testUnusualIdentifierThatStartsWithTheNameOfAnAppIsInUse() throws {
        let index = InstalledAppIndex(apps: [
            app("com.example.Viewer", names: ["Viewer"]), app("com.jetbrains.goland", names: ["GoLand"]),
        ])
        for name in ["Viewer.settings.v2", "jetbrains.jetprofile.asset"] {
            XCTAssertTrue(try isInUse(name, index), name)
        }
        XCTAssertFalse(try isInUse("Other.settings.v2", index))
    }

    func testFolderThatContinuesAnUnusualIdentifierIsInUse() {
        let index = InstalledAppIndex(apps: [app("company.browser.Browser")]) { $0 == "company.other.App" }
        XCTAssertTrue(index.isIdentifierOfApp("company.browser.Browser.ShipIt"))
        XCTAssertTrue(index.isIdentifierOfApp("company.other.App.ShipIt"))
        XCTAssertFalse(index.isIdentifierOfApp("company.browser.Browsers"))
        XCTAssertFalse(index.isIdentifierOfApp("Browser"))
    }

    func testNamesOfInstalledAppsAreInUse() {
        let index = InstalledAppIndex(apps: [
            app("com.google.Chrome", names: ["Google Chrome"]),
            app("com.vendor.photo-tool", names: ["Photo Tool 3"]),
            app("com.brave.Browser", names: ["Brave Browser"]), app("com.microsoft.VSCode", names: ["Code"]),
        ])
        for name in [
            "Google", "chrome", "PhotoTool", "Photo Tool 2", "phototool-updater", "BraveSoftware", "Code",
            "Browser", "Google Chrome Beta",
        ] { XCTAssertTrue(index.isNameInUse(name), name) }
        for name in ["Photoshop", "Bra", "Example", "Cod"] { XCTAssertFalse(index.isNameInUse(name), name) }
    }

    func testAppleNamesMustMatchCompletely() {
        let index = InstalledAppIndex(apps: [app("com.apple.Music", names: ["Music"])])
        XCTAssertTrue(index.isNameInUse("Music"))
        XCTAssertFalse(index.isNameInUse("MusicBrainz"))
    }
}
