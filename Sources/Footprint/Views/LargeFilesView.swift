import FootprintCore
import SwiftUI

/// The files that use the most space on a disk.
struct LargeFilesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.largeFiles
        if let disk = state.disk(in: model) {
            VStack(spacing: 0) {
                LargeFilesFilter(state: state)
                Divider()
                if let tree = disk.tree, !disk.isScanning {
                    LargeFilesTable(state: state, disk: disk, tree: tree)
                } else if case .scanning(let progress) = disk.state {
                    VStack(spacing: 12) {
                        Text("Scanning “\(disk.volume.name)”").font(.headline)
                        ProgressView()
                        Text("\(progress.itemCount.formatted()) items")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Stop") { disk.stop() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    StartView(
                        title: "Find Large Files",
                        message: "The list shows the real size on the disk. Files that are only in iCloud are not in the list, because they use no space here.",
                        symbolName: "doc.badge.ellipsis", buttonTitle: "Scan “\(disk.volume.name)”"
                    ) { disk.scan() }
                }
            }
        }
    }
}

private struct LargeFilesFilter: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: LargeFilesModel

    var body: some View {
        HStack(spacing: 12) {
            Picker("Disk", selection: $state.diskID) {
                ForEach(model.disks) { Text($0.volume.name).tag($0.id) }
            }
            Picker("Larger Than", selection: $state.minimumSize) {
                ForEach(LargeFilesModel.sizes, id: \.self) { Text($0.formattedBytes).tag($0) }
            }
            Picker("Kind", selection: $state.category) {
                Text("All Kinds").tag(FileCategory?.none)
                Divider()
                ForEach(FileCategory.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Picker("Last Used", selection: $state.age) {
                ForEach(LargeFilesModel.Age.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .onChange(of: [state.diskID, "\(state.minimumSize)", "\(state.age)", state.category?.rawValue]) {
            state.selection = []
        }
    }
}

private struct LargeFilesTable: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: LargeFilesModel
    let disk: DiskModel
    let tree: FileTree

    var body: some View {
        let files = state.files(in: tree)
        let selected = files.filter { state.selection.contains($0.id) }
        VStack(spacing: 0) {
            Table(files, selection: $state.selection, sortOrder: $state.sortOrder) {
                TableColumn("Name", value: \.name) { file in
                    HStack(spacing: 6) {
                        FileIcon(path: file.path)
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        if !model.deletionPolicy.allowsDeletion(of: disk.path(of: file.node)) {
                            Image(systemName: "lock")
                                .foregroundStyle(.secondary)
                                .help("macOS needs this file. You cannot delete it here.")
                        }
                    }
                    .help(disk.path(of: file.node))
                }
                .width(min: 160, ideal: 260)
                TableColumn("Folder", value: \.path) { file in
                    Text(disk.path(of: file.node).parentPath.abbreviatedPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .width(min: 120, ideal: 240)
                TableColumn("Kind", value: \.category.rawValue) { file in
                    Text(file.category.rawValue).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 70, ideal: 110)
                TableColumn("Last Used", value: \.lastUsedOrder) { file in
                    Text(file.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? "–")
                        .foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 110)
                TableColumn("On Disk", value: \.allocated) { file in
                    SizeText(file.allocated).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 80)
            }
            .contextMenu(forSelectionType: LargeFile.ID.self) { ids in
                if !ids.isEmpty {
                    let chosen = files.filter { ids.contains($0.id) }
                    Button("Show in Disk View") { show(chosen.first?.node) }
                    ItemMenu(paths: paths(of: chosen)) { startReview(chosen) }
                }
            } primaryAction: { ids in
                FileActions.showInFinder(paths(of: files.filter { ids.contains($0.id) }))
            }
            .overlay {
                if files.isEmpty {
                    ContentUnavailableView(
                        "No Files Match", systemImage: "magnifyingglass",
                        description: Text("Choose a smaller size or another filter."))
                }
            }
            ActionBar(count: selected.count, allocated: selected.reduce(0) { $0 + $1.allocated }) {
                Text("\(title(for: files.count)), \(files.reduce(Int64(0)) { $0 + $1.allocated }.formattedBytes)")
                    .foregroundStyle(.secondary)
                Button("Show in Finder") { FileActions.showInFinder(paths(of: selected)) }
                    .disabled(selected.isEmpty)
                Button("Delete…") { startReview(selected) }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selected.isEmpty)
            }
        }
        .searchable(text: $state.searchText, prompt: "Name or folder")
    }

    private func show(_ node: FileTree.NodeID?) {
        guard let node else { return }
        disk.show(node)
        model.screen = .disk(disk.id)
    }

    private func title(for count: Int) -> String {
        if count >= LargeFilesModel.limit { return "The \(count.formatted()) largest files" }
        return count == 1 ? "1 file" : "\(count) files"
    }

    private func paths(of files: [LargeFile]) -> [String] {
        files.map { disk.path(of: $0.node) }.sorted()
    }

    private func startReview(_ files: [LargeFile]) {
        model.startReview(
            files.map {
                ReviewItem(path: disk.path(of: $0.node), allocated: $0.allocated, scanDate: disk.scanDate)
            })
    }
}

extension LargeFile {
    var lastUsedOrder: Date { lastUsed ?? .distantPast }
}
