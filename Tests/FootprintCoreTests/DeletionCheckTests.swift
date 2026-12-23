#if canImport(Darwin)
import Darwin
import Foundation
import XCTest

@testable import FootprintCore

final class DeletionCheckTests: XCTestCase {
    func testAcceptsAnOrdinaryFolder() throws {
        let folder = try TemporaryFolder()
        try folder.file("a/b/file.txt")
        try FileManager.default.createSymbolicLink(
            atPath: folder.path + "/link", withDestinationPath: "/System")
        XCTAssertNil(DeletionCheck.firstObstacle(in: folder.path))
        XCTAssertNil(DeletionCheck.firstObstacle(in: folder.path + "/missing"))
    }

    func testFindsALockedFile() throws {
        let folder = try TemporaryFolder()
        try folder.file("a/other.txt")
        let file = try folder.file("a/b/locked.txt")
        XCTAssertEqual(chflags(file, UInt32(UF_IMMUTABLE)), 0)
        defer { chflags(file, 0) }

        let obstacle = DeletionCheck.firstObstacle(in: folder.path)
        XCTAssertEqual(obstacle?.path, file)
        XCTAssertEqual(obstacle?.reason, .locked)
    }

    func testFindsAFolderOfAnotherUser() throws {
        try XCTSkipIf(getuid() == 0, "The administrator can write everywhere.")
        XCTAssertNotNil(DeletionCheck.firstObstacle(in: "/Library/Apple"))
        XCTAssertEqual(DeletionCheck.firstObstacle(in: "/private/var/log")?.reason, .notPermitted)
    }
}
#endif
