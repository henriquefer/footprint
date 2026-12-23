import Foundation

/// The leftovers of one app, before their size is known.
struct LeftoverDraft {
    enum Owner {
        case identifier(LeftoverIdentifier)
        /// A shared container that shows only the developer team.
        case team(String)
        case name
    }

    let id: String
    let name: String
    let owner: Owner
    var members: [LeftoverCandidate]
    var relation = InstalledAppIndex.Relation.none
    /// The file that a background task of this app tries to start. The file does not exist.
    var missingProgram: String?
    /// macOS still starts a program from one of the folders.
    var hasRunningProgram = false
    /// An installed command has the same name.
    var hasCommand = false
    /// The folders can contain files that the person made.
    var hasPersonalFiles = false
    /// An installed app uses the same identifier. Only the background task is broken.
    var isClaimedByApp = false

    var isNameOnly: Bool {
        if case .name = owner { return true }
        return false
    }

    var hasOnlyLaunchItems: Bool { members.allSatisfy { $0.location == .launchItem } }

    /// Items that only an app with windows creates. A command line tool does not have them.
    var hasAppData: Bool {
        members.contains {
            [.container, .groupContainer, .savedState, .webData, .script].contains($0.location)
        }
    }
}

/// Decides which candidates are leftovers, and joins them by app.
struct LeftoverMatcher {
    let index: InstalledAppIndex
    let commands: InstalledCommands
    let systemNames: SystemNames

    func drafts(from candidates: [LeftoverCandidate]) throws -> [LeftoverDraft] {
        // This step asks macOS about each identifier, so do it once.
        var unclaimed: [LeftoverCandidate] = []
        var broken: [String: LeftoverDraft] = [:]
        for candidate in candidates where !isExcluded(candidate) {
            try Task.checkCancellation()
            if !isInUse(candidate, by: index) {
                unclaimed.append(candidate)
            } else if case .missing? = candidate.launchItem?.program {
                let new = LeftoverDraft(candidate, owner: candidate.identifiers.first(where: index.isInUse))
                var draft = broken[new.id.lowercased()] ?? new
                if draft.members.first?.path != candidate.path { draft.add(candidate) }
                draft.isClaimedByApp = true
                broken[new.id.lowercased()] = draft
            }
        }
        let grouping = groupedWithoutServices(unclaimed, running: candidates.filter(Self.runsProgram))
        return (grouping + broken.values).map(addingCommands)
    }

    /// Removes the data of software that has no app, such as a driver.
    ///
    /// Such software shows itself only with a background task. A task protects the data of its
    /// developer, and a protected folder can contain the program of the next task. So repeat the
    /// search until no new task appears.
    private func groupedWithoutServices(
        _ unclaimed: [LeftoverCandidate], running: [LeftoverCandidate]
    ) -> [LeftoverDraft] {
        let unclaimedPaths = Set(unclaimed.map(\.path))
        var services: [LeftoverCandidate] = []
        while true {
            let serviceIndex = InstalledAppIndex(apps: services.compactMap(Self.service))
            var grouping = Grouping(index: index, services: serviceIndex)
            grouping.add(unclaimed.filter { !isInUse($0, by: serviceIndex) })
            let others = running.filter { task in
                guard case .installed(let program)? = task.launchItem?.program else { return false }
                return !unclaimedPaths.contains(task.path) || !grouping.join(task, program: program)
            }
            if others.count <= services.count { return grouping.drafts }
            services = others
        }
    }

    // MARK: Rules for one item

    /// Items that can never be a leftover of an app.
    private func isExcluded(_ candidate: LeftoverCandidate) -> Bool {
        if !candidate.identifiers.isEmpty {
            return candidate.identifiers.contains {
                LeftoverExclusions.isApple($0) || LeftoverExclusions.isSharedTool($0)
            }
        }
        let (team, name) = candidate.plainName
        // The team is better proof than the name, so words such as `Library` do not matter here.
        if let team { return LeftoverExclusions.isApple(team: team) }
        if LeftoverExclusions.isApple(name: name) || systemNames.contains(name) { return true }
        if candidate.launchItem != nil { return false }
        return !Self.isMeaningful(name) || LeftoverExclusions.isSharedTool(name: name)
            || commands.contains(folderName: name)
    }

    /// Very short names and random names do not show an owner.
    private static func isMeaningful(_ name: String) -> Bool {
        let key = NameKey.normalized(name)
        guard key.count >= 3, key.contains(where: \.isLetter) else { return false }
        let isRandom = key.count >= 8 && key.allSatisfy(\.isHexDigit) && key.contains(where: \.isNumber)
        return !isRandom
    }

    private func isInUse(_ candidate: LeftoverCandidate, by index: InstalledAppIndex) -> Bool {
        if index.containsApp(inFolder: candidate.path) { return true }
        if !candidate.identifiers.isEmpty { return candidate.identifiers.contains(where: index.isInUse) }
        let (team, name) = candidate.plainName
        return team.map(index.hasTeam) ?? false || index.isIdentifierOfApp(candidate.name)
            || index.isNameInUse(name)
    }

    private static func runsProgram(_ candidate: LeftoverCandidate) -> Bool {
        if case .installed? = candidate.launchItem?.program { return true }
        return false
    }

    private static func service(_ candidate: LeftoverCandidate) -> InstalledApp? {
        guard case .installed(let program)? = candidate.launchItem?.program else { return nil }
        let isCommand = LaunchItem.isSystemCommand(program)
        let name = (program as NSString).lastPathComponent
        return InstalledApp(bundleID: candidate.name, names: isCommand ? [] : [name], path: program)
    }

    private func addingCommands(_ draft: LeftoverDraft) -> LeftoverDraft {
        var draft = draft
        draft.hasCommand = draft.members.contains { $0.identifiers.contains(where: commands.contains) }
        return draft
    }
}

extension LeftoverDraft {
    /// - Parameter owner: The identifier that names the app. By default the first one.
    init(_ candidate: LeftoverCandidate, owner identifier: LeftoverIdentifier? = nil) {
        let owner: Owner
        if let identifier = identifier ?? candidate.identifiers.first {
            owner = .identifier(identifier)
            id = identifier.text
            name = identifier.readableName
        } else {
            let (team, plainName) = candidate.plainName
            owner = team.map(Owner.team) ?? .name
            id = candidate.name
            name = plainName
        }
        self.owner = owner
        members = []
        add(candidate)
    }

    mutating func add(_ candidate: LeftoverCandidate) {
        members.append(candidate)
        if case .missing(let path)? = candidate.launchItem?.program { missingProgram = path }
    }

    var identifier: LeftoverIdentifier? {
        if case .identifier(let identifier) = owner { return identifier }
        return nil
    }
}

/// Joins the items of one app. The most reliable names come first.
///
/// Every search uses a dictionary, because a Library can have thousands of items.
private struct Grouping {
    private(set) var drafts: [LeftoverDraft] = []
    let index: InstalledAppIndex
    let services: InstalledAppIndex

    // Positions in `drafts`, in ascending order.
    private var positionByID: [String: Int] = [:]
    private var positionByKey: [String: Int] = [:]
    private var positionByKnownApp: [String: Int] = [:]
    private var positionByPath: [String: Int] = [:]
    private var positionsByVendor: [String: [Int]] = [:]
    private var positionsByTeam: [String: Set<Int>] = [:]
    private var positionsByName: [String: [Int]] = [:]

    init(index: InstalledAppIndex, services: InstalledAppIndex) {
        self.index = index
        self.services = services
    }

    mutating func add(_ candidates: [LeftoverCandidate]) {
        // The program decides what happens to the other launch items.
        let usable = candidates.filter { candidate in
            guard let item = candidate.launchItem else { return true }
            if case .missing = item.program { return true }
            return false
        }
        let named = usable.compactMap { candidate in
            candidate.identifiers.first.map { (candidate: candidate, identifier: $0) }
        }.map { (item: $0, labelCount: $0.identifier.labels.count) }.sorted { left, right in
            // Shorter identifiers first, so `com.a.b` is there before `com.a.b.extension`.
            (left.labelCount, left.item.identifier.key, left.item.candidate.path)
                < (right.labelCount, right.item.identifier.key, right.item.candidate.path)
        }.map(\.item)

        let isAppItem = { (identifier: LeftoverIdentifier) in !identifier.isShared && identifier.namesApp }
        for item in named where isAppItem(item.identifier) {
            add(item.candidate, to: knownAppIndex(item.identifier) ?? ownerIndex(item.identifier.ownerKeys))
        }
        for item in named where !isAppItem(item.identifier) {
            add(item.candidate, to: knownAppIndex(item.identifier) ?? draftIndex(forShared: item.identifier))
        }

        let plain = usable.filter(\.identifiers.isEmpty).map { (candidate: $0, team: $0.plainName.team) }
        for (candidate, team) in plain where team != nil {
            add(candidate, to: draftIndex(forTeam: team))
        }
        for (candidate, team) in plain where team == nil && candidate.launchItem != nil {
            add(candidate, to: nil)
        }
        for (candidate, team) in plain where team == nil && candidate.launchItem == nil {
            add(candidate, to: draftIndex(forName: candidate.name))
        }
    }

    private mutating func add(_ candidate: LeftoverCandidate, to match: Int?) {
        let new = LeftoverDraft(candidate)
        let position = match ?? positionByID[new.id.lowercased()] ?? drafts.count
        if position == drafts.count {
            drafts.append(new)
            register(new, at: position)
        } else {
            drafts[position].add(candidate)
        }
        positionByPath[PathTools.comparable(candidate.path)] = position
        if let team = candidate.identifiers.first?.team ?? candidate.plainName.team {
            positionsByTeam[team, default: []].insert(position)
        }
        for identifier in candidate.identifiers {
            let relation = max(index.relation(to: identifier), services.relation(to: identifier))
            drafts[position].relation = max(drafts[position].relation, relation)
        }
    }

    private mutating func register(_ draft: LeftoverDraft, at position: Int) {
        positionByID[draft.id.lowercased()] = position
        for name in NameKey.variants(of: draft.name) { positionsByName[name, default: []].append(position) }
        guard let identifier = draft.identifier else { return }
        if positionByKey[identifier.key] == nil { positionByKey[identifier.key] = position }
        positionsByVendor[identifier.vendor, default: []].append(position)
        if let app = KnownApps.name(of: identifier.fullKey), positionByKnownApp[app] == nil {
            positionByKnownApp[app] = position
        }
    }

    private func knownAppIndex(_ identifier: LeftoverIdentifier) -> Int? {
        KnownApps.name(of: identifier.fullKey).flatMap { positionByKnownApp[$0] }
    }

    /// The first draft whose identifier is one of the keys, or one that a key continues.
    private func ownerIndex(_ keys: [String]) -> Int? {
        keys.flatMap { [$0] + LeftoverIdentifier.ancestors(of: $0) }.compactMap { positionByKey[$0] }.min()
    }

    /// A shared container belongs to one app when only one app of its developer left something.
    private func draftIndex(forShared identifier: LeftoverIdentifier) -> Int? {
        if let owner = ownerIndex([identifier.key]) { return owner }
        let sameVendor = positionsByVendor[identifier.vendor] ?? []
        return sameVendor.count == 1 ? sameVendor[0] : nil
    }

    private func draftIndex(forTeam team: String?) -> Int? {
        let sameTeam = team.flatMap { positionsByTeam[$0] } ?? []
        return sameTeam.count == 1 ? sameTeam.first : nil
    }

    private func draftIndex(forName name: String) -> Int? {
        let known = KnownApps.name(ofFolder: name).flatMap { positionByKnownApp[$0] }
        if let known { return known }
        // `notion.id.ShipIt` is not an identifier by the rules, but it continues one.
        if let owner = ownerIndex([name.lowercased()]) { return owner }
        let keys = InstalledAppIndex.nameKeys(ofFolder: name)
        let sameName = Set(keys.flatMap { positionsByName[$0] ?? [] }).sorted()
        // An earlier folder with this name did not belong to exactly one app, and neither does this.
        if let folder = sameName.first(where: { drafts[$0].isNameOnly }) { return folder }
        return sameName.count == 1 ? sameName[0] : nil
    }

    /// Adds a launch item whose program is in one of the leftover folders.
    mutating func join(_ candidate: LeftoverCandidate, program: String) -> Bool {
        var folder = Substring(PathTools.comparable(program))
        while positionByPath[String(folder)] == nil {
            guard let slash = folder.lastIndex(of: "/"), slash != folder.startIndex else { return false }
            folder = folder[..<slash]
        }
        guard let position = positionByPath[String(folder)],
            let owner = drafts[position].members.first(where: { PathTools.comparable($0.path) == folder })
        else { return false }
        drafts[position].members.append(candidate)
        // A helper tool only serves its app. When the app left other data, the app is gone.
        let isHelperOfApp = owner.location == .helperTool
            && drafts[position].members.contains { ![.helperTool, .launchItem].contains($0.location) }
        if !isHelperOfApp { drafts[position].hasRunningProgram = true }
        return true
    }
}
