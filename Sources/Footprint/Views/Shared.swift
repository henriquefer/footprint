import FootprintCore
import SwiftUI

/// The bar at the bottom of each screen. It shows what is selected and what can happen to it.
struct ActionBar<Actions: View>: View {
    let count: Int
    let allocated: Int64
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 12) {
            if count == 0 {
                Text("Nothing selected").foregroundStyle(.secondary)
            } else {
                Text("\(count) selected").fontWeight(.medium)
                Text(allocated.formattedBytes)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            actions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// The start page of a screen that has no result yet.
struct StartView: View {
    let title: String
    let message: String
    let symbolName: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbolName)
        } description: {
            Text(message).frame(maxWidth: 440)
        } actions: {
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows a search while it runs, its error, or its start page. Then shows the result.
struct SearchContainer<Output: Sendable, Start: View, Content: View>: View {
    let search: ScanTask<Output>
    let runningTitle: String
    @ViewBuilder let start: Start
    @ViewBuilder let content: (Output) -> Content

    var body: some View {
        switch search.state {
        case .running(let fraction):
            VStack(spacing: 12) {
                Text(runningTitle).font(.headline)
                ProgressView(value: fraction).frame(width: 280)
                Button("Stop") { search.stop() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView(
                "The Search Failed", systemImage: "exclamationmark.triangle", description: Text(message))
        case .idle, .finished:
            if let output = search.output { content(output) } else { start }
        }
    }
}

/// A checkbox for a group: off, on, or mixed when only some items are selected.
struct GroupCheckbox: View {
    let title: String
    let ids: [String]
    @Binding var selection: Set<String>

    var body: some View {
        let selected = ids.count { selection.contains($0) }
        Button {
            if selected == ids.count {
                selection.subtract(ids)
            } else {
                selection.formUnion(ids)
            }
        } label: {
            Image(
                systemName: selected == 0
                    ? "square" : (selected == ids.count ? "checkmark.square.fill" : "minus.square.fill"))
                .font(.system(size: 15))
                .foregroundStyle(selected == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Select \(title)")
        .accessibilityValue(selected == 0 ? "Off" : (selected == ids.count ? "On" : "Mixed"))
    }
}

/// A small label with a color and words. The color alone never carries the meaning.
struct Badge: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct SizeText: View {
    let bytes: Int64

    init(_ bytes: Int64) { self.bytes = bytes }

    var body: some View {
        Text(bytes.formattedBytes)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Actions that every list offers for its items.
struct ItemMenu: View {
    let paths: [String]
    let delete: () -> Void

    var body: some View {
        Button("Show in Finder") { FileActions.showInFinder(paths) }
        Button(paths.count == 1 ? "Copy Path" : "Copy Paths") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
        }
        Divider()
        Button("Delete…", role: .destructive, action: delete)
    }
}
