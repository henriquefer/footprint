import Foundation
import XCTest

@testable import FootprintCore

final class ScannerTests: XCTestCase {
    private var folder: TemporaryFolder!

    override func setUpWithError() throws {
        folder = try TemporaryFolder()
    }

    private func scan(_ path: String? = nil, configure: (inout ScanOptions) -> Void = { _ in }) async throws -> ScanResult {
        var options = ScanOptions()
        options.minimumNodeSize = 0
        configure(&options)
        return try await DiskScanner(options: options).scan(path ?? folder.path)
    }

    /// The size that `stat` reports. It is the reference for every total.
    private func allocatedSize(_ path: String) throws -> Int64 {
        try PosixDirectoryReader().probe(path: path) { $0.allocatedSize }
    }

    func testAddsUpNestedFolders() async throws {
        let a = try folder.file("a.bin", size: 100_000)
        let b = try folder.file("one/b.bin", size: 300_000)
        let c = try folder.file("one/two/c.bin", size: 50_000)
        try folder.folder("empty")

        let result = try await scan()
        let tree = result.tree

        XCTAssertEqual(tree.info(.root).allocated, try allocatedSize(a) + allocatedSize(b) + allocatedSize(c))
        XCTAssertEqual(tree.info(.root).logical, 450_000)
        XCTAssertEqual(tree.info(.root).fileCount, 3)
        XCTAssertEqual(result.unreadableCount, 0)
        XCTAssertEqual(tree.childrenBySize(of: .root).map(tree.name(of:)), ["one", "a.bin", "empty"])

        let one = try XCTUnwrap(tree.node(atPath: folder.path + "/one"))
        XCTAssertEqual(tree.info(one).logical, 350_000)
        XCTAssertTrue(tree.info(one).isDirectory)
    }

    func testPathsSurviveARoundTrip() async throws {
        let names = ["plain.txt", "with space.txt", "ação ü 日本.txt", "deep/er/file.bin"]
        for name in names { try folder.file(name, size: 10) }

        let tree = try await scan().tree
        for name in names {
            let path = folder.path + "/" + name
            let node = try XCTUnwrap(tree.node(atPath: path), name)
            XCTAssertEqual(tree.path(of: node), path)
            // macOS stores accents in decomposed form, but other apps can use the composed form.
            XCTAssertEqual(tree.node(atPath: path.precomposedStringWithCanonicalMapping), node, name)
            XCTAssertEqual(tree.node(atPath: path.decomposedStringWithCanonicalMapping), node, name)
        }
        XCTAssertNil(tree.node(atPath: folder.path + "/missing"))
        XCTAssertNil(tree.node(atPath: "/somewhere/else"))
        XCTAssertEqual(tree.path(of: .root), folder.path)
    }

    func testSmallFilesCountInTheirFolder() async throws {
        try folder.file("big.bin", size: 200_000)
        try folder.file("small1.bin", size: 5_000)
        try folder.file("small2.bin", size: 6_000)

        let tree = try await scan { $0.minimumNodeSize = 100_000 }.tree

        XCTAssertEqual(tree.children(of: .root).map(tree.name(of:)), ["big.bin"])
        XCTAssertEqual(tree.info(.root).fileCount, 3)
        XCTAssertEqual(tree.info(.root).logical, 211_000)
        XCTAssertEqual(tree.smallFiles(in: .root).count, 2)
        XCTAssertGreaterThanOrEqual(tree.smallFiles(in: .root).allocated, 11_000)
    }

    func testCountsHardLinksOnce() async throws {
        let original = try folder.file("original.bin", size: 400_000)
        try folder.folder("links")
        try FileManager.default.linkItem(atPath: original, toPath: folder.path + "/links/second.bin")

        let result = try await scan()
        XCTAssertEqual(result.tree.info(.root).allocated, try allocatedSize(original))
        XCTAssertEqual(result.sharedBytes, try allocatedSize(original))
        XCTAssertEqual(result.tree.info(.root).shared, try allocatedSize(original))
    }

    func testDoesNotFollowSymbolicLinks() async throws {
        let outside = try TemporaryFolder()
        try outside.file("huge.bin", size: 900_000)
        try folder.file("inside.bin", size: 1_000)
        try FileManager.default.createSymbolicLink(
            atPath: folder.path + "/link", withDestinationPath: outside.path)

        let tree = try await scan().tree
        XCTAssertLessThan(tree.info(.root).logical, 10_000)
        let link = try XCTUnwrap(tree.node(atPath: folder.path + "/link"))
        XCTAssertTrue(tree.children(of: link).isEmpty)
    }

    func testReportsUnreadableFolders() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        let locked = try folder.folder("locked")
        try folder.file("locked/file.bin", size: 1_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked)
        }

        let result = try await scan()
        XCTAssertEqual(result.unreadablePaths, [locked])
        let node = try XCTUnwrap(result.tree.node(atPath: locked))
        XCTAssertTrue(result.tree.info(node).isUnreadable)
    }

    func testReadsTheTrashOfTheUserOnAnExternalDisk() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        let trashes = try folder.folder(".Trashes")
        let file = try folder.file(".Trashes/\(getuid())/deleted.bin", size: 200_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o333], ofItemAtPath: trashes)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: trashes)
        }

        let result = try await scan()
        XCTAssertEqual(result.unreadablePaths, [])
        XCTAssertEqual(result.tree.info(.root).allocated, try allocatedSize(file))
        XCTAssertNotNil(result.tree.node(atPath: file))
    }

    func testMeasuresOneFile() async throws {
        let file = try folder.file("single.bin", size: 70_000)
        let result = try await scan(file)
        XCTAssertEqual(result.tree.info(.root).allocated, try allocatedSize(file))
        XCTAssertEqual(result.tree.path(of: .root), file)

        let size = try await DiskScanner().measureReclaimable([file])
        XCTAssertGreaterThanOrEqual(size.certain, 70_000)
        XCTAssertEqual(size.items[file]?.allocated, try allocatedSize(file))
    }

    func testHardLinkOutsideTheFolderFreesNothing() async throws {
        let outside = try TemporaryFolder()
        let file = try outside.file("shared.bin", size: 500_000)
        try FileManager.default.linkItem(atPath: file, toPath: folder.path + "/shared.bin")
        try folder.file("own.bin", size: 100_000)

        let size = try await DiskScanner().measureReclaimable([folder.path])
        XCTAssertGreaterThan(try XCTUnwrap(size.items[folder.path]).allocated, 500_000)
        XCTAssertLessThan(size.certain, 200_000)
        XCTAssertGreaterThanOrEqual(size.certain, 100_000)
    }

    func testHardLinksThatAreDeletedTogetherFreeTheirSpace() async throws {
        let file = try folder.file("a/shared.bin", size: 500_000)
        let link = try folder.folder("b") + "/shared.bin"
        try FileManager.default.linkItem(atPath: file, toPath: link)

        let one = try await DiskScanner().measureReclaimable([file])
        XCTAssertEqual(one.certain, 0)
        let both = try await DiskScanner().measureReclaimable([file, link])
        XCTAssertEqual(both.certain, try allocatedSize(file))
        let folders = try await DiskScanner().measureReclaimable([folder.path + "/a", folder.path + "/b"])
        XCTAssertEqual(folders.certain, try allocatedSize(file))
    }

    func testMeasurementSkipsMissingItemsAndDoesNotFollowLinks() async throws {
        let target = try folder.file("target.bin", size: 500_000)
        let link = folder.path + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)

        let size = try await DiskScanner().measureReclaimable([folder.path + "/missing", link])
        XCTAssertLessThan(size.certain, 100_000)
        XCTAssertEqual(Set(size.items.keys), [link])
    }

    func testRemainingCopyKeepsTheSizeAfterTheCountedCopyIsRemoved() async throws {
        let first = try folder.file("a/shared.bin", size: 500_000)
        let second = try folder.folder("b/c") + "/shared.bin"
        try FileManager.default.linkItem(atPath: first, toPath: second)
        let size = try allocatedSize(first)

        for minimum in [Int64(0), .max] {
            var tree = try await scan { $0.minimumNodeSize = minimum }.tree
            XCTAssertEqual(tree.info(.root).allocated, size)
            XCTAssertEqual(tree.info(.root).shared, size)
            let folders = ["/a", "/b"].compactMap { tree.node(atPath: folder.path + $0) }
            let counted = try XCTUnwrap(folders.first { tree.allocated($0) > 0 })
            let other = try XCTUnwrap(folders.first { tree.allocated($0) == 0 })

            tree.remove(counted)
            XCTAssertEqual(tree.allocated(other), size)
            XCTAssertEqual(tree.info(.root).allocated, size)
            XCTAssertEqual(tree.info(.root).shared, 0)
            tree.remove(other)
            XCTAssertEqual(tree.info(.root).allocated, 0)
        }
    }

    func testMissingFolderFails() async {
        do {
            _ = try await scan("/this/does/not/exist")
            XCTFail("The scan must fail.")
        } catch {
            guard case .cannotOpen(_, let code) = error as? ScanError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(code, ENOENT)
        }
    }

    func testCancellationStopsTheScan() async throws {
        for index in 0..<200 { try folder.file("folder\(index)/file.bin", size: 1) }
        let path = folder.path
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DiskScanner().scan(path)
        }
        do {
            _ = try await task.value
            XCTFail("The scan must stop.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testResultDoesNotDependOnThreadCount() async throws {
        for index in 0..<300 { try folder.file("f\(index % 17)/g\(index % 5)/\(index).bin", size: index * 31) }
        let single = try await scan { $0.threadCount = 1 }
        for _ in 0..<5 {
            let many = try await scan { $0.threadCount = 8 }
            XCTAssertEqual(many.tree.info(.root).allocated, single.tree.info(.root).allocated)
            XCTAssertEqual(many.tree.info(.root).logical, single.tree.info(.root).logical)
            XCTAssertEqual(many.tree.nodeCount, single.tree.nodeCount)
        }
    }

    func testRemovalUpdatesEveryAncestor() async throws {
        try folder.file("one/two/c.bin", size: 50_000)
        let keep = try folder.file("one/keep.bin", size: 20_000)
        var tree = try await scan().tree

        let two = try XCTUnwrap(tree.node(atPath: folder.path + "/one/two"))
        tree.remove(two)
        tree.remove(two)

        XCTAssertEqual(tree.info(.root).allocated, try allocatedSize(keep))
        XCTAssertEqual(tree.info(.root).logical, 20_000)
        XCTAssertEqual(tree.info(.root).fileCount, 1)
        XCTAssertNil(tree.node(atPath: folder.path + "/one/two"))
    }

    func testCloudOnlyFileKeepsItsLogicalSize() async throws {
        let file = try folder.file("one/movie.mov", size: 50_000)
        var tree = try await scan().tree
        tree.markCloudOnly(try XCTUnwrap(tree.node(atPath: file)))

        XCTAssertEqual(tree.info(.root).allocated, 0)
        XCTAssertEqual(tree.info(.root).logical, 50_000)
        XCTAssertEqual(tree.info(.root).cloudOnly, 50_000)
    }

    func testCloudOnlyFolderChangesAllItsFiles() async throws {
        try folder.file("cloud/a/movie.mov", size: 50_000)
        try folder.file("cloud/b.mov", size: 30_000)
        let keep = try folder.file("keep.bin", size: 10_000)
        var tree = try await scan().tree
        let cloud = try XCTUnwrap(tree.node(atPath: folder.path + "/cloud"))
        tree.markCloudOnly(cloud)
        tree.markCloudOnly(cloud)

        XCTAssertEqual(tree.info(.root).allocated, try allocatedSize(keep))
        XCTAssertEqual(tree.info(.root).cloudOnly, 80_000)
        XCTAssertEqual(tree.info(.root).logical, 90_000)
        let inner = try XCTUnwrap(tree.node(atPath: folder.path + "/cloud/a"))
        XCTAssertEqual(tree.allocated(inner), 0)
    }

    func testRemovesSeveralItemsAndCountsNestedOnesOnce() async throws {
        let inner = try folder.file("a/inner.bin", size: 300_000)
        try folder.file("a/other.bin", size: 100_000)
        let keep = try folder.file("keep.bin", size: 50_000)
        var tree = try await scan().tree
        let nodes = tree.nodes(atPaths: [folder.path + "/a", inner])
        XCTAssertEqual(nodes.count, 2)
        tree.remove(nodes)
        XCTAssertEqual(tree.info(.root).allocated, try allocatedSize(keep))
        XCTAssertEqual(tree.info(.root).fileCount, 1)
    }

    func testFindsManyNodesInOneFolder() async throws {
        let paths = try (0..<20).map { try folder.file("many/file\($0).bin", size: 70_000) }
        let tree = try await scan().tree
        let found = tree.nodes(atPaths: paths + [folder.path + "/many/missing", folder.path + "/x/y"])
        XCTAssertEqual(Set(found.map(tree.path(of:))), Set(paths))
    }

    func testStopReturnsAtOnce() async throws {
        for index in 0..<200 { try folder.file("f\(index)/a.bin", size: 10) }
        let path = folder.path
        let task = Task { try await DiskScanner().scan(path) }
        task.cancel()
        do {
            _ = try await task.value
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testLargestFilesFiltersBeforeTheLimit() async throws {
        for index in 1...5 { try folder.file("movie\(index).mov", size: 200_000 + index * 10_000) }
        try folder.file("small.zip", size: 100_000)
        let tree = try await scan().tree

        let archives = tree.largestFiles(minimumSize: 50_000, limit: 2) { $0.category == .archive }
        XCTAssertEqual(archives.map(\.name), ["small.zip"])
        XCTAssertEqual(tree.largestFiles(minimumSize: 50_000, limit: 2).map(\.name), ["movie5.mov", "movie4.mov"])
    }

    func testLargestFilesTreatsPackagesAsOneItem() async throws {
        try folder.file("Photos.photoslibrary/originals/1.jpg", size: 300_000)
        try folder.file("Photos.photoslibrary/originals/2.jpg", size: 300_000)
        try folder.file("movie.mov", size: 400_000)
        try folder.file("notes.txt", size: 100)

        let files = try await scan().tree.largestFiles(minimumSize: 50_000)
        XCTAssertEqual(files.map(\.name), ["Photos.photoslibrary", "movie.mov"])
        XCTAssertEqual(files.map(\.category), [.library, .video])
    }

    #if os(macOS)
    /// The kernel interface returns packed bytes. Compare the parser with `stat`, field by field.
    func testBulkReaderMatchesStat() throws {
        try folder.file("a.bin", size: 123_456)
        try folder.file("ação.bin", size: 1)
        try folder.file("sub/c.bin", size: 10)
        try FileManager.default.createSymbolicLink(
            atPath: folder.path + "/link", withDestinationPath: "a.bin")

        struct Row: Hashable {
            var name: String
            var kind: EntryKind
            var logical: Int64
            var allocated: Int64
            var links: UInt32
            var id: UInt64
            var device: Int32
            var modified: Int64
        }
        func rows(_ reader: any DirectoryReader, _ path: String) throws -> Set<Row> {
            var rows: Set<Row> = []
            try reader.read(path: path) { entry in
                let isFolder = entry.kind == .directory
                rows.insert(
                    Row(
                        name: String(decoding: entry.name, as: UTF8.self), kind: entry.kind,
                        logical: isFolder ? 0 : entry.logicalSize,
                        allocated: isFolder ? 0 : entry.allocatedSize,
                        links: isFolder ? 0 : entry.linkCount, id: entry.fileID,
                        device: entry.deviceID, modified: entry.modified))
            }
            return rows
        }

        for privateSize in [false, true] {
            let bulk = BulkDirectoryReader(includePrivateSize: privateSize)
            for path in [folder.path, "/usr/bin", "/System/Library/CoreServices"] {
                XCTAssertEqual(try rows(bulk, path), try rows(PosixDirectoryReader(), path), path)
            }
        }
    }

    func testCountsClonesOnce() async throws {
        let original = try folder.file("original.bin", size: 5_000_000)
        guard clonefile(original, folder.path + "/clone.bin", 0) == 0 else {
            throw XCTSkip("The volume does not support clones.")
        }
        let result = try await scan()
        XCTAssertEqual(result.tree.info(.root).logical, 10_000_000)
        XCTAssertEqual(result.tree.info(.root).allocated, try allocatedSize(original))
        XCTAssertEqual(result.sharedBytes, try allocatedSize(original))
        XCTAssertEqual(result.tree.info(.root).shared, try allocatedSize(original))
    }

    func testCloneFreesNothingWhileTheOriginalExists() async throws {
        let outside = try TemporaryFolder()
        let original = try outside.file("original.bin", size: 5_000_000)
        guard clonefile(original, folder.path + "/clone.bin", 0) == 0 else {
            throw XCTSkip("The volume does not support clones.")
        }
        let size = try await DiskScanner().measureReclaimable([folder.path])
        XCTAssertLessThan(size.certain, 100_000)
        XCTAssertEqual(size.sharedInside, 0)
    }

    func testClonesThatAreDeletedTogetherFreeTheirSpace() async throws {
        let original = try folder.file("original.bin", size: 5_000_000)
        let clone = folder.path + "/clone.bin"
        guard clonefile(original, clone, 0) == 0 else {
            throw XCTSkip("The volume does not support clones.")
        }
        let size = try await DiskScanner().measureReclaimable([original, clone])
        XCTAssertEqual(size.certain + size.sharedInside, try allocatedSize(original))
        XCTAssertGreaterThan(size.sharedInside, 4_900_000)
    }

    func testSparseFileUsesLittleSpace() async throws {
        let path = folder.path + "/sparse.img"
        FileManager.default.createFile(atPath: path, contents: nil)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try handle.truncate(atOffset: 1_000_000_000)
        try handle.close()

        let info = try await scan().tree.info(.root)
        XCTAssertEqual(info.logical, 1_000_000_000)
        XCTAssertLessThan(info.allocated, 10_000_000)
    }

    /// `du` is an independent implementation of nearly the same count.
    func testTotalMatchesDu() async throws {
        let target = "/System/Applications"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-skx", target]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let kilobytes = try XCTUnwrap(
            Int64(String(decoding: output, as: UTF8.self).split(separator: "\t").first ?? ""))

        let result = try await scan(target)
        // `du` counts hard links once, but it counts every clone.
        let smallest = Double(result.tree.info(.root).allocated)
        let largest = Double(result.tree.info(.root).allocated + result.sharedBytes)
        let expected = Double(kilobytes * 1024)
        XCTAssertGreaterThan(expected, smallest * 0.99)
        XCTAssertLessThan(expected, largest * 1.01)
    }
    #endif
}
