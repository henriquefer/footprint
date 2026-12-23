import FootprintCore
import SwiftUI

/// One bar for the whole disk, with a legend that names every part and its size.
struct StorageBar: View {
    let segments: [DiskModel.Segment]
    let capacity: Int64
    let free: Int64

    private let gap: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(spacing: gap) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(Theme.color(for: segment.kind))
                            .frame(width: width(of: segment, in: geometry.size.width))
                            .help("\(segment.title): \(segment.bytes.formattedBytes)")
                    }
                    Rectangle().fill(Theme.track)
                        .help("Free: \(free.formattedBytes)")
                }
            }
            .frame(height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)

            FlowLayout(spacing: 18, lineSpacing: 6) {
                ForEach(segments) { segment in
                    LegendItem(
                        title: segment.title, bytes: segment.bytes,
                        color: Theme.color(for: segment.kind), explanation: segment.explanation)
                }
                LegendItem(title: "Free", bytes: free, color: Theme.track, explanation: nil)
            }
        }
    }

    private func width(of segment: DiskModel.Segment, in total: CGFloat) -> CGFloat {
        let available = total - gap * CGFloat(segments.count)
        return max(3, available * CGFloat(Double(segment.bytes) / Double(max(1, capacity))))
    }
}

private struct LegendItem: View {
    let title: String
    let bytes: Int64
    let color: Color
    let explanation: String?
    @State private var showsExplanation = false

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(color)
                .frame(width: 11, height: 11)
            Text(title)
            SizeText(bytes).foregroundStyle(.secondary)
            if let explanation {
                Button("About \(title)", systemImage: "info.circle") { showsExplanation = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .popover(isPresented: $showsExplanation, arrowEdge: .bottom) {
                        Text(explanation)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 280, alignment: .leading)
                            .padding(14)
                    }
            }
        }
        .font(.callout)
    }
}

/// Places its children in lines, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    var minimumWidth: CGFloat = 500

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // SwiftUI also asks for the size at a width of zero, to find the minimum size of the window.
        // One item on each line then gives a height that is much too large.
        let frames = frames(for: subviews, width: max(minimumWidth, proposal.width ?? .infinity))
        return CGSize(
            width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + lineSpacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
