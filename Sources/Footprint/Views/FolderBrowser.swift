import FootprintCore
import SwiftUI

/// The content of one folder, as a list and as a treemap.
struct FolderBrowser: View {
    @Environment(AppModel.self) private var model
    @Bindable var disk: DiskModel
    let tree: FileTree
    let summary: DiskModel.Summary
    @State private var hover = HoverState()

    var body: some View {
        VStack(spacing: 0) {
            PathBar(disk: disk, tree: tree)
            Divider()
            HSplitView {
                list.frame(minWidth: 300, idealWidth: 400, maxWidth: 620)
                TreemapView(disk: disk, tree: tree, hover: hover)
                    .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
            }
            statusLine
            ActionBar(count: disk.selection.count, allocated: selectedBytes) {
                Button("Show in Finder") { FileActions.showInFinder(paths(of: disk.selection)) }
                    .disabled(disk.selection.isEmpty)
                Button("Delete…") { startReview(disk.selection) }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(disk.selection.isEmpty)
            }
        }
    }

    private var list: some View {
        let total = max(1, tree.allocated(disk.folder))
        let small = tree.smallFiles(in: disk.folder)
        return List(selection: $disk.selection) {
            ForEach(disk.children, id: \.self) { node in
                NodeRow(
                    name: tree.name(of: node), path: disk.path(of: node), info: tree.info(node),
                    total: total)
            }
            if small.count > 0 {
                SmallFilesRow(count: small.count, allocated: small.allocated)
                    .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: FileTree.NodeID.self) { nodes in
            if !nodes.isEmpty {
                ItemMenu(paths: paths(of: nodes)) { startReview(nodes) }
            }
        } primaryAction: { nodes in
            if let node = nodes.first, nodes.count == 1 { disk.open(node) }
        }
        .overlay {
            if disk.children.isEmpty, small.count == 0 {
                let info = tree.info(disk.folder)
                if info.isUnreadable {
                    ContentUnavailableView(
                        "macOS Does Not Let the App Read This Folder", systemImage: "lock")
                } else if info.isDataless {
                    ContentUnavailableView(
                        "This Folder Is Only in the Cloud", systemImage: "icloud",
                        description: Text("It has no content on this Mac, so the app does not know its size."))
                } else {
                    ContentUnavailableView("Empty Folder", systemImage: "folder")
                }
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 14) {
            Text(
                "Scanned \(summary.date.formatted(date: .omitted, time: .shortened)) in \(summary.duration.formatted(.number.precision(.fractionLength(1)))) s"
            )
            if summary.sharedBytes > 0 {
                Text("\(summary.sharedBytes.formattedBytes) saved by shared copies")
                    .help("Clones and hard links look like full files in Finder, but they share the same blocks.")
            }
            if summary.unreadableCount > 0 {
                Label(
                    summary.unreadableCount == 1
                        ? "1 folder not readable" : "\(summary.unreadableCount) folders not readable",
                    systemImage: "lock")
                    .help(summary.unreadablePaths.prefix(15).joined(separator: "\n"))
            }
            Spacer()
            HoverText(hover: hover, disk: disk, tree: tree)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var selectedBytes: Int64 {
        disk.selection.reduce(0) { $0 + tree.allocated($1) }
    }

    private func paths(of nodes: Set<FileTree.NodeID>) -> [String] {
        nodes.map(disk.path(of:)).sorted()
    }

    private func startReview(_ nodes: Set<FileTree.NodeID>) {
        model.startReview(
            nodes.map {
                ReviewItem(
                    path: disk.path(of: $0), allocated: tree.allocated($0), scanDate: summary.date)
            })
    }
}

/// The path and the size of the rectangle under the pointer.
private struct HoverText: View {
    let hover: HoverState
    let disk: DiskModel
    let tree: FileTree

    var body: some View {
        if let node = hover.node {
            Text("\(disk.path(of: node).abbreviatedPath) · \(tree.allocated(node).formattedBytes)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Where the person is. Each step is a button.
private struct PathBar: View {
    let disk: DiskModel
    let tree: FileTree

    var body: some View {
        HStack(spacing: 8) {
            Button("Enclosing Folder", systemImage: "chevron.up") { disk.openParent() }
                .labelStyle(.iconOnly)
                .disabled(!disk.canOpenParent)
                .help("Open the enclosing folder")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let steps = tree.ancestry(of: disk.folder)
                    ForEach(steps, id: \.self) { node in
                        if node != .root {
                            Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                        }
                        Button(node == .root ? disk.volume.name : tree.name(of: node)) { disk.open(node) }
                            .buttonStyle(.plain)
                            .fontWeight(node == disk.folder ? .semibold : .regular)
                            .foregroundStyle(node == disk.folder ? .primary : .secondary)
                    }
                }
            }
            .defaultScrollAnchor(.trailing)
            SizeText(tree.allocated(disk.folder)).fontWeight(.semibold)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct NodeRow: View {
    let name: String
    let path: String
    let info: FileTree.Info
    let total: Int64

    var body: some View {
        HStack(spacing: 8) {
            FileIcon(path: path)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    if info.isUnreadable {
                        Image(systemName: "lock")
                            .foregroundStyle(.secondary)
                            .help("macOS does not let the app read this folder.")
                    }
                    if info.isDirectory, info.isDataless {
                        Image(systemName: "icloud")
                            .foregroundStyle(.secondary)
                            .help("This folder is only in the cloud. The app does not know its size.")
                    }
                    if info.cloudOnly > 0 {
                        Label(info.cloudOnly.formattedBytes, systemImage: "icloud")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("\(info.cloudOnly.formattedBytes) is only in the cloud and uses no space here.")
                    }
                    if info.shared >= 1_000_000 {
                        Label(info.shared.formattedBytes, systemImage: "square.on.square")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(
                                "\(info.shared.formattedBytes) more is shared with copies in another place. The app counts shared blocks only once."
                            )
                    }
                }
                ShareBar(fraction: Double(info.allocated) / Double(total), isFolder: info.isDirectory)
            }
            SizeText(info.allocated)
                .frame(minWidth: 64, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .opacity(info.isDirectory && !info.isPackage ? 1 : 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct SmallFilesRow: View {
    let count: Int
    let allocated: Int64

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.doc").frame(width: 16)
            Text(count == 1 ? "1 small file" : "\(count.formatted()) small files")
            Spacer()
            SizeText(allocated)
            Image(systemName: "chevron.right").font(.caption2).opacity(0)
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar that shows the item's share of its folder.
private struct ShareBar: View {
    let fraction: Double
    let isFolder: Bool

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Theme.track)
            Capsule()
                .fill(isFolder ? Theme.folder : Theme.file)
                .frame(width: fraction > 0 ? max(2, geometry.size.width * min(1, fraction)) : 0)
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
