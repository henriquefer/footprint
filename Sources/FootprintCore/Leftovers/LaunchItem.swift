import Foundation

/// A job for `launchd`, read from a file in `LaunchAgents` or `LaunchDaemons`.
struct LaunchItem: Sendable {
    enum Program: Equatable, Sendable {
        /// The file does not exist, so the job cannot run.
        case missing(path: String)
        case installed(path: String)
        /// The job does not say which file it starts, or macOS does not let us look.
        case unknown
    }

    let label: String?
    let program: Program

    /// - Parameter root: The startup disk without a trailing slash. Empty on a real Mac.
    init?(path: String, root: String) {
        guard let job = PropertyListFile.dictionary(atPath: path) else { return nil }
        label = job["Label"] as? String
        let arguments = job["ProgramArguments"] as? [String] ?? []
        let first = job["Program"] as? String ?? arguments.first ?? ""
        program = Self.program(first, arguments: arguments, root: root)
    }

    private static func program(_ path: String, arguments: [String], root: String) -> Program {
        guard path.hasPrefix("/") else { return .unknown }
        let real = MissingDisk.located(path, root: root)
        switch PathTarget(real) {
        case .unknown, .folder: return .unknown
        case .missing: return MissingDisk.contains(path, root: root) ? .unknown : .missing(path: path)
        case .file: break
        }
        // A shell or `open` starts something else. That script or app is the interesting part.
        guard isSystemCommand(path) else { return .installed(path: real) }
        let script = arguments.dropFirst().first { $0.hasPrefix("/") && !isSystemCommand($0) }
        guard let script else { return .installed(path: real) }
        let realScript = MissingDisk.located(script, root: root)
        if case .missing = PathTarget(realScript) { return .unknown }
        return .installed(path: realScript)
    }

    static func isSystemCommand(_ path: String) -> Bool {
        if PathTools.contains(folder: "/usr/local", path: path) { return false }
        return ["/bin", "/sbin", "/usr", "/System"].contains { PathTools.contains(folder: $0, path: path) }
    }
}
