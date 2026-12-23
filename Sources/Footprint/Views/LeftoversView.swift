import FootprintCore
import SwiftUI

/// Files of apps that are no longer installed.
struct LeftoversView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.leftovers
        SearchContainer(search: state.search, runningTitle: "Comparing files with your apps…") {
            StartView(
                title: "Leftovers",
                message: "When you delete an app, its settings, caches and data stay on the disk. This search finds files that belong to no installed app. If you keep apps on external disks, connect them first.",
                symbolName: "puzzlepiece.extension", buttonTitle: "Find Leftovers"
            ) { model.scanCurrentScreen() }
        } content: { report in
            LeftoversList(state: state, report: report)
        }
        .toolbar {
            Button("Search Again", systemImage: "arrow.clockwise") { model.scanCurrentScreen() }
                .disabled(state.search.isRunning)
        }
    }
}

private struct LeftoversList: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: LeftoversModel
    let report: LeftoverReport
    @State private var expanded: Set<LeftoverGroup.ID> = []

    var body: some View {
        let selected = state.selectedItems
        VStack(spacing: 0) {
            List {
                ForEach(state.groups) { group in
                    DisclosureGroup(isExpanded: isExpanded(group.id)) {
                        ForEach(group.items) { item in
                            LeftoverItemRow(item: item, selection: $state.selection) {
                                model.startReview([state.reviewItem(item)])
                            }
                        }
                    } label: {
                        LeftoverGroupRow(group: group, selection: $state.selection)
                    }
                }
                if !report.unreadablePaths.isEmpty {
                    UnreadableNote(paths: report.unreadablePaths)
                }
            }
            .listStyle(.inset)
            .overlay {
                if state.groups.isEmpty {
                    ContentUnavailableView(
                        "No Leftovers Found", systemImage: "checkmark.circle",
                        description: Text(
                            state.uncertainCount > 0
                                ? "Turn on “Show uncertain items” to see \(state.uncertainCount) more." : ""))
                }
            }
            ActionBar(count: selected.count, allocated: selected.reduce(0) { $0 + $1.allocated }) {
                Toggle("Show uncertain items (\(state.uncertainCount))", isOn: $state.showsUncertain)
                    .help("These folders have a name that matches no app. Many belong to tools that still use them.")
                Button("Select Items of Deleted Apps") { state.selectCertainItems() }
                    .help("Selects only files whose app and developer are not on this Mac.")
                Button("Select None") { state.selection = [] }
                    .disabled(state.selection.isEmpty)
                Button("Delete…") { model.startReview(selected) }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selected.isEmpty)
            }
        }
    }

    private func isExpanded(_ id: LeftoverGroup.ID) -> Binding<Bool> {
        Binding {
            expanded.contains(id)
        } set: { isExpanded in
            if isExpanded { expanded.insert(id) } else { expanded.remove(id) }
        }
    }
}

private struct LeftoverGroupRow: View {
    let group: LeftoverGroup
    @Binding var selection: Set<String>

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            GroupCheckbox(title: group.name, ids: group.items.map(\.id), selection: $selection)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(group.name).fontWeight(.medium)
                    Badge(title: group.confidence.title, color: group.confidence.color)
                }
                Text(group.reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Text(group.items.count == 1 ? "1 item" : "\(group.items.count) items")
                .foregroundStyle(.secondary)
            SizeText(group.allocated)
                .fontWeight(.medium)
                .frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

private struct LeftoverItemRow: View {
    let item: LeftoverItem
    @Binding var selection: Set<String>
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            GroupCheckbox(title: item.path, ids: [item.id], selection: $selection)
            FileIcon(path: item.path)
            Text(item.path.abbreviatedPath).lineLimit(1).truncationMode(.middle)
            if item.isSystemWide {
                Image(systemName: "person.badge.key")
                    .foregroundStyle(.secondary)
                    .help("The deletion of this item needs an administrator.")
            }
            Spacer(minLength: 12)
            Text(item.location.rawValue)
                .font(.callout)
                .foregroundStyle(.secondary)
            SizeText(item.allocated)
                .foregroundStyle(.secondary)
                .frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.leading, 24)
        .contextMenu { ItemMenu(paths: [item.path], delete: delete) }
    }
}

extension LeftoverConfidence {
    var title: String {
        switch self {
        case .high: "App not installed"
        case .medium: "Probably not installed"
        case .low: "Uncertain"
        }
    }

    var color: Color {
        switch self {
        case .high: Theme.good
        case .medium: Theme.warning
        case .low: .secondary
        }
    }
}
