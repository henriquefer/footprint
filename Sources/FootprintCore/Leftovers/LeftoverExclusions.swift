import Foundation

/// Items that look like leftovers but have an owner that is not an app in `/Applications`.
///
/// macOS and command line tools keep data in the Library too. No installed app claims that data, so
/// only these lists protect it. Add a name here when a report shows an item that is still in use.
enum LeftoverExclusions {
    /// Returns `true` for data of macOS and Apple apps.
    static func isApple(_ identifier: LeftoverIdentifier) -> Bool {
        if let team = identifier.team, isApple(team: team) { return true }
        let labels = identifier.fullKey.split(separator: ".")
        // Also finds `TEAM.groups.com.apple.podcasts` and `helper.com.apple.example`.
        if zip(labels, labels.dropFirst()).contains(where: { $0 == "com" && $1 == "apple" }) { return true }
        return appleIdentifiers.contains { LeftoverIdentifier.extends(identifier.fullKey, $0) }
    }

    static func isApple(team: String) -> Bool { appleTeams.contains(team) }

    /// Returns `true` for a folder name without an identifier that macOS uses.
    static func isApple(name: String) -> Bool {
        // The variant without a version finds `iWork '09`.
        NameKey.variants(of: name).contains(where: appleNames.contains)
    }

    /// Returns `true` for data of command line tools, language runtimes and libraries inside apps.
    static func isSharedTool(_ identifier: LeftoverIdentifier) -> Bool {
        sharedIdentifiers.contains { LeftoverIdentifier.extends(identifier.fullKey, $0) }
    }

    static func isSharedTool(name: String) -> Bool {
        // Node tools that use the `env-paths` package add this suffix to their folders.
        if name.hasSuffix("-nodejs") { return true }
        // Licence tags, for example `regid.1986-12.com.example`.
        if name.lowercased().hasPrefix("regid.") { return true }
        return NameKey.variants(of: name).contains { toolNames.contains($0) || genericNames.contains($0) }
    }

    // MARK: Apple

    /// Developer teams of Apple. They sign iWork, Podcasts, GarageBand, Configurator and Xcode.
    private static let appleTeams: Set<String> = [
        "74J34U3R6X", "243LU875E5", "F3LWYJ7GM7", "K36BKF7T3D", "59GAB85EFG",
    ]

    /// Identifiers of macOS that do not contain `com.apple`.
    private static let appleIdentifiers = [
        "is.workflow",  // Shortcuts
        "org.cups", "edu.mit.kerberos", "com.openssh", "com.vix", "org.apache.httpd", "org.postfix",
        "org.openldap", "org.ntp", "org.net-snmp",
    ]

    /// Folders of macOS and Apple apps in Application Support, Caches and Logs.
    private static let appleNames = words(
        """
        accessibility accounts accountsd addressbook airdrop airplay airport animoji aperture apple
        applemediaservices applepushservice appstore askpermissiond assetcache assistant assistants assistantd
        audio automator baseband biome biomesyncd bluetooth books bootcamp btserver
        calendar calendaragent calendars callhistorydb callhistorytransactions callservices
        clouddocs cloudkit colorpickers colorsync compressor configurator console contacts contactsd
        containermanager contextstoreagent controlcenter coreduet corefollowup coreml coreparsec
        coresimulator corespotlight crashreporter createml cups
        dashboard datadeliveryservices desktoppictures developer diagnosticreports diagnosticsagent
        dictionaries differentialprivacy directoryservice diskimages diskmanagement diskutility dmd dock
        documentrevisions donotdisturb duetexpertcenter dvdplayer
        eventkit extensionkit facetime familycircle familycircled fileprovider finalcutpro
        finalcutprosystemsupport financed finance finder findmy findmydeviced findmylocated fontcollections
        fonts frontboard fsckhfs fsckhfslog
        gamecenter gamekit garageband geod geoservices globalpreferences gpubundles grapher
        helpviewer hidfwcrashlogs homed homeenergyd homekit
        ibooks icdd ichat icloud icloudmailagent iconservices identityservices idvd ilifeassetmanagement
        ilifemediabrowser ilifepagelayouts ilifeslideshow ilifesoundeffects imagecapture imovie
        inputmethods instruments intelligenceplatform internetaccounts ipadupdaterlogs
        iphonesimulator iphoneupdaterlogs iphoto ipodupdaterlogs itunes
        itunescloudd iwork
        keyboardservices keychain keychains keynote knowledge
        languagemodeling launchpad launchservices livetype lkdcsetup locationaccessstored lockdownmode
        logging logic logicpro loginwindow
        mail mainstage managedclient maps mbuseragent mcx mcxtools mediaanalysis mediaanalysisd mediaremote
        messages metadata migrationassistant mobiledevice mobilemeaccounts mobilesync motion music
        networkserviceproxy news nobackup notes notificationcenter nsurlsessiond numbers
        opendirectory osanalytics
        pages passes passkit passwords pbs personalizationportrait photobooth photos photossearch
        photossearchaapbz pluginkit podcasts powermanagement preview printers privatecloudcompute
        privatecloudcomputed proactive proapps
        quicklook quicktime quicktimeplayer realitycomposer receipts reminders remotemanagement
        safari safarisafebrowsing screenreader screensaver screensavers screensharing screentime scripteditor
        sesstorage setupassistant sfsymbols sharedfilelistd sharing sharingd shortcuts siri siriknowledged
        siritts sirittsservice sociallayerd softwareupdate spotlight statuskit stickers stickersd stickies
        stocks studentd suggestd suggestions symptomdiagnostic syncedpreferences syncservices
        systemconfiguration systemmigration systempreferences systemsettings
        textedit timemachine tips translation transparencyd trial triald trustedpeershelper tv
        ubiquity unifiedassetframework usernotifications
        videosubscriptionsd voicememos voiceover voicetrigger
        wallpaper weather webdriver webkit widgetkit windowmanager windowserver workflowkit xcode xsan
        """)

    // MARK: Tools, runtimes and libraries

    /// Command line tools have no app, so nothing else shows that they are installed.
    private static let toolNames = words(
        """
        homebrew macports fink nix nixpkgs guix mise asdf direnv
        pip piptools pipx pipenv poetry pypoetry uv ruff black mypy pylint pytest virtualenv hatch conda
        anaconda miniconda miniforge mamba micromamba jupyter ipython matplotlib python huggingface torch
        npm nodegyp node nodejs nvm fnm volta yarn pnpm pnpmstate pnpmstore corepack bun deno typescript
        turbo turborepo nx vite esbuild parcel webpack eslint prettier configstore vercel netlify firebase
        heroku wrangler cypress playwright msplaywright msplaywrightgo puppeteer selenium webdrivermanager
        electron electronbuilder electronforge electronpackager cef
        go gobuild gomod golangcilint gopls goimports staticcheck delve
        bazel bazelisk buck gradle maven sbt coursier ivy ammonite bloop metals kotlin
        java javaws oracle openjdk jdk jna jdtls graalvm
        cocoapods carthage swiftpm swiftlint swiftformat mint tuist fastlane xcodegen xcodes xcodeinstall
        xcodebuild
        rust rustup cargo rustanalyzer sccache ccache clangd cmake conan vcpkg ninja meson llvm zig zls
        gem bundler rubygems rbenv ruby solargraph composer php pear laravel perl cpan lua luarocks
        dart dartserver flutter pub nuget dotnet msbuild powershell mono xamarin
        haskell stack ghcup cabal opam esy julia renv elixir hex mix rebar erlang
        git gitcredentialmanager gh glab lazygit jesseduffield subversion mercurial gnupg
        kube kubernetes kubectl kns helm minikube kind terraform packer vagrant ansible pulumi aws awscli
        azure gcloud googlecloudsdk colima lima qemu wine winetricks
        zsh bash fish starship tmux neovim nvim vim helix nushell zellij broot bat atuin tealdeer ripgrep
        qt qtproject gtk glib fontconfig gstreamer vulkan moltenvk mesa opencv sdl imagemagick ffmpeg
        crashpad crashlytics fabric kscrash kscrashreports sentry sentrycrash bugsnag hockeyapp rollbar
        sparkle squirrel macromedia flashplayer steamapps unity ksfetch
        """)

    /// Names that say nothing about the owner.
    private static let genericNames = words(
        """
        app apps application applications backup backups cache caches common config configuration
        crash crashes crashreports data database databases default defaultstore desktop extensions
        files helper images lib library local localstorage log logs media plugins preferences
        profile profiles resources services settings shared storage support system temp templates
        temporaryitems test tests themes tmp tools update updater updates user users version
        versions
        """)

    /// Identifiers of tools, and of libraries that many apps contain. A library uses its own name for
    /// its cache, so the cache does not show which app owns it.
    private static let sharedIdentifiers = [
        // Tools and runtimes. `com.android` is the emulator, and Android Studio has another identifier.
        "com.android", "org.winehq", "org.gnu", "org.llvm", "com.ej-technologies",
        "org.swift", "org.carthage", "org.cocoapods", "com.vercel.cli", "com.vercel.token", "org.nodejs",
        "org.python", "com.oracle", "net.java", "org.openjdk", "com.sun", "com.azul", "net.adoptium",
        "org.adoptium", "com.install4j", "org.gnupg", "org.macports", "org.nixos", "systems.determinate",
        "org.freedesktop", "org.x", "com.tcltk", "org.tcl-tk", "org.qt-project", "com.qtproject",
        "com.trolltech", "org.gtk", "org.wxwidgets", "com.github.homebrew", "sh.brew",
        // Unity games. Steam keeps them on any disk and does not register them with macOS.
        "unity",
        // Libraries for updates, crash reports, statistics and images.
        "org.sparkle-project", "com.github.squirrel", "com.crashlytics", "io.fabric", "com.google.firebase",
        "com.firebase", "com.google.gmp", "io.sentry", "com.bugsnag", "com.plausiblelabs", "net.hockeyapp",
        "com.microsoft.appcenter", "com.segment", "com.amplitude", "com.mixpanel", "com.appsflyer",
        "com.adjust", "com.rollbar", "com.launchdarkly", "com.parse", "com.facebook.sdk", "com.devmate",
        "com.paddle", "com.alamofire", "com.hackemist", "com.onevcat", "com.pinterest.pindiskcache",
        "com.revenuecat", "com.superwall", "com.onesignal", "com.braze", "com.appboy", "com.instabug",
        "io.intercom", "com.intercom", "io.branch", "com.statsig", "com.posthog", "com.datadoghq",
        "com.newrelic", "com.flurry", "com.urbanairship", "com.helpshift", "com.zendesk", "com.mapbox",
        "org.cocoalumberjack", "org.alamofire", "com.airbnb.lottie", "com.tumblr.tmdiskcache",
        // Management agents. They run in the background and show no app.
        "com.jamf", "com.jamfsoftware", "io.kandji", "com.kandji", "com.mosyle", "com.addigy", "com.tanium",
        "com.rapid7", "com.cylance", "com.crowdstrike", "com.sentinelone", "com.sentinel-labs",
        "com.googlecode.munki",
    ]

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
    }
}

/// Names that belong to the system that runs now. They cover folders that a newer macOS adds.
struct SystemNames: Sendable {
    private let names: Set<String>

    init(systemRoot: String) {
        let reader = FolderReader()
        let root = systemRoot == "/" ? "" : systemRoot
        var names: Set<String> = []
        for folder in ["/usr/libexec", "/System/Library/CoreServices"] {
            for entry in reader.entriesIfReadable(of: root + folder) {
                names.insert(NameKey.normalized(Self.withoutExtension(entry.name)))
            }
        }
        for folder in ["/System/Library/Frameworks", "/System/Library/PrivateFrameworks"] {
            for entry in reader.entriesIfReadable(of: root + folder)
            where entry.name.hasSuffix(".framework") {
                names.insert(NameKey.normalized(Self.withoutExtension(entry.name)))
            }
        }
        for folder in ["/System/Library/LaunchAgents", "/System/Library/LaunchDaemons"] {
            for entry in reader.entriesIfReadable(of: root + folder) {
                let last = Self.withoutExtension(entry.name).split(separator: ".").last ?? ""
                names.insert(NameKey.normalized(last))
            }
        }
        names.remove("")
        self.names = names
    }

    func contains(_ name: String) -> Bool { names.contains(NameKey.normalized(name)) }

    private static func withoutExtension(_ name: String) -> String {
        (name as NSString).deletingPathExtension
    }
}
