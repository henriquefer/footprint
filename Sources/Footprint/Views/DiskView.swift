import FootprintCore
import SwiftUI

/// One disk: how its space is used, and a browser for its folders.
struct DiskView: View {
    @Environment(AppModel.self) private var model
    let disk: DiskModel

    var body: some View {
        VStack(spacing: 0) {
            DiskHeader(disk: disk)
            Divider()
            content
        }
        .task { await disk.loadUsage() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if disk.isScanning {
                    Button("Stop", systemImage: "stop.circle") { disk.stop() }
                } else {
                    Button("Scan", systemImage: "arrow.clockwise") { disk.scan() }
                        .help("Scan this disk again")
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch disk.state {
        case .idle:
            StartView(
                title: "See What Uses the Space",
                message: """
                    The scan reads file sizes only. It does not change files and does not download \
                    anything from iCloud.
                    """,
                symbolName: disk.volume.symbolName, buttonTitle: "Scan “\(disk.volume.name)”"
            ) { disk.scan() }
        case .scanning(let progress):
            ScanProgressView(disk: disk, progress: progress)
        case .failed(let message):
            ContentUnavailableView {
                Label("The Scan Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { disk.scan() }
            }
        case .ready(let summary):
            if let tree = disk.tree {
                FolderBrowser(disk: disk, tree: tree, summary: summary)
            }
        }
    }
}

private struct DiskHeader: View {
    let disk: DiskModel
    @State private var showsSnapshots = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(disk.volume.free.formattedBytes) free")
                    .font(.title2.weight(.semibold))
                Text("of \(disk.volume.capacity.formattedBytes)")
                    .foregroundStyle(.secondary)
                Spacer()
                if !disk.snapshots.isEmpty {
                    Button(
                        disk.snapshots.count == 1 ? "1 Snapshot" : "\(disk.snapshots.count) Snapshots",
                        systemImage: "clock.arrow.circlepath"
                    ) { showsSnapshots = true }
                    .popover(isPresented: $showsSnapshots, arrowEdge: .bottom) {
                        SnapshotList(disk: disk)
                    }
                }
                Text(disk.volume.fileSystem)
                    .foregroundStyle(.secondary)
            }
            StorageBar(
                segments: disk.segments, capacity: disk.volume.capacity, free: disk.volume.free)
            if disk.volume.purgeable > 0 {
                Text(
                    """
                    macOS can free up to \(disk.volume.purgeable.formattedBytes) more by itself when an \
                    app needs space. Finder counts this space as available.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
        }
        .padding(16)
    }
}

private struct ScanProgressView: View {
    let disk: DiskModel
    let progress: ScanProgress

    var body: some View {
        VStack(spacing: 12) {
            Text("Scanning “\(disk.volume.name)”").font(.headline)
            // The used space of the volume is only an estimate of the total, so stop before the end.
            ProgressView(value: min(0.99, Double(progress.allocated) / Double(max(1, expected))))
                .frame(width: 320)
            Text("\(progress.itemCount.formatted()) items, \(progress.allocated.formattedBytes)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(currentPath.abbreviatedPath)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 420)
            Button("Stop") { disk.stop() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var currentPath: String {
        guard progress.currentPath.hasPrefix(PathTools.dataVolume + "/") else { return progress.currentPath }
        return String(progress.currentPath.dropFirst(PathTools.dataVolume.count))
    }

    private var expected: Int64 {
        disk.usage?.volumes.first { $0.deviceID == disk.volume.deviceID }?.used ?? disk.volume.used
    }
}

/// Snapshots keep deleted files, so they often explain why a deletion frees nothing.
private struct SnapshotList: View {
    let disk: DiskModel
    /// The snapshot that waits for the second click. A dialog can close the popover, so the row asks.
    @State private var confirming: LocalSnapshot.ID?
    @State private var deleting: LocalSnapshot.ID?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Snapshots on “\(disk.volume.name)”").font(.headline)
            Text(explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(disk.snapshots) { snapshot in row(snapshot) }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        // A popover does not grow with its content, so keep space for the confirmation in a row.
        .frame(width: 400, height: 300)
    }

    private var explanation: String {
        let origins = Set(disk.snapshots.map(\.origin))
        var text = "A snapshot keeps files that you deleted. Their space becomes free when the snapshot goes away."
        if origins.contains(.timeMachine) {
            text += " macOS deletes hourly Time Machine snapshots after 24 hours, or earlier when space is low. It keeps the snapshot of the last backup until it needs the space."
        }
        if origins.contains(.timeMachineBackup) {
            text += " The backups in this list are your Time Machine backups. Manage them in Time Machine."
        }
        return text
    }

    private func row(_ snapshot: LocalSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(of: snapshot))
                    if let date = snapshot.date {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if deleting == snapshot.id {
                    ProgressView().controlSize(.small)
                } else if snapshot.origin == .timeMachine, confirming != snapshot.id {
                    Button("Delete…") { confirming = snapshot.id }
                        .disabled(deleting != nil)
                }
            }
            if confirming == snapshot.id { confirmation(of: snapshot) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func confirmation(of snapshot: LocalSnapshot) -> some View {
        Text("Files that only this snapshot keeps are lost. macOS deletes the snapshots of this date on all disks. You cannot undo this.")
            .font(.callout)
            .foregroundStyle(Theme.warning)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            Button("Cancel") { confirming = nil }
            Button("Delete", role: .destructive) { delete(snapshot) }
        }
    }

    private func title(of snapshot: LocalSnapshot) -> String {
        switch snapshot.origin {
        case .timeMachine: "Time Machine"
        case .timeMachineBackup: "Time Machine backup"
        case .systemUpdate: "macOS update"
        case .other: snapshot.name
        }
    }

    private func delete(_ snapshot: LocalSnapshot) {
        confirming = nil
        deleting = snapshot.id
        errorMessage = nil
        Task {
            do {
                try await disk.delete(snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
            deleting = nil
        }
    }
}
