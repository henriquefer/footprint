import Foundation
import XCTest

@testable import FootprintCore

final class LeftoverIdentifierTests: XCTestCase {
    func testReadsIdentifiers() throws {
        for name in [
            "com.example.app", "org.example.App-Name", "md.obsidian", "com.example", "uk.co.example.app",
            "com.example.Photo Tool", "abc.def.ghi", "com.7zip.app",
        ] { XCTAssertNotNil(LeftoverIdentifier(name), name) }
    }

    func testRejectsOrdinaryNames() {
        for name in [
            "Example", "zoom.us", "abnerworks.Typora", "node-v18.2.0", "Python 3.11.2", "a..b", ".com.example",
            "com.", "1.2.3", "v1.2.3", "unity.Some Company.Some Game", "",
        ] { XCTAssertNil(LeftoverIdentifier(name), name) }
    }

    func testStrictModeNeedsATopLevelDomain() {
        for name in ["com.example.app", "ws.agile.tool", "io.cache", "jp.co.example.app"] {
            XCTAssertNotNil(LeftoverIdentifier(name, isStrict: true), name)
        }
        for name in ["Example.v2.data", "abc.def.ghi", "v2.1.data", "my.folder", "Example.app.backup"] {
            XCTAssertNil(LeftoverIdentifier(name, isStrict: true), name)
        }
    }

    func testRemovesTeamsGroupsAndHelperSuffixes() throws {
        let expected: [(name: String, text: String, team: String?, isShared: Bool)] = [
            ("group.com.example.app", "com.example.app", nil, true),
            ("AB12CD34EF.com.example.app", "com.example.app", "AB12CD34EF", true),
            ("AB12CD34EF.group.com.example.app", "com.example.app", "AB12CD34EF", true),
            ("com.example.App.ShipIt", "com.example.App", nil, false),
            ("com.example.App.helper", "com.example.App", nil, false),
            ("com.example.App.Helper.Renderer", "com.example.App", nil, false),
            ("com.example.helper", "com.example", nil, false),
            ("maccatalyst.com.example.app", "com.example.app", nil, true),
        ]
        for item in expected {
            let identifier = try XCTUnwrap(LeftoverIdentifier(item.name), item.name)
            XCTAssertEqual(identifier.text, item.text, item.name)
            XCTAssertEqual(identifier.team, item.team, item.name)
            XCTAssertEqual(identifier.isShared, item.isShared, item.name)
        }
    }

    func testFindsTheVendor() throws {
        let expected = [
            "com.example.app": "com.example", "com.example": "com.example",
            "com.github.someone.app": "com.github.someone", "io.github.someone.app": "io.github.someone",
            "com.googlecode.tool": "com.googlecode.tool", "com.sindresorhus.App": "com.sindresorhus",
            "jp.co.example.app": "jp.co.example", "com.co.example.app": "com.co",
        ]
        for (name, vendor) in expected {
            XCTAssertEqual(try XCTUnwrap(LeftoverIdentifier(name)).vendor, vendor, name)
        }
    }

    func testExtendsOnlyAtABoundary() {
        XCTAssertTrue(LeftoverIdentifier.extends("com.example.app", "com.example.app"))
        XCTAssertTrue(LeftoverIdentifier.extends("com.example.app.part", "com.example.app"))
        XCTAssertTrue(LeftoverIdentifier.extends("com.example.app-beta", "com.example.app"))
        XCTAssertFalse(LeftoverIdentifier.extends("com.example.application", "com.example.app"))
        XCTAssertFalse(LeftoverIdentifier.extends("com.example", "com.example.app"))
    }

    func testMakesReadableNames() throws {
        let expected = [
            "com.example.PhotoTool": "PhotoTool", "com.example.photo-tool": "Photo Tool",
            "com.example.client": "Example", "com.charlie.Downie-4": "Downie 4", "md.obsidian": "Obsidian",
            "com.example.android.studio": "Android Studio", "com.example.tool.4": "Tool",
            "com.github.someone": "Someone", "com.example.mac.Viewer": "Viewer",
        ]
        for (name, readable) in expected {
            XCTAssertEqual(try XCTUnwrap(LeftoverIdentifier(name)).readableName, readable, name)
        }
    }

    func testKnowsThePopularNameOfAnApp() throws {
        let expected = [
            "com.tinyspeck.slackmacgap": "Slack", "us.zoom.xos": "Zoom", "notion.id.helper": "Notion",
            "company.thebrowser.Browser": "Arc", "com.todesktop.230313mzl4w4u92": "Cursor",
            "com.setapp.DesktopClient": "Setapp", "com.microsoft.VSCode": "Visual Studio Code",
        ]
        for (name, readable) in expected {
            XCTAssertEqual(try XCTUnwrap(LeftoverIdentifier(name)).readableName, readable, name)
        }
        // Only the complete identifier counts, not one that starts with the same letters.
        XCTAssertEqual(try XCTUnwrap(LeftoverIdentifier("us.zoomer.Tool")).readableName, "Tool")
    }

    func testNameOfAnAppIsNotAWordForAPartOfIt() throws {
        let expected = [
            "com.example.updater.config": "Example", "com.brave.Browser": "Brave",
            "com.googlecode.tool.private": "Tool",
        ]
        for (name, readable) in expected {
            XCTAssertEqual(try XCTUnwrap(LeftoverIdentifier(name)).readableName, readable, name)
        }
    }

    func testNameIsNeverBlank() throws {
        for name in ["com.example.-", "com.example. ", "com.example._._", "com.-.app"] {
            let readable = try XCTUnwrap(LeftoverIdentifier(name)).readableName
            XCTAssertTrue(readable.contains(where: \.isLetter), "\(name.debugDescription): \(readable)")
        }
    }

    func testRecognisesIdentifiersThatDoNotStartWithADomain() throws {
        for name in ["Viewer.settings.v2", "jetbrains.jetprofile.asset", "group.overcast.shared.data"] {
            XCTAssertTrue(try XCTUnwrap(LeftoverIdentifier(name)).isUnusual, name)
        }
        for name in ["com.example.app", "ru.keepcoder.Telegram", "xy.example.app", "pro.example.app"] {
            XCTAssertFalse(try XCTUnwrap(LeftoverIdentifier(name)).isUnusual, name)
        }
    }

    func testComparesNamesWithoutVersionAndPunctuation() {
        XCTAssertEqual(NameKey.variants(of: "Photo-Tool 2024"), ["phototool2024", "phototool"])
        XCTAssertEqual(NameKey.variants(of: "Ação"), ["ação"])
        XCTAssertEqual(NameKey.variants(of: "X 2"), ["x2"])
        XCTAssertEqual(NameKey.variants(of: "…"), [])
    }
}
