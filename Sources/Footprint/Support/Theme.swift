import AppKit
import FootprintCore
import SwiftUI

/// Colors that people with color blindness can tell apart, in light and dark mode.
enum Theme {
    static let folder = dynamic(light: 0x257DE0, dark: 0x338CED)
    static let file = dynamic(light: 0x00B894, dark: 0x00A888)
    /// Darker than the bars, so that white text on a rectangle of the treemap is easy to read.
    static let folderTile = dynamic(light: 0x2370CD, dark: 0x1B64BE)
    static let fileTile = dynamic(light: 0x00806F, dark: 0x00736A)
    static let track = Color(nsColor: .quaternaryLabelColor)

    static let warning = dynamic(light: 0xB26A00, dark: 0xFBB315)
    static let good = dynamic(light: 0x006C10, dark: 0x0AAC23)

    static func color(for kind: DiskModel.Segment.Kind) -> Color {
        switch kind {
        case .files: folder
        case .system: dynamic(light: 0xF47230, dark: 0xE76624)
        case .swap: file
        case .hidden: dynamic(light: 0xF2A600, dark: 0xD28E05)
        case .otherVolumes: dynamic(light: 0xEE7FAC, dark: 0xE24D8B)
        }
    }

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let value = isDark ? dark : light
                return NSColor(
                    srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
                    green: CGFloat(value >> 8 & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: 1)
            })
    }
}

extension VolumeInfo {
    var symbolName: String {
        switch kind {
        case .startup, .internalDisk: "internaldrive"
        case .external: "externaldrive"
        case .network: "externaldrive.connected.to.line.below"
        case .diskImage: "opticaldiscdrive"
        }
    }
}

extension String {
    /// The path with `~` for the home folder.
    var abbreviatedPath: String { (self as NSString).abbreviatingWithTildeInPath }

    var parentPath: String { (self as NSString).deletingLastPathComponent }
}

/// The icon that Finder shows for a file.
struct FileIcon: View {
    let path: String
    var size: CGFloat = 16

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
