import Foundation

/// The tables behind the cleanup scan: what each category says and where its items are.
///
/// Most new kinds of data need only one new entry in `rules`.
enum CleanupCatalog {
    struct Category: Sendable {
        let id: String
        let section: CleanupCategory.Section
        let title: String
        let explanation: String
        let symbolName: String
        let risk: CleanupRisk
        var isTrash = false
    }

    // MARK: Categories

    static let trash = Category(
        id: "trash", section: .everyday, title: "Trash",
        explanation: "Deleted files still use space until you empty the Trash, also on external disks. "
            + "After this step you cannot get them back.",
        symbolName: "trash", risk: .review, isTrash: true)

    static let appCaches = Category(
        id: "app-caches", section: .everyday, title: "App Caches",
        explanation: "Temporary copies that apps keep to work faster. Apps make them again when needed.",
        symbolName: "square.stack.3d.up", risk: .safe)

    static let logs = Category(
        id: "logs", section: .everyday, title: "Logs and Crash Reports",
        explanation: "Notes that apps write about their activity and problems. "
            + "You only need them to investigate a fault.",
        symbolName: "doc.text", risk: .safe)

    static let installers = Category(
        id: "installers", section: .everyday, title: "Installers",
        explanation: "Disk images and packages, most of them used to install apps. "
            + "A disk image can also hold your own files, so open it if you are not sure.",
        symbolName: "opticaldisc", risk: .review)

    static let incompleteDownloads = Category(
        id: "incomplete-downloads", section: .everyday, title: "Unfinished Downloads",
        explanation: "Downloads that stopped before the end. Check that none of them is still needed.",
        symbolName: "arrow.down.circle", risk: .review)

    static let oldDownloads = Category(
        id: "old-downloads", section: .everyday, title: "Large Old Downloads",
        explanation: "Large items in Downloads that you have not used for three months. "
            + "Some can be your only copy.",
        symbolName: "clock.arrow.circlepath", risk: .review)

    static let deviceBackups = Category(
        id: "device-backups", section: .everyday, title: "iPhone and iPad Backups",
        explanation: "Copies of your devices on this Mac. "
            + "A deleted backup is gone, so check that you have a newer one.",
        symbolName: "iphone", risk: .review)

    static let deviceFirmware = Category(
        id: "device-firmware", section: .everyday, title: "Device Software Updates",
        explanation: "System software downloaded to update an iPhone or iPad. "
            + "It downloads again when needed.",
        symbolName: "internaldrive", risk: .safe)

    static let mailDownloads = Category(
        id: "mail-downloads", section: .everyday, title: "Mail Attachments",
        explanation: "Copies of attachments that you opened in Mail. "
            + "Check for files that you changed and saved only here.",
        symbolName: "envelope", risk: .review)

    static let derivedData = Category(
        id: "xcode-derived-data", section: .developer, title: "Xcode Derived Data",
        explanation: "Build products and indexes. Xcode creates them again at the next build.",
        symbolName: "hammer", risk: .safe)

    static let deviceSupport = Category(
        id: "xcode-device-support", section: .developer, title: "Device Support Files",
        explanation: "Debug symbols for each OS version of your devices. "
            + "Xcode copies them again when you connect a device with that version, which takes a while.",
        symbolName: "wrench.and.screwdriver", risk: .slowToRestore)

    static let archives = Category(
        id: "xcode-archives", section: .developer, title: "Xcode Archives",
        explanation: "Builds that you archived, with their debug symbols. "
            + "You need them to read crash reports of released versions.",
        symbolName: "archivebox", risk: .review)

    static let previews = Category(
        id: "xcode-previews", section: .developer, title: "Previews and Playgrounds",
        explanation: "Simulator data for SwiftUI previews and playgrounds. Xcode creates it again.",
        symbolName: "play.rectangle", risk: .safe)

    static let simulators = Category(
        id: "simulators", section: .developer, title: "Simulators",
        explanation: "Simulated devices with their apps and data. "
            + "A deleted device loses that data, and you must create it again.",
        symbolName: "iphone", risk: .review)

    static let simulatorCaches = Category(
        id: "simulator-caches", section: .developer, title: "Simulator Caches",
        explanation: "Caches that speed up the start of simulators. CoreSimulator creates them again.",
        symbolName: "folder", risk: .safe)

    static let packageCaches = Category(
        id: "package-caches", section: .developer, title: "Package and Build Caches",
        explanation: "Packages and build results that developer tools keep. "
            + "The tools download or build them again, which can take a long time.",
        symbolName: "shippingbox", risk: .slowToRestore)

    static let toolFolders = Category(
        id: "tool-folders", section: .developer, title: "Other Tool Folders",
        explanation: "Mostly caches, but some hold data that exists only here, such as the Local History "
            + "of JetBrains IDEs or packages that you installed by hand. Look inside first.",
        symbolName: "wrench.and.screwdriver", risk: .review)

    static let localModels = Category(
        id: "local-models", section: .developer, title: "Ollama Models",
        explanation: "Language models that Ollama stores, including any that you created. "
            + "Created models cannot be downloaded again.",
        symbolName: "cube.box", risk: .review)

    static let containers = Category(
        id: "containers", section: .developer, title: "Containers and Virtual Machines",
        explanation: "Disks that hold images, containers, volumes and virtual machines. "
            + "Clean from inside the tool first (\"docker system prune\"), deletion here loses all data.",
        symbolName: "cube.box", risk: .review)

    static let projectDependencies = Category(
        id: "project-dependencies", section: .developer, title: "Project Dependencies",
        explanation: "Folders of dependencies and build output inside your projects. "
            + "Install or build again to get them back.",
        symbolName: "folder", risk: .slowToRestore)

    // MARK: Rules

    enum Base: Sendable {
        case home
        case applications
    }

    enum Kind: Sendable {
        case any
        case file
        case folder
    }

    enum Naming: Sendable {
        case fileName
        case fixed(String)
        /// The name of the file, with the folder that is `levelsUp` levels above it as the detail.
        case owner(levelsUp: Int)
        /// The item's name is a bundle identifier.
        case appCache
        /// The item is inside `<bundle identifier>/Data/Library/Caches`.
        case containerCache
        case deviceBackup
        /// Only folders with a readable `device.plist` are simulators.
        case simulator
    }

    struct Rule: Sendable {
        let category: Category
        /// Path components from `base`. A component is a literal name or a list of alternatives
        /// separated by `|`, each with at most one `*`. A `*` never matches a hidden name.
        let pattern: String
        var base = Base.home
        var kind = Kind.any
        var naming = Naming.fileName

        init(
            _ category: Category, _ pattern: String, base: Base = .home, kind: Kind = .any,
            naming: Naming = .fileName
        ) {
            self.category = category
            self.pattern = pattern
            self.base = base
            self.kind = kind
            self.naming = naming
        }
    }

    private static let installerFiles = "*.dmg|*.iso|*.xip|*.ipsw"
    private static let installerPackages = "*.pkg|*.mpkg"
    private static let developer = "Library/Developer"
    private static let groups = "Library/Group Containers"
    private static let firmware = groups + "/K36BKF7T3D.group.com.apple.configurator/Library/Caches/Firmware"

    /// When two rules find the same data, the rule that comes first wins.
    static let rules: [Rule] =
        everydayRules + developerRules + packageCacheRules + containerRules + generalRules

    private static let everydayRules: [Rule] = installerRules + [
        Rule(incompleteDownloads, "Downloads/*.crdownload|*.part|*.partial|*.opdownload", kind: .file),
        // Safari makes a folder.
        Rule(incompleteDownloads, "Downloads/*.download"),
        Rule(
            deviceBackups, "Library/Application Support/MobileSync/Backup/*", kind: .folder,
            naming: .deviceBackup),
        Rule(deviceFirmware, "Library/iTunes/iPhone Software Updates/*"),
        Rule(deviceFirmware, "Library/iTunes/iPad Software Updates/*"),
        Rule(deviceFirmware, firmware + "/*.ipsw", kind: .file),
        Rule(deviceFirmware, firmware + "/*/*.ipsw", kind: .file),
        Rule(mailDownloads, "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*"),
    ]

    private static let installerRules: [Rule] =
        ["Downloads", "Downloads/*", "Desktop", "Desktop/*"].flatMap { folder in
            [
                Rule(installers, folder + "/" + installerFiles, kind: .file),
                Rule(installers, folder + "/" + installerPackages),
            ]
        } + [Rule(installers, "Install macOS*.app", base: .applications, kind: .folder)]

    private static let developerRules: [Rule] = [
        Rule(derivedData, developer + "/Xcode/DerivedData/*", kind: .folder),
        Rule(deviceSupport, developer + "/Xcode/iOS DeviceSupport/*", kind: .folder),
        Rule(deviceSupport, developer + "/Xcode/watchOS DeviceSupport/*", kind: .folder),
        Rule(deviceSupport, developer + "/Xcode/tvOS DeviceSupport/*", kind: .folder),
        Rule(deviceSupport, developer + "/Xcode/visionOS DeviceSupport/*", kind: .folder),
        Rule(
            archives, developer + "/Xcode/Archives/*/*.xcarchive", kind: .folder,
            naming: .owner(levelsUp: 1)),
        Rule(previews, developer + "/Xcode/UserData/Previews/*", kind: .folder),
        Rule(previews, developer + "/XCPGDevices/*", kind: .folder),
        Rule(simulators, developer + "/CoreSimulator/Devices/*", kind: .folder, naming: .simulator),
        Rule(simulatorCaches, developer + "/CoreSimulator/Caches/*"),
    ]

    private static func cache(_ pattern: String, _ name: String) -> Rule {
        Rule(packageCaches, pattern, kind: .folder, naming: .fixed(name))
    }

    private static let packageCacheRules: [Rule] = [
        cache("Library/Caches/Homebrew", "Homebrew downloads"),
        cache(".npm/_cacache", "npm cache"),
        cache("Library/Caches/Yarn", "Yarn cache"),
        cache(".yarn/berry/cache", "Yarn Berry cache"),
        cache("Library/pnpm/store", "pnpm store"),
        cache("Library/Caches/pip", "pip cache"),
        cache(".cache/uv", "uv cache"),
        cache(".cargo/registry", "Cargo registry"),
        cache("go/pkg/mod", "Go modules"),
        cache("Library/Caches/go-build", "Go build cache"),
        cache(".gradle/caches", "Gradle caches"),
        cache("Library/Caches/CocoaPods", "CocoaPods cache"),
        // Only the public ones. CocoaPods does not know where a private one came from.
        cache(".cocoapods/repos/trunk", "CocoaPods public specs"),
        cache(".cocoapods/repos/master", "CocoaPods public specs (Git)"),
        cache("Library/Caches/org.swift.swiftpm", "Swift Package Manager cache"),
        cache(".composer/cache", "Composer cache"),
        cache("Library/Caches/composer", "Composer cache (Library)"),
        // Also holds the virtual environments of projects, which nothing creates by itself.
        cache("Library/Caches/pypoetry", "Poetry cache and environments"),
        cache("Library/Caches/ms-playwright", "Playwright browsers"),
        cache("Library/Caches/Cypress", "Cypress app"),
        cache("Library/Caches/llama.cpp", "llama.cpp models"),
        cache(".bun/install/cache", "Bun cache"),
        cache("Library/Caches/deno", "Deno cache"),
        cache("Library/Caches/bazel", "Bazel cache"),
        cache(".cache/bazel", "Bazel cache (.cache)"),
        cache(".conda/pkgs", "conda packages"),
        cache("miniconda3/pkgs", "Miniconda packages"),
        cache("anaconda3/pkgs", "Anaconda packages"),
        cache("miniforge3/pkgs", "Miniforge packages"),
        // Only the downloads. The folder above them also holds the login token.
        cache(".cache/huggingface/hub", "Hugging Face models"),
        cache(".cache/huggingface/datasets", "Hugging Face datasets"),
        cache(".cache/huggingface/xet", "Hugging Face transfer cache"),
        Rule(
            packageCaches,
            ".cache/bun|ccache|deno|electron|electron-builder|go-build|node|node-gyp|pip|pre-commit"
                + "|prisma|puppeteer|sccache|selenium|torch|turbo|typescript|whisper|yarn|zig",
            kind: .folder),
        Rule(localModels, ".ollama/models", kind: .folder, naming: .fixed("Ollama models")),
    ]

    private static func disk(_ pattern: String, _ naming: Naming) -> Rule {
        Rule(containers, pattern, kind: .file, naming: naming)
    }

    private static let containerRules: [Rule] = [
        disk("Library/Containers/com.docker.docker/Data/vms/*/data/Docker.raw", .fixed("Docker disk")),
        disk(groups + "/HUAQ24HBR6.dev.orbstack/data/data.img.raw", .fixed("OrbStack disk")),
        disk(".colima/_lima/*/diffdisk|disk", .owner(levelsUp: 1)),
        disk(".colima/_lima/_disks/*/datadisk", .owner(levelsUp: 1)),
        disk(".local/share/containers/podman/machine/*/*.raw|*.qcow2", .fileName),
    ]

    /// Broad rules. They come last, so that every specific rule wins over them.
    private static let generalRules: [Rule] = [
        Rule(logs, "Library/Logs/*"),
        // `mvn install` puts packages here that no server has.
        Rule(toolFolders, ".m2/repository", kind: .folder, naming: .fixed("Maven repository")),
        Rule(toolFolders, "Library/Caches/JetBrains/*", kind: .folder, naming: .owner(levelsUp: 1)),
        Rule(toolFolders, "Library/Caches/Google/AndroidStudio*", kind: .folder, naming: .owner(levelsUp: 1)),
        Rule(toolFolders, ".cache/*", kind: .folder),
        Rule(appCaches, "Library/Caches/Google/*", naming: .owner(levelsUp: 1)),
        Rule(appCaches, "Library/Caches/*", naming: .appCache),
        // Never the folder itself. A sandboxed app expects it to exist.
        Rule(appCaches, "Library/Containers/*/Data/Library/Caches/*", naming: .containerCache),
    ]

    // MARK: Caches to leave alone

    /// Cache folders that hold more than a cache. Lowercase names.
    private static let mixedCaches: Set<String> = [
        // They have rules of their own, because IDEs keep the Local History of files inside.
        "jetbrains", "google",
        // Files that wait for an upload to a remote disk.
        "rclone",
        // Files that an app is writing now.
        "temporaryitems", "cleanup at startup",
    ]

    /// Folders that macOS protects or that hold more than a cache. Lowercase name prefixes.
    private static let protectedCaches = [
        "com.apple.homekit", "com.apple.homed", "cloudkit", "familycircle",
        "com.apple.containermanagerd", "com.apple.ap.", "com.apple.nsurlsessiond",
        "com.apple.safari.safebrowsing", "com.apple.safebrowsing", "com.apple.cloudkit",
        "com.apple.cloudd", "com.apple.clouddocs", "com.apple.bird", "com.apple.icloud",
        "com.apple.fileprovider", "com.apple.akd", "com.apple.accountsd", "com.apple.passkit",
        "com.apple.passd", "passkit", "com.apple.findmy", "com.apple.cache_delete",
        "com.apple.softwareupdate", "softwareupdate",
    ]

    static func isProtectedCache(_ name: String) -> Bool {
        let name = name.lowercased()
        return mixedCaches.contains(name) || protectedCaches.contains(where: name.hasPrefix)
    }

    /// Children of `~/.cache` with data that exists nowhere else: a login token, chats, files that
    /// wait for an upload, and the history or the unsaved files of a shell or an editor.
    static let mixedToolFolders: Set<String> = [
        "huggingface", "lm-studio", "rclone", "zsh", "bash", "vim", "emacs",
    ]
}
