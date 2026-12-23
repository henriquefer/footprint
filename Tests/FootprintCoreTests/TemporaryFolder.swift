import Foundation
import XCTest

@testable import FootprintCore

/// A real folder on the disk that exists during one test.
final class TemporaryFolder {
    let path: String

    init() throws {
        let base = PathTools.resolvingSymbolicLinks(NSTemporaryDirectory())
        path = PathTools.removingTrailingSlashes(base) + "/footprint-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(atPath: path)
    }

    /// Creates a file with content that no file system can store as a hole.
    @discardableResult
    func file(_ name: String, size: Int = 0) throws -> String {
        let full = path + "/" + name
        try folder((name as NSString).deletingLastPathComponent)
        try Data(repeating: 0xA5, count: size).write(to: URL(fileURLWithPath: full))
        return full
    }

    @discardableResult
    func folder(_ name: String) throws -> String {
        let full = name.isEmpty ? path : path + "/" + name
        try FileManager.default.createDirectory(atPath: full, withIntermediateDirectories: true)
        return full
    }
}
