import Foundation

public struct SnapshotError: LocalizedError, Sendable {
    public let message: String

    public var errorDescription: String? { message }

    public init(message: String) {
        self.message = message
    }
}

/// The local APFS snapshots of a volume.
public enum SnapshotStore {
    typealias Runner = @Sendable (String, [String]) async throws -> CommandResult

    private static let diskutil = "/usr/sbin/diskutil"
    private static let tmutil = "/usr/bin/tmutil"
    private static let timeMachinePrefix = "com.apple.TimeMachine."
    private static let updatePrefix = "com.apple.os.update-"

    /// Reads `diskutil apfs listSnapshots -plist`.
    public static func parse(_ plist: Data) -> [LocalSnapshot] {
        (try? decode(plist)) ?? []
    }

    public static func list(mountPath: String) async -> [LocalSnapshot] {
        (try? await load(mountPath: mountPath, run: systemRunner)) ?? []
    }

    public static func delete(_ snapshot: LocalSnapshot, mountPath: String) async throws {
        try await delete(snapshot, mountPath: mountPath, run: systemRunner)
    }

    static func delete(_ snapshot: LocalSnapshot, mountPath: String, run: Runner) async throws {
        // The checks use the name, which says what the snapshot is. `origin` is only a label.
        if snapshot.name.hasPrefix(updatePrefix) || snapshot.origin == .systemUpdate {
            throw SnapshotError(message: "This snapshot belongs to a macOS update. macOS removes it itself.")
        }
        if snapshot.name.hasPrefix(timeMachinePrefix) {
            try await deleteTimeMachine(snapshot, mountPath: mountPath, run: run)
        } else if snapshot.name.hasPrefix("com.apple.") {
            throw SnapshotError(message: "This snapshot is part of macOS and cannot be deleted.")
        } else {
            try await deleteOther(snapshot, mountPath: mountPath, run: run)
        }
    }

    private static func deleteTimeMachine(
        _ snapshot: LocalSnapshot, mountPath: String, run: Runner
    ) async throws {
        // `tmutil` also accepts a disk and then deletes every snapshot of it. Pass only a full date.
        guard snapshot.name.hasSuffix(".local"), let date = dateText(in: snapshot.name) else {
            throw SnapshotError(message: "This is not a local snapshot. Manage this backup in Time Machine.")
        }
        try await perform(tmutil, ["deletelocalsnapshots", date], run: run)

        // `tmutil` can report success and keep the snapshot.
        let remaining: [LocalSnapshot]
        do {
            remaining = try await load(mountPath: mountPath, run: run)
        } catch {
            throw SnapshotError(message: "Could not check that the snapshot was deleted.")
        }
        if remaining.contains(where: { $0.name == snapshot.name }) {
            throw SnapshotError(message: "macOS did not delete the snapshot. Try again later.")
        }
    }

    private static func deleteOther(_ snapshot: LocalSnapshot, mountPath: String, run: Runner) async throws {
        guard UUID(uuidString: snapshot.id) != nil else {
            throw SnapshotError(message: "This snapshot has no identifier, so it cannot be deleted.")
        }
        let arguments = ["apfs", "deleteSnapshot", volumePath(mountPath), "-uuid", snapshot.id]
        try await perform(diskutil, arguments, run: run)
    }

    private static func perform(_ executable: String, _ arguments: [String], run: Runner) async throws {
        let result: CommandResult
        do {
            result = try await run(executable, arguments)
        } catch let error as CommandError {
            throw SnapshotError(message: error.localizedDescription)
        }
        guard result.status == 0 else {
            let text = result.errorOutput + "\n" + String(decoding: result.output, as: UTF8.self)
            let reason = text.split(whereSeparator: \.isNewline).first.map(String.init)
            throw SnapshotError(
                message: "Could not delete the snapshot. \(reason ?? "Error \(result.status).")")
        }
    }

    static func load(mountPath: String, run: Runner) async throws -> [LocalSnapshot] {
        let result = try await run(diskutil, ["apfs", "listSnapshots", "-plist", volumePath(mountPath)])
        guard result.status == 0 else { throw SnapshotError(message: "Could not list the snapshots.") }
        return try decode(result.output)
    }

    /// `/` is a sealed snapshot. The snapshots that hold space for the person are on the data volume.
    private static func volumePath(_ mountPath: String) -> String {
        mountPath == "/" ? PathTools.dataVolume : mountPath
    }

    private static func systemRunner(_ executable: String, _ arguments: [String]) async throws
        -> CommandResult
    {
        // Deleting a large snapshot can take minutes.
        try await CommandRunner.run(executable, arguments, timeout: .seconds(300))
    }

    private static func decode(_ plist: Data) throws -> [LocalSnapshot] {
        try PropertyListDecoder().decode(SnapshotList.self, from: plist).snapshots.map { entry in
            LocalSnapshot(
                id: entry.uuid ?? entry.name, name: entry.name, origin: origin(of: entry.name),
                date: date(in: entry.name), isPurgeable: entry.purgeable ?? false)
        }
    }

    private static func origin(of name: String) -> LocalSnapshot.Origin {
        if name.hasPrefix(updatePrefix) { return .systemUpdate }
        if name.hasPrefix(timeMachinePrefix) {
            if name.hasSuffix(".local") { return .timeMachine }
            if name.hasSuffix(".backup") { return .timeMachineBackup }
        }
        return .other
    }

    /// The `2026-12-23-101944` part of a Time Machine snapshot name.
    private static func dateText(in name: String) -> String? {
        guard name.hasPrefix(timeMachinePrefix) else { return nil }
        let text = name.dropFirst(timeMachinePrefix.count).prefix { $0 != "." }
        let groups = text.split(separator: "-", omittingEmptySubsequences: false)
        guard groups.map(\.count) == [4, 2, 2, 6],
            groups.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        return String(text)
    }

    private static func date(in name: String) -> Date? {
        guard let text = dateText(in: name) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: text)
    }
}

private struct SnapshotList: Decodable {
    struct Entry: Decodable {
        var name: String
        var uuid: String?
        var purgeable: Bool?

        enum CodingKeys: String, CodingKey {
            case name = "SnapshotName"
            case uuid = "SnapshotUUID"
            case purgeable = "Purgeable"
        }
    }

    var snapshots: [Entry]

    enum CodingKeys: String, CodingKey {
        case snapshots = "Snapshots"
    }
}
