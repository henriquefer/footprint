import Foundation

/// Popular apps whose identifiers do not show their name.
///
/// Few people know that `com.tinyspeck.slackmacgap` is Slack. The list also joins the parts of an app
/// that use several identifiers.
enum KnownApps {
    /// The name of the app that owns the identifier. The identifier must be in lower case.
    static func name(of key: String) -> String? {
        if let name = names[key] { return name }
        return LeftoverIdentifier.ancestors(of: key).reversed().lazy.compactMap { names[$0] }.first
    }

    /// The name of the app that owns a folder with an ordinary name.
    static func name(ofFolder folder: String) -> String? { folders[NameKey.normalized(folder)] }

    private static let folders: [String: String] = [
        "code": "Visual Studio Code",
        "dockerdesktop": "Docker",
        "lghub": "Logitech G HUB",
        "logioptionsplus": "Logi Options+",
        "zoomus": "Zoom",
    ]

    private static let names: [String: String] = [
        "com.1password": "1Password",
        "com.agilebits": "1Password",
        "com.bohemiancoding.sketch3": "Sketch",
        "com.colliderli.iina": "IINA",
        "com.cron.electron": "Notion Calendar",
        "com.docker": "Docker",
        "com.dropbox": "Dropbox",
        "com.electron.docker-frontend": "Docker",
        "com.electron.dockerdesktop": "Docker",
        "com.electron.realtimeboard": "Miro",
        "com.facebook.archon": "Messenger",
        "com.getdropbox": "Dropbox",
        "com.google.android.studio": "Android Studio",
        "com.google.drivefs": "Google Drive",
        "com.googlecode.iterm2": "iTerm2",
        "com.kapeli.dashdoc": "Dash",
        "com.logi.ghub": "Logitech G HUB",
        "com.logi.optionsplus": "Logi Options+",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.onenote.mac": "OneNote",
        "com.microsoft.rdc.macos": "Windows App",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.vscode": "Visual Studio Code",
        "com.microsoft.vscodeinsiders": "Visual Studio Code Insiders",
        "com.philandro.anydesk": "AnyDesk",
        "com.postmanlabs.mac": "Postman",
        "com.raycast": "Raycast",
        "com.setapp": "Setapp",
        "com.tdesktop.telegram": "Telegram Desktop",
        "com.tinyspeck": "Slack",
        "com.todesktop.230313mzl4w4u92": "Cursor",
        "company.thebrowser.browser": "Arc",
        "company.thebrowser.dia": "Dia",
        "net.ankiweb": "Anki",
        "net.kovidgoyal.calibre": "calibre",
        "notion.id": "Notion",
        "org.videolan.vlc": "VLC",
        "org.whispersystems.signal-desktop": "Signal",
        "us.zoom": "Zoom",
    ]
}
