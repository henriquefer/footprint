import Foundation
import XCTest

@testable import FootprintCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A fake home folder, applications folder and external disk.
final class CleanupFakeMac {
    let root: String
    var home: String { root + "/home" }
    var applications: String { root + "/applications" }
    var disk: String { root + "/disk" }

    init() throws {
        // `DeletionPolicy` protects some places, for example `/tmp` and `/home`, and the scanner
        // drops everything inside them.
        let places = [NSTemporaryDirectory(), NSHomeDirectory(), FileManager.default.currentDirectoryPath]
        let usable = places
            .map { PathTools.removingTrailingSlashes(PathTools.resolvingSymbolicLinks($0)) }
            .first { place in
                FileManager.default.isWritableFile(atPath: place)
                    && DeletionPolicy(home: place + "/home").allowsDeletion(of: place + "/home/file")
            }
        let base = try XCTUnwrap(usable, "No folder for test files is outside the protected places.")
        root = base + "/footprint-cleanup-\(UUID().uuidString)"
        for folder in [home, applications, disk] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(atPath: root)
    }

    @discardableResult
    func file(_ path: String, size: Int = 8192, data: Data? = nil) throws -> String {
        let full = path.hasPrefix("/") ? path : home + "/" + path
        try FileManager.default.createDirectory(
            atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (data ?? Data(repeating: 0xA5, count: size)).write(to: URL(fileURLWithPath: full))
        return full
    }

    func propertyList(_ path: String, _ values: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        try file(path, data: data)
    }

    /// Sets the access and modification dates of an item and of everything inside it.
    func age(_ path: String, days: Double) throws {
        let full = path.hasPrefix("/") ? path : home + "/" + path
        let inside = FileManager.default.subpaths(atPath: full) ?? []
        let seconds = Int(Date().timeIntervalSince1970 - days * 86_400)
        for item in inside.map({ full + "/" + $0 }) + [full] {
            var times = [timeval(), timeval()]
            times[0].tv_sec = .init(seconds)
            times[1].tv_sec = .init(seconds)
            XCTAssertEqual(utimes(item, &times), 0, item)
        }
    }

    func scanner(external: Bool = false) -> CleanupScanner {
        let volumes = external ? [volume("Backup", disk, .external)] : []
        var scanner = CleanupScanner(home: home, volumes: volumes, userID: 501)
        scanner.applications = applications
        scanner.limits = CleanupScanner.Limits(
            appCache: 4000, projectDependency: 4000, oldDownload: 40_000)
        // Test files arrive now. macOS would report that, and hide the age that a test sets.
        scanner.usageDates = { _ in [] }
        return scanner
    }

    func volume(_ name: String, _ path: String, _ kind: VolumeInfo.Kind, readOnly: Bool = false)
        -> VolumeInfo
    {
        VolumeInfo(
            name: name, mountPath: path, scanPath: path, deviceID: "", kind: kind, fileSystem: "APFS",
            capacity: 0, free: 0, purgeable: 0, isReadOnly: readOnly)
    }
}

extension CleanupReport {
    func category(_ id: String) -> CleanupCategory? {
        categories.first { $0.id == id }
    }

    /// The paths of a category, relative to the home folder, sorted.
    func paths(_ id: String, in mac: CleanupFakeMac) -> [String] {
        (category(id)?.items ?? [])
            .map { $0.path.replacingOccurrences(of: mac.home + "/", with: "") }
            .sorted()
    }

    var allPaths: [String] { categories.flatMap(\.items).map(\.path) }
}
