import FootprintCore
import SwiftUI

/// The last step before a deletion: what goes away, what it frees and what else happens.
struct ReviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let review: ReviewModel
    @State private var confirmsDeletion = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            List(review.rows) { ReviewRow(row: $0) }
                .listStyle(.inset)
                .frame(minHeight: 160)
            Divider()
            footer
        }
        .frame(width: 620, height: 480)
        .task { await review.measure() }
        .confirmationDialog(
            "Delete \(itemCount) permanently?", isPresented: $confirmsDeletion
        ) {
            Button("Delete Permanently", role: .destructive) { start(.deletePermanently) }
        } message: {
            Text("You cannot undo this. The items do not go to the Trash.")
        }
    }

    private var itemCount: String {
        review.allowed.count == 1 ? "1 item" : "\(review.allowed.count) items"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Delete \(itemCount)?").font(.title3.weight(.semibold))
            HStack(spacing: 6) {
                Text("On the disk: \(review.allocated.formattedBytes).")
                if let reclaimable = review.reclaimable {
                    Text("Deletion frees at least \(reclaimable.formattedBytes).")
                } else {
                    Text("Measuring the space that you get back…")
                    ProgressView().controlSize(.mini)
                }
            }
            .foregroundStyle(.secondary)
            if let reclaimable = review.reclaimable, reclaimable < review.allocated * 95 / 100 {
                Text("The rest can stay in use, because a copy, a hard link or a snapshot can share the same blocks.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if review.hasSyncedItems { cloudNote }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cloudNote: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "icloud")
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            Text("Some items sync with the cloud. If you delete them here, they disappear from all your devices.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !review.iCloudItems.isEmpty {
                Button("Remove Download Only") { start(.removeDownload) }
                    .help("Frees the space on this Mac and keeps the files in iCloud.")
                    .disabled(review.isWorking)
            }
        }
        .font(.callout)
        .padding(10)
        .background(Theme.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if review.isWorking {
                ProgressView().controlSize(.small)
                Text("Working…").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Delete Permanently…", role: .destructive) { confirmsDeletion = true }
                .disabled(review.allowed.isEmpty)
            if review.canMoveToTrash {
                Button("Move to Trash") { start(.moveToTrash) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .disabled(review.isWorking)
        .padding(16)
    }

    private func start(_ action: FileAction) {
        Task { await review.perform(action, in: model) }
    }
}

private struct ReviewRow: View {
    let row: ReviewModel.Row

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(path: row.item.path, size: 24)
                .opacity(row.isBlocked ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.name).lineLimit(1).truncationMode(.middle)
                Text((row.item.title == nil ? row.item.path.parentPath : row.item.path).abbreviatedPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let message = row.message {
                    Label(message, systemImage: row.isBlocked ? "lock" : "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(row.isBlocked ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.warning))
                }
                if row.hasChanged, !row.isBlocked {
                    Label("Changed after the scan. Check it before you delete it.", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                }
            }
            Spacer()
            SizeText(row.item.allocated)
                .foregroundStyle(row.isBlocked ? .tertiary : .primary)
        }
        .padding(.vertical, 3)
        .help(row.item.path)
    }
}

extension ReviewModel.Row {
    /// Tells the person what is special about the item.
    var message: String? {
        switch verdict {
        case .allowed: nil
        case .caution(let caution):
            switch caution {
            case .syncedWithCloud: "Also disappears from the cloud and from your other devices."
            case .personalLibrary: "Can contain personal data that exists nowhere else."
            case .deviceBackup: "Can be the only backup of your iPhone or iPad."
            case .ownedByApple: "Belongs to macOS or an Apple app."
            case .temporaryData: "Apps that are open can use this item now."
            case .sharedByAllUsers: "All users of this Mac share this item."
            }
        case .blocked(let block):
            switch block {
            case .systemFile: "Skipped: part of macOS."
            case .requiredFolder: "Skipped: macOS needs this folder. Delete items inside it."
            case .volumeRoot: "Skipped: this is a whole disk."
            case .insidePackage(let name): "Skipped: part of “\(name)”."
            case .invalidPath: "Skipped: the path is not valid."
            }
        }
    }
}
