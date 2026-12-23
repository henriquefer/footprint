import Foundation

#if canImport(Darwin)
import Darwin

/// Looks for a reason why a permanent deletion would stop halfway.
///
/// The system deletes a folder file by file and stops at the first problem. The app looks first,
/// because half a folder is worse than a folder that is still there.
public enum DeletionCheck {
    public struct Obstacle: Equatable, Sendable {
        public enum Reason: Sendable {
            /// The item is locked in Finder or by macOS.
            case locked
            /// Another user owns a folder, or macOS does not let the app read it.
            case notPermitted
            /// Another disk is mounted inside the item.
            case mountedDisk
        }

        public let path: String
        public let reason: Reason
    }

    private static let lockedFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
        | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND) | UInt32(SF_RESTRICTED) | UInt32(SF_NOUNLINK)
    private static let datalessFlag: UInt32 = 0x4000_0000

    public static func firstObstacle(in path: String) -> Obstacle? {
        // Without this the content goes away and the empty folder stays.
        let parent = (path as NSString).deletingLastPathComponent
        if access(parent, W_OK | X_OK) != 0 { return Obstacle(path: path, reason: .notPermitted) }
        guard let start = strdup(path) else { return nil }
        defer { free(start) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let walk = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(walk) }

        var device: dev_t?
        while let entry = fts_read(walk) {
            let kind = Int32(entry.pointee.fts_info)
            guard kind != FTS_DP, let info = entry.pointee.fts_statp?.pointee else { continue }
            let expected = device ?? info.st_dev
            device = expected

            func obstacle(_ reason: Obstacle.Reason) -> Obstacle {
                Obstacle(path: String(cString: entry.pointee.fts_path), reason: reason)
            }
            if info.st_dev != expected { return obstacle(.mountedDisk) }
            if info.st_flags & lockedFlags != 0 { return obstacle(.locked) }
            guard kind == FTS_D || kind == FTS_DNR else { continue }
            if info.st_flags & datalessFlag != 0 {
                // The content is only in iCloud. Do not make macOS download the list of names.
                fts_set(walk, entry, Int32(FTS_SKIP))
            } else if info.st_uid != getuid(), access(entry.pointee.fts_accpath, W_OK | X_OK) != 0 {
                return obstacle(.notPermitted)
            } else if kind == FTS_DNR, info.st_mode & S_IRWXU == S_IRWXU {
                // The mode allows it, so the privacy settings of macOS do not.
                return obstacle(.notPermitted)
            }
        }
        return nil
    }
}
#endif
