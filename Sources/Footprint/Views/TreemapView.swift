import FootprintCore
import SwiftUI

/// The rectangle under the pointer.
///
/// This is an object, so a pointer move redraws only the highlight and not the list or the treemap.
@MainActor
@Observable
final class HoverState {
    var node: FileTree.NodeID?
}

/// Shows a folder as rectangles. The area of a rectangle is its size on the disk.
///
/// Draws the items of the folder, and up to two levels of the items inside them. One canvas draws
/// all the rectangles, because a view for each of them is slow.
struct TreemapView: View {
    let disk: DiskModel
    let tree: FileTree
    let hover: HoverState

    var body: some View {
        GeometryReader { geometry in
            let tiles = TreemapTile.make(
                tree: tree, folder: disk.folder,
                bounds: CGRect(origin: .zero, size: geometry.size).insetBy(dx: 8, dy: 8))
            Canvas { context, _ in
                for tile in tiles { draw(tile, in: context) }
            }
            .overlay { TreemapHighlight(disk: disk, hover: hover, tiles: tiles) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover.node = tiles.last { $0.rect.contains(point) }?.node
                case .ended: hover.node = nil
                }
            }
            .gesture(
                SpatialTapGesture(count: 2).onEnded { value in
                    if let node = topLevelNode(at: value.location, in: tiles) { disk.open(node) }
                }
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { value in
                    // After a double-click this can run late, when another folder is already open.
                    let node = topLevelNode(at: value.location, in: tiles)
                        .flatMap { tree.parent(of: $0) == disk.folder ? $0 : nil }
                    disk.selection = node.map { [$0] } ?? []
                }
            )
            .overlay {
                let info = tree.info(disk.folder)
                if tiles.isEmpty, !info.isUnreadable, !info.isDataless {
                    Text("Nothing here uses space on this disk").foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Treemap. The list shows the same items.")
    }

    private func topLevelNode(at point: CGPoint, in tiles: [TreemapTile]) -> FileTree.NodeID? {
        tiles.first { $0.depth == 0 && $0.rect.contains(point) }?.node
    }

    private func draw(_ tile: TreemapTile, in context: GraphicsContext) {
        let fill: Color =
            if tile.node == nil {
                Theme.track
            } else if tile.hasChildren {
                Theme.folder.opacity(0.2)
            } else {
                tile.isFolder ? Theme.folderTile : Theme.fileTile
            }
        context.fill(tile.shape, with: .color(fill))
        drawLabel(of: tile, in: context)
    }

    private func drawLabel(of tile: TreemapTile, in context: GraphicsContext) {
        let area = tile.labelRect
        guard area.width > 44, area.height > 14 else { return }
        // Text on a solid tile is white. Text on a pale tile uses the normal text color.
        let isOnSolidColor = tile.node != nil && !tile.hasChildren
        let color: Color = isOnSolidColor ? .white : .primary
        var clipped = context
        clipped.clip(to: Path(area))

        let title = Text(tile.name).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
        let size = Text(tile.allocated.formattedBytes).font(.system(size: 10)).foregroundStyle(color)
        let resolvedTitle = clipped.resolve(title)
        clipped.draw(resolvedTitle, at: CGPoint(x: area.minX, y: area.minY), anchor: .topLeading)

        let titleSize = resolvedTitle.measure(in: CGSize(width: CGFloat.infinity, height: 20))
        if tile.hasChildren {
            let resolvedSize = clipped.resolve(size)
            let width = resolvedSize.measure(in: CGSize(width: CGFloat.infinity, height: 20)).width
            if titleSize.width + width + 10 < area.width {
                clipped.draw(resolvedSize, at: CGPoint(x: area.maxX, y: area.minY), anchor: .topTrailing)
            }
        } else if area.height > 28 {
            clipped.draw(size, at: CGPoint(x: area.minX, y: area.minY + 14), anchor: .topLeading)
        }
    }
}

/// Marks the selected rectangles and the one under the pointer.
private struct TreemapHighlight: View {
    let disk: DiskModel
    let hover: HoverState
    let tiles: [TreemapTile]

    var body: some View {
        Canvas { context, _ in
            for tile in tiles {
                guard let node = tile.node else { continue }
                if node == hover.node {
                    context.fill(tile.shape, with: .color(.primary.opacity(0.15)))
                }
                if disk.selection.contains(node) {
                    context.stroke(tile.shape, with: .color(.primary), lineWidth: 2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// One rectangle of the treemap.
struct TreemapTile {
    /// `nil` for the rest: items that are too small to show alone.
    let node: FileTree.NodeID?
    let name: String
    let allocated: Int64
    let rect: CGRect
    let depth: Int
    let isFolder: Bool
    var hasChildren = false

    private static let titleHeight: CGFloat = 18
    private static let maximumTiles = [60, 40, 30]
    /// Smaller tiles are only noise.
    private static let minimumArea: CGFloat = 60

    var shape: Path { Path(roundedRect: rect, cornerRadius: depth == 0 ? 4 : 2) }

    var labelRect: CGRect {
        hasChildren
            ? CGRect(x: rect.minX + 6, y: rect.minY + 3, width: rect.width - 12, height: Self.titleHeight - 3)
            : rect.insetBy(dx: 5, dy: 4)
    }

    static func make(tree: FileTree, folder: FileTree.NodeID, bounds: CGRect) -> [TreemapTile] {
        var result: [TreemapTile] = []
        add(folder, tree: tree, bounds: bounds, depth: 0, to: &result)
        return result
    }

    private static func add(
        _ folder: FileTree.NodeID, tree: FileTree, bounds: CGRect, depth: Int,
        to result: inout [TreemapTile]
    ) {
        let total = tree.allocated(folder)
        guard total > 0, bounds.width > 12, bounds.height > 12 else { return }

        let pointsPerByte = bounds.width * bounds.height / CGFloat(total)
        let shown = tree.childrenBySize(of: folder)
            .prefix(maximumTiles[depth])
            .prefix { CGFloat(tree.allocated($0)) * pointsPerByte >= minimumArea }
        let rest = total - shown.reduce(Int64(0)) { $0 + tree.allocated($1) }

        var entries = shown.map { (node: Optional($0), bytes: tree.allocated($0)) }
        if CGFloat(rest) * pointsPerByte >= 1 { entries.append((nil, rest)) }
        // The layout needs its values in descending order.
        entries.sort { $0.bytes > $1.bytes }

        let rects = Treemap.layout(entries.map { Double($0.bytes) }, in: bounds)
        for (entry, rect) in zip(entries, rects) {
            let inner = rect.insetBy(dx: 1, dy: 1)
            guard inner.width > 1, inner.height > 1 else { continue }
            let info = entry.node.map(tree.info)
            var tile = TreemapTile(
                node: entry.node, name: entry.node.map(tree.name(of:)) ?? "Smaller items",
                allocated: entry.bytes, rect: inner, depth: depth, isFolder: info?.isDirectory ?? false)

            let canNest =
                depth + 1 < maximumTiles.count
                && inner.width > (depth == 0 ? 60 : 120) && inner.height > (depth == 0 ? 44 : 90)
                && info?.isDirectory == true && info?.isPackage == false
            if canNest, let node = entry.node, !tree.children(of: node).isEmpty {
                tile.hasChildren = true
                result.append(tile)
                let content = CGRect(
                    x: inner.minX + 3, y: inner.minY + titleHeight, width: inner.width - 6,
                    height: inner.height - titleHeight - 3)
                add(node, tree: tree, bounds: content, depth: depth + 1, to: &result)
            } else {
                result.append(tile)
            }
        }
    }
}
