import Foundation

#if os(macOS)
import AppKit
import Security
#endif

extension InstalledAppIndex {
    /// Searches the disks for apps. Takes a few seconds, so keep the result.
    ///
    /// - Parameter home: The home folder of the current user.
    public static func discover(home: String) async -> InstalledAppIndex {
        #if os(macOS)
        let discovery = AppDiscovery(
            home: home, otherApps: await SystemApps.appsInSpotlight(), signature: SystemApps.signature)
        return InstalledAppIndex(apps: await discovery.apps(), isKnownToSystem: SystemApps.isInstalled)
        #else
        let discovery = AppDiscovery(home: home) { _ in AppDiscovery.Signature() }
        return InstalledAppIndex(apps: await discovery.apps())
        #endif
    }
}

enum SystemApps {
    private static let otherFolders: Set<Substring> = [
        ".trash", ".trashes", ".timemachine", "backups.backupdb", "com.apple.timemachine.localsnapshots",
    ]

    /// Returns `false` for apps that the person deleted, for copies in a backup, and for updates that
    /// wait in a cache.
    static func isInstalledLocation(_ path: String) -> Bool {
        let folders = path.lowercased().split(separator: "/")
        if folders.contains(where: otherFolders.contains) { return false }
        if path.lowercased().contains("/library/caches/") { return false }
        return PathTools.exists(path)
    }

    /// Asks Spotlight for every app on the disks, because an app can be in any folder.
    ///
    /// Returns an empty list when Spotlight is off or too slow. It only adds to the other searches.
    static func appsInSpotlight() async -> [String] {
        let result = try? await CommandRunner.run(
            "/usr/bin/mdfind", ["-0", "kMDItemContentType == 'com.apple.application-bundle'"],
            timeout: .seconds(20))
        guard let result, result.status == 0 else { return [] }
        return paths(inSpotlightOutput: result.output)
    }

    /// Spotlight writes a NUL after each path, because a path can contain a line break.
    static func paths(inSpotlightOutput output: Data) -> [String] {
        output.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
            // macOS has hundreds of apps, and the search has them already.
            .filter { $0.hasPrefix("/") && !$0.hasPrefix("/System/") }
    }

    #if os(macOS)
    /// Asks LaunchServices. It knows every app that was opened, wherever the app is.
    @Sendable
    static func isInstalled(_ identifier: String) -> Bool {
        let copies: [URL] = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier)
        return copies.contains { isInstalledLocation($0.path) }
    }

    /// Reads the developer team and the shared containers from a code signature.
    ///
    /// Does not check if the signature is valid, so it does not read the whole app.
    @Sendable
    static func signature(ofBundle path: String) -> AppDiscovery.Signature {
        var staticCode: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, SecCSFlags(), &staticCode) == errSecSuccess,
            let code = staticCode
        else { return AppDiscovery.Signature() }

        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
            let values = information as? [String: Any]
        else { return AppDiscovery.Signature() }

        let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String]
        return AppDiscovery.Signature(
            teamID: values[kSecCodeInfoTeamIdentifier as String] as? String,
            appGroups: Set(groups ?? []))
    }
    #endif
}
