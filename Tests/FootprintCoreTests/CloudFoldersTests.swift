import Foundation
import XCTest

@testable import FootprintCore

final class CloudFoldersTests: XCTestCase {
    private let documents = "Library/Mobile Documents"
    private let storage = "Library/CloudStorage"

    func testFindsICloudAndOtherServices() throws {
        let home = try TemporaryFolder()
        try home.folder("\(documents)/com~apple~CloudDocs")
        try home.file("\(documents)/iCloud~com~example~Editor/Documents/a.txt")
        try home.file("\(documents)/com~apple~Pages/Documents/b.txt")
        try home.folder("\(storage)/OneDrive-Personal")
        try home.folder("\(storage)/GoogleDrive-me@example.com")
        try home.folder("\(storage)/Dropbox")

        let found = CloudFolders.discover(home: home.path + "/")

        XCTAssertEqual(
            found.map(\.name),
            [
                "iCloud Drive", "Editor", "Pages", "Dropbox", "Google Drive (me@example.com)",
                "OneDrive (Personal)",
            ])
        XCTAssertEqual(
            found.map(\.service),
            [.iCloudDrive, .iCloudApp, .iCloudApp, .thirdParty, .thirdParty, .thirdParty])
        XCTAssertEqual(found[0].path, "\(home.path)/\(documents)/com~apple~CloudDocs")
    }

    func testSkipsEmptyHiddenLinkedAndDuplicateFolders() throws {
        let home = try TemporaryFolder()
        let outside = try TemporaryFolder()
        try outside.file("file")
        try home.folder("\(documents)/com~example~Empty")
        try home.file("\(documents)/com~example~OnlyFinder/.DS_Store")
        try home.file("\(documents)/.Trash/file")
        try home.file("\(documents)/loose-file")
        try home.folder("\(storage)/iCloudDrive-iCloudDrive")
        try home.folder("\(storage)/.hidden")
        for link in ["\(documents)/com~example~Link", "\(storage)/Dropbox"] {
            try FileManager.default.createSymbolicLink(
                atPath: "\(home.path)/\(link)", withDestinationPath: outside.path)
        }

        XCTAssertEqual(CloudFolders.discover(home: home.path), [])
    }

    func testAddsDesktopAndDocumentsOnlyWhenSynced() throws {
        let home = try TemporaryFolder()
        try home.folder("Desktop")
        try home.folder("Documents")

        let found = CloudFolders.discover(
            home: home.path, displayName: { $0 }, isSynced: { $0.hasSuffix("/Desktop") })

        XCTAssertEqual(
            found,
            [CloudFolder(name: "Desktop", path: home.path + "/Desktop", service: .iCloudDrive)])
    }

    func testFindsFoldersOfOtherServicesInTheHomeFolder() throws {
        let home = try TemporaryFolder()
        let outside = try TemporaryFolder()
        try home.folder("Nextcloud")
        try home.folder("Dropbox")
        try home.folder("Movies")
        try home.file(".dropbox/info.json")
        let info = """
            {"personal": {"path": "\(home.path)/Dropbox", "host": 1}, "business": {"path": "\(outside.path)"}}
            """
        try Data(info.utf8).write(to: URL(fileURLWithPath: home.path + "/.dropbox/info.json"))

        let found = CloudFolders.discover(home: home.path)
        XCTAssertEqual(
            Set(found.map(\.path)), [home.path + "/Nextcloud", home.path + "/Dropbox", outside.path])
        XCTAssertEqual(
            Set(CloudFolders.dropboxFolders(home: home.path)), [home.path + "/Dropbox", outside.path])
    }

    func testNames() {
        XCTAssertEqual(
            CloudFolders.appName(fileName: "com~apple~Pages", displayName: "Pages — Documents"),
            "Pages — Documents")
        XCTAssertEqual(
            CloudFolders.appName(fileName: "com~apple~Pages", displayName: "com~apple~Pages"), "Pages")
        XCTAssertEqual(CloudFolders.providerName("ProtonDrive-x"), "Proton Drive (x)")
        XCTAssertEqual(CloudFolders.providerName("Box-Box"), "Box")
    }

    func testMissingHomeGivesNothing() {
        XCTAssertEqual(CloudFolders.discover(home: "/no/such/home"), [])
    }
}
