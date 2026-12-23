import AppKit
import FootprintCore

enum FileAction: Sendable {
    case moveToTrash
    case deletePermanently
    /// Removes the local copy of an iCloud file. The file stays in iCloud.
    case removeDownload
}

/// The only place in the app that changes files.
enum FileActions {
    struct Failure: Identifiable, Sendable {
        var id: String { path }
        let path: String
        let message: String
    }

    struct Outcome: Sendable {
        var completed: [String] = []
        /// Items that were already gone.
        var missing: [String] = []
        var failures: [Failure] = []
    }

    static func perform(
        _ action: FileAction, on paths: [String], policy: DeletionPolicy
    ) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            // macOS slows down or stops an app that a person does not look at.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .suddenTerminationDisabled, .automaticTerminationDisabled],
                reason: "Deleting files")
            defer { ProcessInfo.processInfo.endActivity(activity) }

            var outcome = Outcome()
            for path in withoutNestedPaths(paths) {
                guard PathTools.exists(path) else {
                    outcome.missing.append(path)
                    continue
                }
                do {
                    if action != .removeDownload {
                        // Check again here, whatever the user interface checked before.
                        guard policy.allowsDeletion(of: path) else { throw ActionError.protected }
                    }
                    try apply(action, to: path)
                    outcome.completed.append(path)
                } catch {
                    outcome.failures.append(Failure(path: path, message: message(for: error)))
                }
            }
            return outcome
        }.value
    }

    @MainActor
    static func showInFinder(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    // MARK: Implementation

    private enum ActionError: LocalizedError {
        case protected
        case obstacle(DeletionCheck.Obstacle)
        case partlyDeleted(reason: String)
        case notUploaded
        case notInCloud

        var errorDescription: String? {
            switch self {
            case .protected: "macOS needs this item, so the app does not delete it."
            case .obstacle(let obstacle): Self.message(for: obstacle)
            case .partlyDeleted(let reason):
                "macOS stopped before the end, and a part of the content can be gone. Scan again to see the rest. \(reason)"
            case .notUploaded: "iCloud does not have the latest version yet. Try again later."
            case .notInCloud: "This item is not in iCloud."
            }
        }

        private static func message(for obstacle: DeletionCheck.Obstacle) -> String {
            let name = (obstacle.path as NSString).lastPathComponent
            return switch obstacle.reason {
            case .locked: "“\(name)” is locked. Unlock it in Finder and try again."
            case .notPermitted: "You have no permission to delete “\(name)”."
            case .mountedDisk: "“\(name)” is a disk. Eject it and try again."
            }
        }
    }

    /// A folder and an item inside it can both be selected. The folder is enough.
    static func withoutNestedPaths(_ paths: [String]) -> [String] {
        let all = Set(paths)
        return all.filter { !($0 as NSString).deletingLastPathComponent.isInside(anyOf: all) }.sorted()
    }

    private static func apply(_ action: FileAction, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        switch action {
        case .moveToTrash:
            try unlockingReadOnlyFolders(in: url) {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            restoreContainerCache(at: url)
        case .deletePermanently:
            if let obstacle = DeletionCheck.firstObstacle(in: path) { throw ActionError.obstacle(obstacle) }
            do {
                try unlockingReadOnlyFolders(in: url) {
                    try FileManager.default.removeItem(at: url)
                }
            } catch where isFolder(path) {
                throw ActionError.partlyDeleted(reason: message(for: error))
            }
            restoreContainerCache(at: url)
        case .removeDownload:
            guard FileManager.default.isUbiquitousItem(at: url) else { throw ActionError.notInCloud }
            let values = try url.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey])
            if values.ubiquitousItemIsUploaded == false { throw ActionError.notUploaded }
            try FileManager.default.evictUbiquitousItem(at: url)
        }
    }

    /// Some tools, such as Go, make their caches read-only, and macOS then refuses the deletion.
    /// Makes the folders writable and tries again. Only the owner of a folder can do this.
    private static func unlockingReadOnlyFolders(in url: URL, _ change: () throws -> Void) throws {
        do {
            try change()
        } catch where isPermissionError(error) {
            guard makeFoldersWritable(in: url) else { throw error }
            try change()
        }
    }

    /// Returns `false` when nothing changed, so that another try is useless.
    private static func makeFoldersWritable(in url: URL) -> Bool {
        let manager = FileManager.default
        var folders = [url]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        if let contents = manager.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let item as URL in contents {
                let values = try? item.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true, values?.isSymbolicLink != true { folders.append(item) }
            }
        }
        var didChange = false
        for folder in folders {
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                info.st_uid == getuid(), info.st_mode & S_IRWXU != S_IRWXU
            else { continue }
            if chmod(folder.path, info.st_mode & 0o7777 | S_IRWXU) == 0 { didChange = true }
        }
        return didChange
    }

    /// A sandboxed app expects its cache folder to exist, so put an empty one back.
    private static func restoreContainerCache(at url: URL) {
        let path = url.path
        guard path.contains("/Library/Containers/"), path.hasSuffix("/Data/Library/Caches") else { return }
        try? FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    private static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func isPermissionError(_ error: any Error) -> Bool {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, underlying].compactMap { $0 }.contains {
            ($0.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains($0.code))
                || ($0.domain == NSCocoaErrorDomain
                    && [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains($0.code))
        }
    }

    private static func message(for error: any Error) -> String {
        if isPermissionError(error) {
            return "You need administrator permission. Show the item in Finder and delete it there."
        }
        return error.localizedDescription
    }
}
