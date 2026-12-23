import AppKit
import FootprintCore
import Observation

/// The state that all screens share.
@MainActor
@Observable
final class AppModel {
    enum Screen: Hashable {
        case disk(VolumeInfo.ID)
        case largeFiles
        case cleanup
        case leftovers
        case cloud
    }

    var screen: Screen? = .disk("/")
    private(set) var disks: [DiskModel] = []
    let largeFiles = LargeFilesModel()
    let cleanup = CleanupModel()
    let leftovers = LeftoversModel()
    let cloud = CloudModel()

    /// The items that the person wants to delete. The review sheet shows while this is set.
    var review: ReviewModel?
    /// The result of the last action.
    var notice: Notice?
    private(set) var deletionPolicy = DeletionPolicy(home: NSHomeDirectory())
    let access = AccessGuide()

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init() {
        refreshVolumes()
        observeSystem()
    }

    // MARK: Screens

    var screens: [Screen] {
        [.largeFiles, .cleanup, .leftovers, .cloud] + disks.map { .disk($0.id) }
    }

    var currentDisk: DiskModel? {
        guard case .disk(let id) = screen else { return nil }
        return disk(id)
    }

    func disk(_ id: VolumeInfo.ID) -> DiskModel? {
        disks.first { $0.id == id }
    }

    func title(of screen: Screen) -> String {
        switch screen {
        case .disk(let id): disk(id)?.volume.name ?? "Disk"
        case .largeFiles: "Large Files"
        case .cleanup: "Clean Up"
        case .leftovers: "Leftovers"
        case .cloud: "iCloud"
        }
    }

    func scanCurrentScreen() {
        switch screen {
        case .disk: currentDisk?.scan()
        case .largeFiles: largeFiles.disk(in: self)?.scan()
        case .cleanup: cleanup.scan(volumes: disks.map(\.volume))
        case .leftovers: leftovers.scan()
        case .cloud: cloud.scan()
        case nil: break
        }
    }

    func stopCurrentScreen() {
        switch screen {
        case .disk: currentDisk?.stop()
        case .largeFiles: largeFiles.disk(in: self)?.stop()
        case .cleanup: cleanup.stop()
        case .leftovers: leftovers.stop()
        case .cloud: cloud.stop()
        case nil: break
        }
    }

    // MARK: System

    func refreshVolumes() {
        let volumes = VolumeLister.mountedVolumes()
        disks = volumes.map { volume in
            guard let known = disk(volume.id) else { return DiskModel(volume: volume) }
            known.volume = volume
            return known
        }
        // The disk of the Large Files screen can go away.
        if disk(largeFiles.diskID) == nil { largeFiles.diskID = disks.first?.id ?? "/" }
        let home = NSHomeDirectory()
        deletionPolicy = DeletionPolicy(
            home: home, mountPoints: volumes.map(\.mountPath),
            iCloudFolders: CloudFolders.iCloudHomeFolders(home: home),
            syncedFolders: CloudFolders.dropboxFolders(home: home))
        if case .disk(let id) = screen, disk(id) == nil {
            screen = disks.first.map { .disk($0.id) }
        }
    }

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        let names = [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ]
        for name in names {
            observers.append(
                workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshVolumes() }
                })
        }
        observers.append(
            workspace.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
                MainActor.assumeIsolated { self?.access.settingsBecameActive() }
            })
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.access.appBecameActive()
                    self?.refreshVolumes()
                }
            })
    }

    // MARK: Deletion

    func startReview(_ items: [ReviewItem]) {
        guard !items.isEmpty else { return }
        review = ReviewModel(items: items, policy: deletionPolicy, volumes: disks.map(\.volume))
    }

    func perform(_ action: FileAction, on items: [ReviewItem]) async {
        let outcome = await FileActions.perform(action, on: items.map(\.path), policy: deletionPolicy)
        let completed = Set(outcome.completed)
        let size = items.filter { completed.contains($0.path) }.reduce(Int64(0)) { $0 + $1.allocated }
        review = nil

        let changed = completed.union(outcome.missing)
        for disk in disks { disk.apply(action, to: items.filter { changed.contains($0.path) }) }
        if action != .removeDownload {
            cleanup.removeItems(changed)
            leftovers.removeItems(changed)
        }
        cloud.apply(action, to: changed)
        notice = Notice(action: action, outcome: outcome, size: size)

        refreshVolumes()
        // macOS frees the blocks in the background, so look again a little later.
        Task {
            try? await Task.sleep(for: .seconds(4))
            refreshVolumes()
        }
    }
}

/// The message that shows after an action.
struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let detail: String?
    let failures: [FileActions.Failure]
    let suggestsTrash: Bool

    @MainActor
    init(action: FileAction, outcome: FileActions.Outcome, size: Int64) {
        let count = outcome.completed.count
        let items = count == 1 ? "1 item" : "\(count.formatted()) items"
        failures = outcome.failures
        suggestsTrash = action == .moveToTrash && count > 0
        guard count > 0 else {
            title = switch action {
            case .moveToTrash: "Nothing moved to the Trash"
            case .deletePermanently: "Nothing was deleted"
            case .removeDownload: "No download was removed"
            }
            detail = outcome.missing.isEmpty ? nil : "The items no longer exist."
            return
        }
        switch action {
        case .moveToTrash:
            title = "Moved \(items) to the Trash (\(size.formattedBytes))"
            detail = "The space becomes free when you empty the Trash."
        case .deletePermanently:
            title = "Deleted \(items) (\(size.formattedBytes))"
            detail = nil
        case .removeDownload:
            title = "Removed the download of \(items) (\(size.formattedBytes))"
            detail = "The files stay in iCloud. macOS downloads them again when you open them."
        }
    }

    init(title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
        failures = []
        suggestsTrash = false
    }
}
