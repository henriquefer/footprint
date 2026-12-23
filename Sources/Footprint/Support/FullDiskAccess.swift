import AppKit
import FootprintCore

/// Without Full Disk Access, macOS hides Mail, Messages, the Trash and other folders from the app.
@MainActor
enum FullDiskAccess {
    enum State {
        case granted
        case denied
        /// No file gave an answer, so do not tell the person that something is wrong.
        case unknown
    }

    /// macOS has no function for this question. Only an app with access can open this database.
    private static let systemDatabase = "/Library/Application Support/com.apple.TCC/TCC.db"

    /// These files answer only if the database cannot. Each one can be missing.
    ///
    /// macOS 27 closed the database in the home folder for all apps, also for apps with access. Data
    /// of other apps, such as their containers, has its own permission and is no proof.
    private static let otherFiles = [
        "/Library/Preferences/com.apple.TimeMachine.plist",
        NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
        NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
        NSHomeDirectory() + "/Library/Safari/History.db",
    ]

    static func currentState() -> State {
        let answer = state(of: systemDatabase)
        guard answer == .unknown else { return answer }
        let answers = otherFiles.map(state)
        if answers.contains(.granted) { return .granted }
        return answers.contains(.denied) ? .denied : .unknown
    }

    private static func state(of path: String) -> State {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .granted
        }
        // Privacy protection gives EPERM. EACCES comes from the owner and the mode of the file.
        return errno == EPERM ? .denied : .unknown
    }

    static func openSettings() {
        // macOS 27.3 no longer supports the first address. The second one opens Privacy & Security.
        var address = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        if #available(macOS 27.3, *) {
            address = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        }
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    /// Removes the permission of this app from the system.
    ///
    /// Without a developer certificate, a permission belongs to one exact build. After an update the
    /// switch in System Settings stays on, but macOS refuses the new build.
    static func reset() async {
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        _ = try? await CommandRunner.run("/usr/bin/tccutil", ["reset", "SystemPolicyAllFiles", identifier])
        // Before macOS 27.3, an app appears in the list after macOS refuses something to it.
        _ = currentState()
    }
}

/// The steps from no access to Full Disk Access. The banner shows the current step.
@MainActor
@Observable
final class AccessGuide {
    enum Step {
        case turnOn
        /// The person was in System Settings. macOS can wait with the access until the app starts again.
        case reopen
        /// The app opened again and still has no access.
        case reset
    }

    /// `nil` when there is nothing to tell the person.
    private(set) var step: Step?
    private var wasInSettings = false

    private static let reopenedArgument = "--reopened-for-full-disk-access"
    private static let hiddenKey = "buildWithoutAccessMessage"

    init() {
        guard FullDiskAccess.currentState() == .denied else { return }
        // A new build loses the permission, so the message comes back after an update.
        guard UserDefaults.standard.string(forKey: Self.hiddenKey) != Self.build else { return }
        step = CommandLine.arguments.contains(Self.reopenedArgument) ? .reset : .turnOn
    }

    private static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    func openSettings() {
        FullDiskAccess.openSettings()
        step = .reopen
    }

    func settingsBecameActive() {
        wasInSettings = true
    }

    /// Checks one time after each visit to System Settings. macOS can ask the person at each check, and
    /// the answer makes the app active again, so a check at each activation could never end.
    func appBecameActive() {
        guard wasInSettings, step != nil else { return }
        wasInSettings = false
        step = FullDiskAccess.currentState() == .granted ? nil : .reopen
    }

    func reset() async {
        await FullDiskAccess.reset()
        openSettings()
    }

    func hide() {
        UserDefaults.standard.set(Self.build, forKey: Self.hiddenKey)
        step = nil
    }

    /// Quits the app and opens it again.
    ///
    /// The new copy starts after the end of this one. If both run, the Dock keeps an icon for each.
    func reopenApp() {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done
            /usr/bin/open "$2" --args "$4" || /usr/bin/open -b "$3" --args "$4"
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "reopen", "\(getpid())", Bundle.main.bundlePath,
            Bundle.main.bundleIdentifier ?? "", Self.reopenedArgument,
        ]
        guard (try? process.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
