import FootprintCore
import SwiftUI

/// Data that is normally safe or useful to delete, with an explanation for each kind.
struct CleanupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.cleanup
        SearchContainer(search: state.search, runningTitle: "Looking for files to clean…") {
            StartView(
                title: "Clean Up",
                message: "Find caches, old installers, developer data, device backups and the Trash of every disk. You choose what to delete.",
                symbolName: "sparkles", buttonTitle: "Find Files"
            ) { model.scanCurrentScreen() }
        } content: { report in
            CleanupList(state: state, report: report)
        }
        .toolbar {
            Button("Search Again", systemImage: "arrow.clockwise") { model.scanCurrentScreen() }
                .disabled(state.search.isRunning)
        }
    }
}

private struct CleanupList: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: CleanupModel
    let report: CleanupReport
    @State private var expanded: Set<CleanupCategory.ID> = []

    var body: some View {
        let selected = state.selectedItems
        VStack(spacing: 0) {
            List {
                ForEach(CleanupCategory.Section.allCases, id: \.self) { section in
                    let categories = report.categories.filter { $0.section == section }
                    if !categories.isEmpty {
                        Section(section.rawValue) {
                            ForEach(categories) { category in
                                DisclosureGroup(isExpanded: isExpanded(category.id)) {
                                    ForEach(category.items) { item in
                                        CleanupItemRow(item: item, selection: $state.selection) {
                                            model.startReview([state.reviewItem(item, in: category)])
                                        }
                                    }
                                } label: {
                                    CleanupCategoryRow(category: category, selection: $state.selection)
                                }
                            }
                        }
                    }
                }
                if !report.unreadablePaths.isEmpty {
                    UnreadableNote(paths: report.unreadablePaths)
                }
            }
            .listStyle(.inset)
            .overlay {
                if report.categories.isEmpty {
                    ContentUnavailableView("Nothing to Clean", systemImage: "checkmark.circle")
                }
            }
            ActionBar(count: selected.count, allocated: selected.reduce(0) { $0 + $1.allocated }) {
                Button("Select Safe Items") { state.selectSafeItems() }
                    .help("Selects only data that apps create again by themselves.")
                Button("Select None") { state.selection = [] }
                    .disabled(state.selection.isEmpty)
                Button("Delete…") { model.startReview(selected) }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selected.isEmpty)
            }
        }
    }

    private func isExpanded(_ id: CleanupCategory.ID) -> Binding<Bool> {
        Binding {
            expanded.contains(id)
        } set: { isExpanded in
            if isExpanded { expanded.insert(id) } else { expanded.remove(id) }
        }
    }
}

private struct CleanupCategoryRow: View {
    let category: CleanupCategory
    @Binding var selection: Set<String>

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            GroupCheckbox(title: category.title, ids: category.items.map(\.id), selection: $selection)
            Image(systemName: category.symbolName)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(category.title).fontWeight(.medium)
                    Badge(title: category.risk.title, color: category.risk.color)
                }
                Text(category.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            SizeText(category.allocated).fontWeight(.medium)
        }
        .padding(.vertical, 5)
    }
}

private struct CleanupItemRow: View {
    let item: CleanupItem
    @Binding var selection: Set<String>
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            GroupCheckbox(title: item.name, ids: [item.id], selection: $selection)
            FileIcon(path: item.path)
            Text(item.name).lineLimit(1).truncationMode(.middle)
            Text(item.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 12)
            SizeText(item.allocated).foregroundStyle(.secondary)
        }
        .padding(.leading, 24)
        .help(item.path)
        .contextMenu { ItemMenu(paths: [item.path], delete: delete) }
    }
}

/// Tells which folders were not readable, so that a missing result is not a surprise.
struct UnreadableNote: View {
    let paths: [String]

    var body: some View {
        Label {
            Text(
                paths.count == 1
                    ? "1 folder was not readable. Give the app Full Disk Access to include it."
                    : "\(paths.count) folders were not readable. Give the app Full Disk Access to include them.")
        } icon: {
            Image(systemName: "lock")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .help(paths.prefix(20).joined(separator: "\n"))
    }
}

extension CleanupRisk {
    var title: String {
        switch self {
        case .safe: "Safe"
        case .slowToRestore: "Slow to restore"
        case .review: "Look first"
        }
    }

    var color: Color {
        switch self {
        case .safe: Theme.good
        case .slowToRestore: .secondary
        case .review: Theme.warning
        }
    }
}
