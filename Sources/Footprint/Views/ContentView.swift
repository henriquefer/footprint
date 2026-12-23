import FootprintCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            VStack(spacing: 0) {
                if let step = model.access.step { AccessBanner(guide: model.access, step: step) }
                if let notice = model.notice { NoticeBanner(notice: notice) }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(model.screen.map(model.title(of:)) ?? "Footprint")
        }
        .sheet(item: $model.review) { review in
            ReviewSheet(review: review)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.screen {
        case .disk(let id):
            if let disk = model.disk(id) { DiskView(disk: disk).id(id) }
        case .largeFiles: LargeFilesView()
        case .cleanup: CleanupView()
        case .leftovers: LeftoversView()
        case .cloud: CloudView()
        case nil: ContentUnavailableView("Select a Disk", systemImage: "internaldrive")
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.screen) {
            Section("Find Space") {
                Label("Large Files", systemImage: "doc.badge.ellipsis").tag(AppModel.Screen.largeFiles)
                Label("Clean Up", systemImage: "sparkles").tag(AppModel.Screen.cleanup)
                Label("Leftovers", systemImage: "puzzlepiece.extension").tag(AppModel.Screen.leftovers)
                Label("iCloud", systemImage: "icloud").tag(AppModel.Screen.cloud)
            }
            Section("Disks") {
                ForEach(model.disks) { disk in
                    DiskRow(disk: disk).tag(AppModel.Screen.disk(disk.id))
                }
            }
        }
    }
}

private struct DiskRow: View {
    let disk: DiskModel

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(disk.volume.name)
                    .lineLimit(1)
                UsageBar(fraction: Double(disk.volume.used) / Double(max(1, disk.volume.capacity)))
                Text("\(disk.volume.free.formattedBytes) free")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } icon: {
            if disk.isScanning {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: disk.volume.symbolName)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct UsageBar: View {
    /// The background is a strong color when the row is selected.
    @Environment(\.backgroundProminence) private var prominence
    let fraction: Double

    var body: some View {
        let color = prominence == .increased ? Color.white : Theme.folder
        GeometryReader { geometry in
            Capsule().fill(color.opacity(0.25))
            Capsule().fill(color).frame(width: geometry.size.width * min(1, max(0, fraction)))
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

private struct AccessBanner: View {
    let guide: AccessGuide
    let step: AccessGuide.Step

    var body: some View {
        Banner(symbolName: "lock.shield", color: Theme.warning) {
            Text(title).fontWeight(.medium)
            Text(message).foregroundStyle(.secondary)
        } actions: {
            switch step {
            case .turnOn:
                Button("Open Settings") { guide.openSettings() }
            case .reopen:
                Button("Open Settings") { guide.openSettings() }
                Button("Reopen Footprint") { guide.reopenApp() }
            case .reset:
                Button("Reset Permission") { Task { await guide.reset() } }
            }
            CloseButton { guide.hide() }
        }
    }

    private var title: String {
        switch step {
        case .turnOn: "Footprint needs Full Disk Access to show everything"
        case .reopen: "Reopen Footprint after you turn on Full Disk Access"
        case .reset: "macOS still gives no access to Footprint"
        }
    }

    private var message: String {
        switch step {
        case .turnOn:
            "Without it, macOS hides the Trash, Mail and other folders. Turn on Footprint in Privacy & Security > Full Disk Access."
        case .reopen:
            "macOS can wait with the access until the app starts again. If Footprint is not in the list, add it with the + button."
        case .reset:
            "The permission can be for an earlier version of the app, or for some folders only. Reset it, then turn on full access again."
        }
    }
}

private struct NoticeBanner: View {
    @Environment(AppModel.self) private var model
    let notice: Notice

    var body: some View {
        let hasFailures = !notice.failures.isEmpty
        Banner(
            symbolName: hasFailures ? "exclamationmark.triangle" : "checkmark.circle",
            color: hasFailures ? Theme.warning : Theme.good
        ) {
            Text(notice.title)
                .fontWeight(.medium)
            if let detail = notice.detail {
                Text(detail).foregroundStyle(.secondary)
            }
            if let first = notice.failures.first {
                let name = "“\((first.path as NSString).lastPathComponent)”"
                let count = notice.failures.count
                let items = count == 1 ? name : "\(count.formatted()) items, such as \(name)"
                Text("Not done: \(items). \(first.message)")
                    .foregroundStyle(.secondary)
                    .help(notice.failures.map { "\($0.path): \($0.message)" }.joined(separator: "\n"))
            }
        } actions: {
            if hasFailures {
                Button("Show in Finder") { FileActions.showInFinder(notice.failures.map(\.path)) }
            }
            if notice.suggestsTrash {
                Button("Review Trash") {
                    model.screen = .cleanup
                    model.scanCurrentScreen()
                    model.notice = nil
                }
            }
            CloseButton { model.notice = nil }
        }
    }
}

private struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Close", systemImage: "xmark")
                .labelStyle(.iconOnly)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }
}

private struct Banner<Message: View, Actions: View>: View {
    let symbolName: String
    let color: Color
    @ViewBuilder let message: Message
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            // Do not fix the height of this text: the window then becomes taller than the screen.
            VStack(alignment: .leading, spacing: 2) { message }
                .lineLimit(2)
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(color.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
    }
}
