import FootprintCore
import SwiftUI

/// What the cloud folders really use on this Mac, and a way to free that space without a deletion.
struct CloudView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.cloud
        SearchContainer(search: state.search, runningTitle: "Measuring your cloud folders…") {
            StartView(
                title: "iCloud and Other Cloud Folders",
                message: "Finder shows the full size of files that are only in iCloud. Here you see which files really use space on this Mac, and you can remove their download without a deletion.",
                symbolName: "icloud", buttonTitle: "Measure Cloud Folders"
            ) { model.scanCurrentScreen() }
        } content: { report in
            if report.folders.isEmpty {
                ContentUnavailableView(
                    "No Cloud Folders", systemImage: "icloud.slash",
                    description: Text("iCloud Drive is off, or the app has no permission to read it."))
            } else {
                CloudContent(state: state)
            }
        }
        .toolbar {
            Button("Measure Again", systemImage: "arrow.clockwise") { model.scanCurrentScreen() }
                .disabled(state.search.isRunning)
        }
    }
}

private struct CloudContent: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: CloudModel

    var body: some View {
        let selected = state.selectedFiles
        let removable = selected.filter(\.canRemoveDownload)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(state.local.formattedBytes) on this Mac")
                        .font(.title2.weight(.semibold))
                    Text("\(state.cloudOnly.formattedBytes) only in the cloud")
                        .foregroundStyle(.secondary)
                }
                let rows = VStack(spacing: 6) { ForEach(state.folders) { CloudFolderRow(folder: $0) } }
                if state.folders.count > 5 {
                    ScrollView { rows }.frame(height: 130)
                } else {
                    rows
                }
            }
            .padding(16)
            Divider()
            files
            ActionBar(count: selected.count, allocated: selected.reduce(0) { $0 + $1.allocated }) {
                if removable.count < selected.count {
                    Text("Use Finder or the service's own app for files outside iCloud.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Button("Show in Finder") { FileActions.showInFinder(selected.map(\.path)) }
                    .disabled(selected.isEmpty)
                Button("Delete…") { startReview(selected) }
                    .disabled(selected.isEmpty)
                Button("Remove Download") { removeDownloads(removable) }
                    .buttonStyle(.borderedProminent)
                    .disabled(removable.isEmpty)
                    .help("Frees the space on this Mac. The files stay in iCloud.")
            }
        }
    }

    private var files: some View {
        let files = state.files
        return Table(files, selection: $state.selection, sortOrder: $state.sortOrder) {
            TableColumn("Downloaded File", value: \.name) { file in
                HStack(spacing: 6) {
                    FileIcon(path: file.path)
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                }
                .help(file.path)
            }
            .width(min: 180, ideal: 320)
            TableColumn("Cloud Folder", value: \.folder.name) { file in
                Text(file.folder.name).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 100, ideal: 160)
            TableColumn("Last Used", value: \.lastUsedOrder) { file in
                Text(file.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? "–")
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)
            TableColumn("On This Mac", value: \.allocated) { file in
                SizeText(file.allocated).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 80, ideal: 90)
        }
        .contextMenu(forSelectionType: CloudModel.File.ID.self) { ids in
            if !ids.isEmpty {
                let chosen = files.filter { ids.contains($0.id) }
                Button("Remove Download") { removeDownloads(chosen.filter(\.canRemoveDownload)) }
                    .disabled(!chosen.contains(where: \.canRemoveDownload))
                ItemMenu(paths: chosen.map(\.path)) { startReview(chosen) }
            }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView(
                    "No Large Downloads", systemImage: "checkmark.icloud",
                    description: Text("No downloaded cloud file is larger than 1 MB."))
            }
        }
    }

    private func startReview(_ files: [CloudModel.File]) {
        model.startReview(items(for: files))
    }

    private func removeDownloads(_ files: [CloudModel.File]) {
        Task { await model.perform(.removeDownload, on: items(for: files)) }
    }

    private func items(for files: [CloudModel.File]) -> [ReviewItem] {
        files.map(state.reviewItem)
    }
}

private struct CloudFolderRow: View {
    let folder: CloudModel.Folder

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.source.service == .thirdParty ? "folder" : "icloud")
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(folder.source.name).lineLimit(1)
            Spacer()
            if folder.isUnreadable {
                Label("Not readable", systemImage: "lock").foregroundStyle(.secondary)
            } else {
                Text("\(folder.local.formattedBytes) here").monospacedDigit()
                Text("\(folder.cloudOnly.formattedBytes) in the cloud")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 140, alignment: .trailing)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
