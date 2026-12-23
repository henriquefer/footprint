import Foundation
import XCTest

@testable import FootprintCore

/// A fake Mac with one installed app, `com.installed.Viewer`.
final class LeftoverDisk {
    static let viewer = InstalledApp(
        bundleID: "com.installed.Viewer", names: ["Viewer"], path: "/Applications/Viewer.app",
        teamID: "TEAM000001", appGroups: ["group.com.installed.shared"],
        embeddedIDs: ["com.installed.ViewerLogin"])

    let folder: TemporaryFolder
    var root: String { folder.path }
    var home: String { folder.path + "/Users/me" }
    var apps = [LeftoverDisk.viewer]

    init() throws {
        folder = try TemporaryFolder()
        try folder.folder("Users/me/Library")
    }

    /// Adds a file to a leftover folder. The default size is above the limit for weak proof.
    @discardableResult
    func item(_ path: String, size: Int = 1_100_000) throws -> String {
        try folder.file(path + "/data.bin", size: size)
        return root + "/" + path
    }

    @discardableResult
    func support(_ name: String, size: Int = 1_100_000) throws -> String {
        try item("Users/me/Library/Application Support/" + name, size: size)
    }

    @discardableResult
    func preferences(_ name: String) throws -> String {
        try folder.file("Users/me/Library/Preferences/" + name, size: 5_000)
    }

    @discardableResult
    func plist(_ path: String, _ content: [String: Any]) throws -> String {
        let data = try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
        let full = try folder.file(path)
        try data.write(to: URL(fileURLWithPath: full))
        return full
    }

    @discardableResult
    func launchItem(
        _ label: String, program: String, folder: String = "Library/LaunchDaemons"
    ) throws -> String {
        try plist("\(folder)/\(label).plist", ["Label": label, "ProgramArguments": [program, "--run"]])
    }

    func finder(isKnownToSystem: @escaping @Sendable (String) -> Bool = { _ in false }) -> LeftoverFinder {
        let index = InstalledAppIndex(apps: apps, isKnownToSystem: isKnownToSystem)
        var finder = LeftoverFinder(home: home, systemRoot: root, index: index)
        // The files of a test are new, so look at them from the future.
        finder.now = { Date(timeIntervalSinceNow: 3 * 24 * 60 * 60) }
        // The temporary folder is a system location, so ask about the path on a real Mac.
        let policy = DeletionPolicy(home: "/Users/me")
        let root = root
        finder.allowsDeletion = { policy.allowsDeletion(of: String($0.dropFirst(root.count))) }
        return finder
    }

    func groups() async throws -> [LeftoverGroup] { try await finder().find().groups }

    /// The identifiers of all groups with their confidence.
    func summary() async throws -> [String: LeftoverConfidence] {
        let groups = try await groups()
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count, "Every group needs its own identifier.")
        return Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.confidence) })
    }

    func relative(_ group: LeftoverGroup?) -> Set<String> {
        Set((group?.items ?? []).map { String($0.path.dropFirst(root.count + 1)) })
    }
}

final class LeftoverFinderTests: XCTestCase {
    private var disk: LeftoverDisk!

    override func setUpWithError() throws {
        disk = try LeftoverDisk()
    }

    // MARK: Locations

    func testFindsTheDataOfOneAppInEveryFolder() async throws {
        let user = "Users/me/Library/"
        let folders = [
            "Application Support/com.gone.PhotoTool", "Application Support/PhotoTool",
            "Caches/com.gone.PhotoTool",
            "Caches/com.gone.PhotoTool.ShipIt", "Caches/phototool-updater", "Containers/com.gone.PhotoTool",
            "Containers/com.gone.PhotoTool.Share", "Group Containers/group.com.gone.phototool",
            "Group Containers/AB12CD34EF.com.gone.sync",
            "Saved Application State/com.gone.PhotoTool.savedState",
            "HTTPStorages/com.gone.PhotoTool", "WebKit/com.gone.PhotoTool", "Logs/PhotoTool",
            "Application Scripts/com.gone.PhotoTool",
        ].map { user + $0 }
        let files = [
            user + "Preferences/com.gone.PhotoTool.plist",
            user + "Preferences/ByHost/com.gone.PhotoTool.F7AA4825-2366-5C1F-A3A2-7EA98888C66E.plist",
            user + "HTTPStorages/com.gone.PhotoTool.binarycookies",
            user + "Cookies/com.gone.PhotoTool.binarycookies", user + "Logs/com.gone.PhotoTool.log",
            "Library/Preferences/com.gone.PhotoTool.plist",
            "Library/PrivilegedHelperTools/com.gone.PhotoTool.helper",
        ]
        let system = ["Library/Application Support/PhotoTool", "Library/Caches/com.gone.PhotoTool"]
        for path in folders + system { try disk.item(path, size: 5_000) }
        for path in files { try disk.folder.file(path, size: 5_000) }

        let groups = try await disk.groups()
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(groups.count, 1, "\(groups.map(\.id))")
        XCTAssertEqual(group.id, "com.gone.PhotoTool")
        XCTAssertEqual(group.name, "PhotoTool")
        XCTAssertEqual(group.confidence, .high)
        XCTAssertEqual(group.reason, "No installed app uses the identifier com.gone.PhotoTool.")
        XCTAssertEqual(disk.relative(group), Set(folders + files + system))
        for item in group.items {
            let isInHome = item.path.hasPrefix(disk.home + "/")
            XCTAssertEqual(item.isSystemWide, !isInHome, item.path)
            XCTAssertGreaterThanOrEqual(item.allocated, 5_000)
            XCTAssertNotNil(item.modified)
        }
        let locations = Dictionary(grouping: group.items, by: \.location).mapValues(\.count)
        XCTAssertEqual(
            locations,
            [
                .applicationSupport: 3, .cache: 4, .container: 2, .groupContainer: 2, .preferences: 3,
                .savedState: 1, .webData: 4, .logs: 2, .script: 1, .helperTool: 1,
            ])
    }

    func testSortsGroupsAndItemsBySize() async throws {
        try disk.support("com.first.Small", size: 10_000)
        try disk.support("com.second.Large", size: 900_000)
        try disk.item("Users/me/Library/Caches/com.second.Large", size: 2_000_000)
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.name), ["Large", "Small"])
        XCTAssertEqual(groups[0].items.map(\.location), [.cache, .applicationSupport])
    }

    func testReadsTheIdentifierOfContainersWithRandomNames() async throws {
        let containers = "Users/me/Library/Containers/"
        let metadata = "/.com.apple.containermanagerd.metadata.plist"
        let gone = "11111111-2222-3333-4444-555555555555"
        let installed = "21111111-2222-3333-4444-555555555555"
        let unknown = "31111111-2222-3333-4444-555555555555"
        for name in [gone, installed, unknown] { try disk.item(containers + name) }
        try disk.plist(containers + gone + metadata, ["MCMMetadataIdentifier": "com.gone.game"])
        try disk.plist(containers + installed + metadata, ["MCMMetadataIdentifier": "com.installed.Viewer"])

        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["com.gone.game"])
        XCTAssertEqual(disk.relative(groups.first), [containers + gone])
    }

    func testContainerIsInUseWhenItsMetadataNamesAnInstalledApp() async throws {
        let container = "Users/me/Library/Containers/com.old.name"
        try disk.item(container)
        try disk.plist(
            container + "/.com.apple.containermanagerd.metadata.plist",
            ["MCMMetadataIdentifier": "com.installed.Viewer"])
        let summary = try await disk.summary()
        XCTAssertEqual(summary, [:])
    }

    // MARK: Confidence

    func testAnotherAppOfTheSameDeveloperLowersTheConfidence() async throws {
        try disk.support("com.installed.Editor")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.confidence), [.medium])
        XCTAssertEqual(
            groups.first?.reason,
            "No installed app uses the identifier com.installed.Editor, but another app of the same "
                + "developer is installed.")
    }

    func testInstalledAppWithTheSameNameLowersTheConfidence() async throws {
        try disk.support("org.renamed.Viewer")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["org.renamed.Viewer": .medium])
    }

    func testSharedHostsAreNotOneDeveloper() async throws {
        disk.apps.append(
            InstalledApp(bundleID: "com.github.someone.Tool", names: ["Tool"], path: "/Applications/Tool.app"))
        try disk.support("com.github.other.Gone")
        try disk.support("com.github.someone.Gone")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.github.other.Gone": .high, "com.github.someone.Gone": .medium])
    }

    func testFolderWithOnlyANameHasLowConfidence() async throws {
        try disk.support("Forgotten App")
        try disk.item("Users/me/Library/Caches/forgotten-app")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["Forgotten App"])
        XCTAssertEqual(groups.map(\.confidence), [.low])
        XCTAssertEqual(groups.first?.items.count, 2)
        XCTAssertEqual(groups.first?.reason, "No installed app has the name Forgotten App.")
    }

    func testNameWithOneDotIsWeakProof() async throws {
        try disk.support("io.recorder")
        try disk.support("md.obsidian")
        try disk.preferences("md.obsidian.plist")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["io.recorder": .low, "md.obsidian": .high])
    }

    func testDropsSmallGroupsWithLowConfidence() async throws {
        try disk.support("Tiny", size: 400_000)
        try disk.support("com.gone.Tiny2", size: 5_000)
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Tiny2": .high])
    }

    func testDropsGroupsWithoutData() async throws {
        try disk.folder.folder("Users/me/Library/Application Support/com.gone.Empty")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, [:])
    }

    func testRecentChangesLowerTheConfidence() async throws {
        try disk.support("com.gone.High")
        try disk.support("com.installed.Medium")
        try disk.support("com.installed.Tiny", size: 5_000)
        try disk.support("Lowest")
        var finder = disk.finder()
        finder.now = { Date() }
        let groups = try await finder.find().groups
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.confidence) }),
            ["com.gone.High": .medium, "com.installed.Medium": .low])
        XCTAssertEqual(
            groups.first { $0.id == "com.gone.High" }?.reason,
            "No installed app uses the identifier com.gone.High, but the files changed in the last 24 hours.")
    }

    func testNameWithoutADomainIsWeakProof() async throws {
        try disk.preferences("Other.settings.v2.plist")
        try disk.item("Users/me/Library/Group Containers/group.Other.shared.data")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["Other.shared.data": .low])
    }

    // MARK: Data of the person

    func testFilesThatThePersonMadeLowerTheConfidence() async throws {
        let library = "Users/me/Library/"
        for path in [
            "Containers/com.gone.Writer/Data/Documents/Novel",
            "Application Support/com.gone.Fox/Profiles/a1b2.default",
            "Group Containers/AB12CD34EF.com.gone.Notes/Data/notes.sqlite",
            "Containers/com.gone.Machines/Data/Library/Application Support/Disks/Linux.utm",
            "Application Support/com.gone.Wallet/keystore",
        ] { try disk.item(library + path) }
        let database = library + "Containers/com.gone.Database/Data/Library/x/store.sqlite"
        try disk.folder.file(database, size: 5_000)

        let groups = try await disk.groups()
        XCTAssertEqual(groups.count, 6)
        for group in groups {
            XCTAssertEqual(group.confidence, .medium, group.id)
            XCTAssertEqual(
                group.reason,
                "No installed app uses the identifier \(group.id), but its files can include your own work, "
                    + "such as documents or messages.")
        }
    }

    func testFolderThatIsTooDeepForTheSearchCanHaveDataOfThePerson() async throws {
        let levels = (0..<20).map { "level\($0)" }.joined(separator: "/")
        try disk.support("com.gone.Deep/" + levels)
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Deep": .medium])
    }

    func testDatabaseOfAnAppCanHaveDataOfThePerson() async throws {
        let support = "Users/me/Library/Application Support/"
        try disk.folder.file(support + "com.gone.Requests/requests.db", size: 5_000)
        // Every app that contains Chromium has this file.
        try disk.folder.file(support + "com.gone.Page/databases/Databases.db", size: 5_000)
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Requests": .medium, "com.gone.Page": .high])
    }

    func testCachesAndEmptyFoldersAreNotDataOfThePerson() async throws {
        let data = "Users/me/Library/Containers/com.gone.Player/Data/"
        try disk.item(data + "Library/Caches/Documents")
        try disk.item(data + "Library/HTTPStorages/com.gone.Player/httpstorages.sqlite")
        try disk.folder.folder(data + "Documents")
        try disk.folder.file(data + "Documents/.DS_Store", size: 10)
        try FileManager.default.createSymbolicLink(
            atPath: disk.root + "/" + data + "Movies", withDestinationPath: "../../../../Movies")
        try disk.item("Users/me/Library/Caches/com.gone.Player/Profiles/one")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Player": .high])
    }

    // MARK: Groups

    func testPopularAppIsOneGroupWithItsName() async throws {
        let library = "Users/me/Library/"
        for path in [
            "Containers/com.docker.docker", "Group Containers/group.com.docker",
            "Application Support/com.docker.install", "Application Support/Docker Desktop",
        ] { try disk.item(library + path) }
        try disk.preferences("com.electron.docker-frontend.plist")
        try disk.folder.file("Library/PrivilegedHelperTools/com.docker.vmnetd", size: 5_000)
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.name), ["Docker"])
        XCTAssertEqual(groups.first?.items.count, 6)
    }

    func testAppOnASharedHostIsTheOwnerOfItsParts() async throws {
        try disk.item("Users/me/Library/Caches/com.googlecode.terminal")
        try disk.preferences("com.googlecode.terminal.extra.plist")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["com.googlecode.terminal"])
        XCTAssertEqual(groups.map(\.name), ["Terminal"])
    }

    func testFolderThatContinuesAnUnusualIdentifierJoinsItsApp() async throws {
        try disk.item("Users/me/Library/Containers/company.maker.Atlas")
        try disk.item("Users/me/Library/Caches/company.maker.Atlas.ShipIt")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["company.maker.Atlas"])
        XCTAssertEqual(groups.first?.items.count, 2)
    }

    func testLaunchItemWithTwoIdentifiersDoesNotRepeatAGroup() async throws {
        try disk.plist(
            "Library/LaunchDaemons/com.installed.Viewer.plist",
            ["Label": "com.gone.Bar", "ProgramArguments": ["/usr/local/missing"]])
        try disk.support("com.gone.Bar")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Bar": .high, "com.installed.Viewer": .medium])
    }

    func testKeepsDifferentAppsApart() async throws {
        try disk.support("com.gone.Bar")
        try disk.support("com.gone.Barometer")
        try disk.support("com.gone.Bar.Extension")
        try disk.support("com.gone.BarHelper")
        // This container belongs to the developer, and nobody knows to which of the two apps.
        try disk.item("Users/me/Library/Group Containers/group.com.gone.storage")
        let groups = try await disk.groups()
        XCTAssertEqual(Set(groups.map(\.id)), ["com.gone.Bar", "com.gone.Barometer", "com.gone.storage"])
        XCTAssertEqual(groups.first { $0.id == "com.gone.Bar" }?.items.count, 3)
    }

    func testSharedContainerJoinsTheOnlyAppOfItsDeveloper() async throws {
        try disk.item("Users/me/Library/Containers/com.gone.Bar")
        try disk.item("Users/me/Library/Group Containers/group.com.gone")
        try disk.item("Users/me/Library/Group Containers/AB12CD34EF.com.gone.sync")
        try disk.item("Users/me/Library/Group Containers/AB12CD34EF.Library")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["com.gone.Bar"])
        XCTAssertEqual(groups.first?.items.count, 4)
    }

    func testSharedContainerWithOnlyATeam() async throws {
        try disk.item("Users/me/Library/Group Containers/AB12CD34EF.Office")
        try disk.item("Users/me/Library/Group Containers/TEAM000001.Office")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["AB12CD34EF.Office"])
        XCTAssertEqual(groups.first?.name, "Office")
        XCTAssertEqual(groups.first?.confidence, .medium)
        XCTAssertEqual(groups.first?.reason, "No installed app is from the developer team AB12CD34EF.")
    }

    func testTeamWithTwoAppsKeepsItsContainerInOneGroup() async throws {
        for name in ["AB12CD34EF.com.gone.One", "AB12CD34EF.org.gone.Two", "AB12CD34EF.Office"] {
            try disk.item("Users/me/Library/Group Containers/" + name)
            try disk.item("Users/me/Library/Application Scripts/" + name)
        }
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id).sorted(), ["AB12CD34EF.Office", "com.gone.One", "org.gone.Two"])
        XCTAssertEqual(groups.map(\.items.count), [2, 2, 2])
    }

    func testNameThatFitsTwoAppsStaysAlone() async throws {
        try disk.support("com.gone.MediaBox")
        try disk.support("org.lost.MediaBox")
        try disk.support("Media Box")
        try disk.item("Users/me/Library/Caches/media-box")
        let groups = try await disk.groups()
        XCTAssertEqual(
            groups.map(\.id).sorted(), ["Media Box", "com.gone.MediaBox", "org.lost.MediaBox"])
        let folder = try XCTUnwrap(groups.first { $0.id == "Media Box" })
        XCTAssertEqual(folder.confidence, .low)
        XCTAssertEqual(folder.items.count, 2)
    }

    // MARK: Background tasks

    func testLaunchItemWithoutItsProgramIsStrongProof() async throws {
        let agent = try disk.launchItem(
            "com.gone.agent", program: "/Applications/Gone.app/Contents/MacOS/agent",
            folder: "Users/me/Library/LaunchAgents")
        let plain = try disk.launchItem("goneservice", program: "/usr/local/gone/service")
        let groups = try await disk.groups()
        XCTAssertEqual(Set(groups.flatMap(\.items).map(\.path)), [agent, plain])
        XCTAssertEqual(groups.map(\.confidence), [.high, .high])
        XCTAssertEqual(
            groups.first { $0.id == "goneservice" }?.reason,
            "This background task starts a program that no longer exists: /usr/local/gone/service.")
    }

    func testMissingProgramIsStrongerThanTheDeveloper() async throws {
        try disk.launchItem("com.installed.Editor.agent", program: "/Applications/Editor.app/Contents/MacOS/agent")
        try disk.support("com.installed.Editor")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.installed.Editor": .high])
    }

    func testBrokenLaunchItemOfAnInstalledAppIsNotCertain() async throws {
        try disk.launchItem("com.installed.Viewer.agent", program: "/Applications/Viewer.app/Contents/MacOS/old")
        try disk.support("com.installed.Viewer")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.confidence), [.medium])
        XCTAssertEqual(groups.first?.items.map(\.location), [.launchItem])

        try disk.launchItem(
            "com.installed.Viewer.agent", program: "/Applications/Viewer.app/Contents/MacOS/old",
            folder: "Users/me/Library/LaunchAgents")
        let both = try await disk.groups()
        XCTAssertEqual(both.map(\.id), ["com.installed.Viewer"])
        XCTAssertEqual(both.first?.items.count, 2)
    }

    func testFolderWithTheNameOfABrokenLaunchItemIsLessCertain() async throws {
        try disk.launchItem("goneservice", program: "/usr/local/gone/service")
        try disk.support("GoneService")
        let summary = try await disk.summary()
        XCTAssertEqual(summary, ["goneservice": .medium])
    }

    func testProgramInsideALeftoverFolderJoinsTheGroup() async throws {
        let support = "Library/Application Support/com.gone.Sync"
        try disk.item(support)
        try disk.folder.file(support + "/syncd", size: 10)
        try disk.launchItem("com.different.syncd", program: "/" + support + "/syncd")
        let groups = try await disk.groups()
        XCTAssertEqual(groups.map(\.id), ["com.gone.Sync"])
        XCTAssertEqual(
            disk.relative(groups.first), [support, "Library/LaunchDaemons/com.different.syncd.plist"])
        // The program still runs, so the software can be in use.
        XCTAssertEqual(groups.first?.confidence, .medium)
    }

    func testHelperToolAndItsLaunchItemAreOneGroup() async throws {
        let tool = "Library/PrivilegedHelperTools/com.gone.Bar.helper"
        try disk.folder.file(tool, size: 50_000)
        try disk.launchItem("com.gone.Bar.helper", program: "/" + tool)
        var summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Bar": .medium])

        try disk.preferences("com.gone.Bar.plist")
        summary = try await disk.summary()
        XCTAssertEqual(summary, ["com.gone.Bar": .high])
        let groups = try await disk.groups()
        XCTAssertEqual(groups.first?.items.count, 3)
    }

    // MARK: Report

    func testManyAppsAndItemsDoNotTakeLong() throws {
        // Without lists that are ready for a search, the time grows with the square of this number.
        let count = 5_000
        let words = (0..<count).map { "w" + String($0 * 7_919 + 1_000_003, radix: 26) + "x\($0)y" }
        let apps = (0..<500).map {
            InstalledApp(
                bundleID: "com.maker\($0).App", names: ["Program \(words[$0]) App"],
                path: "/Applications/\($0).app")
        }
        let candidates = words.enumerated().map { offset, word in
            let name = offset.isMultiple(of: 2) ? "org.\(word).\(word)tool" : word
            return LeftoverCandidate(
                path: "/Library/Caches/\(name)", location: .cache, isSystemWide: true, name: name,
                identifiers: LeftoverIdentifier(name, isStrict: true).map { [$0] } ?? [])
        }
        let matcher = LeftoverMatcher(
            index: InstalledAppIndex(apps: apps),
            commands: InstalledCommands(home: disk.home, systemRoot: disk.root),
            systemNames: SystemNames(systemRoot: disk.root))
        let clock = ContinuousClock()
        var drafts: [LeftoverDraft] = []
        let time = try clock.measure { drafts = try matcher.drafts(from: candidates) }
        XCTAssertGreaterThan(drafts.count, 4_000)
        XCTAssertLessThan(time, .seconds(8))
    }

    func testReportsProgress() async throws {
        for index in 0..<10 { try disk.support("com.gone\(index).App") }
        let progress = ProgressLog()
        _ = try await disk.finder().find { progress.add($0, $1) }
        XCTAssertEqual(progress.completed, Array(0...10))
        XCTAssertEqual(progress.totals, [10])
    }

    func testCancellationStopsTheSearch() async throws {
        for index in 0..<50 { try disk.support("com.gone\(index).App") }
        let finder = disk.finder()
        let task = Task {
            try await finder.find { completed, _ in
                if completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled search must not return a report.")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testReportsUnreadableFolders() async throws {
        try XCTSkipIf(getuid() == 0, "The root user can read every folder.")
        let containers = try disk.folder.folder("Users/me/Library/Containers")
        let inside = try disk.support("com.gone.Bar") + "/private"
        try disk.folder.folder(String(inside.dropFirst(disk.root.count + 1)))
        for path in [containers, inside] {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        }
        defer {
            for path in [containers, inside] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
            }
        }
        let report = try await disk.finder().find()
        XCTAssertEqual(report.unreadablePaths, [containers, inside])
    }
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(Int, Int)] = []

    func add(_ completed: Int, _ total: Int) { lock.withLock { values.append((completed, total)) } }
    var completed: [Int] { lock.withLock { values.map(\.0) } }
    var totals: Set<Int> { lock.withLock { Set(values.map(\.1)) } }
}
