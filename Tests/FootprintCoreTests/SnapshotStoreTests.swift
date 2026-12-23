import Foundation
import XCTest

@testable import FootprintCore

private let updateName = "com.apple.os.update-C504F81773F7A187617F0EB9D360502DFCCF5E5D36F4E346E233F63C9"
private let localName = "com.apple.TimeMachine.2026-12-23-101944.local"
private let otherID = "0A1B2C3D-0000-4000-8000-000000000001"

private func snapshotPlist(_ entries: [(name: String, uuid: String, purgeable: Bool)]) -> Data {
    let items = entries.map { entry in
        """
        <dict>
            <key>LimitingContainerShrink</key><true/>
            <key>Purgeable</key><\(entry.purgeable)/>
            <key>SnapshotName</key><string>\(entry.name)</string>
            <key>SnapshotUUID</key><string>\(entry.uuid)</string>
            <key>SnapshotXID</key><integer>3438</integer>
        </dict>
        """
    }
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Snapshots</key><array>\(items.joined())</array></dict></plist>
        """
    return Data(plist.utf8)
}

/// Records the commands and answers them without running anything.
private actor FakeSystem {
    var commands: [[String]] = []
    var listing: Data
    var listStatus: Int32 = 0
    var deleteStatus: Int32 = 0

    init(listing: Data = snapshotPlist([]), listStatus: Int32 = 0, deleteStatus: Int32 = 0) {
        self.listing = listing
        self.listStatus = listStatus
        self.deleteStatus = deleteStatus
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        commands.append([executable] + arguments)
        if arguments.contains("listSnapshots") {
            return CommandResult(status: listStatus, output: listing, errorOutput: "")
        }
        return CommandResult(status: deleteStatus, output: Data(), errorOutput: "Not permitted\nmore")
    }
}

final class SnapshotStoreTests: XCTestCase {
    private func snapshot(_ name: String, id: String = otherID) -> LocalSnapshot {
        LocalSnapshot(id: id, name: name, origin: .other, date: nil, isPurgeable: true)
    }

    private func delete(_ snapshot: LocalSnapshot, on system: FakeSystem, mountPath: String = "/")
        async throws
    {
        try await SnapshotStore.delete(snapshot, mountPath: mountPath) { await system.run($0, $1) }
    }

    private func message(deleting snapshot: LocalSnapshot, on system: FakeSystem) async -> String? {
        do {
            try await delete(snapshot, on: system)
            return nil
        } catch {
            return (error as? SnapshotError)?.message ?? "unexpected \(error)"
        }
    }

    func testParsesOriginDateAndPurgeable() throws {
        let snapshots = SnapshotStore.parse(
            snapshotPlist([
                (updateName, "EDE9B203-26BF-472C-BA65-45D7342CC987", false),
                (localName, otherID, true),
                ("com.apple.TimeMachine.2026-12-01-080000.backup", "B", false),
                ("com.example.clone.1", "C", false),
            ]))
        XCTAssertEqual(snapshots.map(\.origin), [.systemUpdate, .timeMachine, .timeMachineBackup, .other])
        XCTAssertEqual(snapshots.map(\.isPurgeable), [false, true, false, false])
        XCTAssertEqual(snapshots[0].id, "EDE9B203-26BF-472C-BA65-45D7342CC987")
        XCTAssertNil(snapshots[0].date)

        let date = try XCTUnwrap(snapshots[1].date)
        let parts = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day], [2026, 12, 23])
        XCTAssertEqual([parts.hour, parts.minute, parts.second], [10, 19, 44])
    }

    func testParsesEmptyAndBadInput() {
        XCTAssertEqual(SnapshotStore.parse(snapshotPlist([])), [])
        XCTAssertEqual(SnapshotStore.parse(Data("is not a valid disk".utf8)), [])
    }

    func testDeletesATimeMachineSnapshotByDateAndChecksTheDataVolume() async throws {
        let system = FakeSystem()
        try await delete(snapshot(localName), on: system)
        let commands = await system.commands
        XCTAssertEqual(
            commands,
            [
                ["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-23-101944"],
                ["/usr/sbin/diskutil", "apfs", "listSnapshots", "-plist", "/System/Volumes/Data"],
            ])
    }

    func testReportsASnapshotThatIsStillThere() async {
        let system = FakeSystem(listing: snapshotPlist([(localName, otherID, true)]))
        let text = await message(deleting: snapshot(localName), on: system)
        XCTAssertEqual(text, "macOS did not delete the snapshot. Try again later.")
    }

    func testDoesNotReportSuccessWhenItCannotCheck() async {
        let system = FakeSystem(listStatus: 1)
        let text = await message(deleting: snapshot(localName), on: system)
        XCTAssertEqual(text, "Could not check that the snapshot was deleted.")
    }

    func testRefusesSystemSnapshotsAndBackupsWithoutRunningAnything() async {
        let refused = [
            updateName,
            "com.apple.bless.1234",
            "com.apple.TimeMachine.2026-12-23-101944.backup",
            "com.apple.TimeMachine./.local",
            "com.apple.TimeMachine.2026.local",
        ]
        for name in refused {
            let system = FakeSystem()
            let text = await message(deleting: snapshot(name), on: system)
            XCTAssertNotNil(text, name)
            let commands = await system.commands
            XCTAssertEqual(commands, [], name)
        }
    }

    func testDeletesAnotherSnapshotByIdentifier() async throws {
        let system = FakeSystem()
        try await delete(snapshot("com.example.clone"), on: system, mountPath: "/Volumes/Backup")
        let commands = await system.commands
        XCTAssertEqual(
            commands,
            [["/usr/sbin/diskutil", "apfs", "deleteSnapshot", "/Volumes/Backup", "-uuid", otherID]])
    }

    func testRefusesAnotherSnapshotWithoutIdentifier() async {
        let system = FakeSystem()
        let text = await message(deleting: snapshot("clone", id: "clone"), on: system)
        XCTAssertNotNil(text)
        let commands = await system.commands
        XCTAssertEqual(commands, [])
    }

    func testTurnsAFailedCommandIntoAShortMessage() async {
        let system = FakeSystem(deleteStatus: 1)
        let text = await message(deleting: snapshot("com.example.clone"), on: system)
        XCTAssertEqual(text, "Could not delete the snapshot. Not permitted")
    }
}
