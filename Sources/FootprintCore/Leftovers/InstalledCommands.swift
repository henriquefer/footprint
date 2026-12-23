import Foundation

/// The names of the commands that a terminal can run.
///
/// Command line tools keep data in the Library, but they have no app that claims it.
struct InstalledCommands: Sendable {
    /// Commands of macOS and commands that the person installed.
    private let all: Set<String>
    /// Only the commands that are not a part of macOS.
    private let installed: Set<String>

    init(home: String, systemRoot: String) {
        let reader = FolderReader()
        let root = systemRoot == "/" ? "" : systemRoot
        var installed: Set<String> = []
        let shared = Self.sharedFolders + Self.configuredFolders(root: root, reader: reader)
        let python = Self.versions(in: root + Self.pythonVersions, reader: reader)
        for folder in shared.map({ root + $0 }) + python + Self.homeFolders(home: home, reader: reader) {
            for entry in reader.entriesIfReadable(of: folder) {
                // An app that is gone can leave a link in /usr/local/bin. The link proves nothing.
                let isLink = entry.kind == .symbolicLink
                if isLink, case .missing = PathTarget(folder + "/" + entry.name) { continue }
                installed.formUnion(NameKey.variants(of: entry.name))
            }
        }
        for folder in ["/opt/homebrew/Cellar", "/usr/local/Cellar"] {
            for entry in reader.entriesIfReadable(of: root + folder) where entry.kind == .directory {
                // `postgresql@16` is a version of `postgresql`.
                let formula = entry.name.split(separator: "@").first ?? ""
                installed.formUnion(NameKey.variants(of: formula))
            }
        }
        var all = installed
        for folder in ["/usr/bin", "/usr/sbin", "/bin", "/sbin"] {
            for entry in reader.entriesIfReadable(of: root + folder) {
                all.formUnion(NameKey.variants(of: entry.name))
            }
        }
        self.installed = installed
        self.all = all
    }

    func contains(folderName: String) -> Bool {
        InstalledAppIndex.nameKeys(ofFolder: folderName).contains(where: all.contains)
    }

    /// Libraries for command line tools build folder names such as `org.example.tool`.
    func contains(_ identifier: LeftoverIdentifier) -> Bool {
        let labels = identifier.product.filter { !LeftoverIdentifier.isGeneric($0) }
        return (labels.map(String.init) + [identifier.vendorName]).contains { label in
            NameKey.variants(of: label).contains { $0.count >= 3 && installed.contains($0) }
        }
    }

    private static let sharedFolders = [
        "/usr/local/bin", "/usr/local/sbin", "/opt/homebrew/bin", "/opt/homebrew/sbin", "/opt/local/bin",
        "/opt/local/sbin", "/nix/var/nix/profiles/default/bin", "/run/current-system/sw/bin",
        "/usr/local/go/bin", "/opt/anaconda3/bin", "/opt/miniconda3/bin", "/Library/TeX/texbin",
    ]
    private static let pythonVersions = "/Library/Frameworks/Python.framework/Versions"

    /// Installers add their folder to the `PATH` of every terminal with a file in `/etc/paths.d`.
    private static func configuredFolders(root: String, reader: FolderReader) -> [String] {
        let configuration = root + "/etc/paths.d"
        return reader.entriesIfReadable(of: configuration).flatMap { file in
            let content = FileManager.default.contents(atPath: "\(configuration)/\(file.name)") ?? Data()
            return String(decoding: content, as: UTF8.self)
                .split(whereSeparator: \.isNewline).map(String.init)
        }.filter { path in
            // The commands of macOS are in another list.
            path.hasPrefix("/") && !LaunchItem.isSystemCommand(path)
        }
    }

    private static func homeFolders(home: String, reader: FolderReader) -> [String] {
        let fixed = [
            "bin", ".local/bin", ".cargo/bin", "go/bin", ".bun/bin", ".deno/bin", ".npm-global/bin",
            ".yarn/bin", ".volta/bin", ".asdf/shims", ".local/share/mise/shims", ".pyenv/shims",
            ".rbenv/shims", ".dotnet/tools", ".composer/vendor/bin", ".krew/bin", ".nix-profile/bin",
            ".rd/bin", ".orbstack/bin", ".docker/bin", ".ghcup/bin", ".cabal/bin", ".juliaup/bin",
            ".pixi/bin", ".lmstudio/bin", "anaconda3/bin", "miniconda3/bin", "miniforge3/bin",
            "mambaforge/bin", "opt/anaconda3/bin", "Library/pnpm",
        ].map { home + "/" + $0 }
        return fixed + versions(in: home + "/.nvm/versions/node", reader: reader)
            + versions(in: home + "/Library/Python", reader: reader)
    }

    private static func versions(in folder: String, reader: FolderReader) -> [String] {
        reader.entriesIfReadable(of: folder).map { "\(folder)/\($0.name)/bin" }
    }
}
