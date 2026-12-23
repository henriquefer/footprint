import AppKit

/// Without Full Disk Access, macOS hides Mail, Messages, the Trash and other folders from the app.
@MainActor
enum FullDiskAccess {
    /// macOS has no function for this question. Only an app with access can open this database.
    static var isGranted: Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    static func openSettings() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
