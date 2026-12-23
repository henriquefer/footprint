import Foundation

/// How sure the app is about one group, and the sentence that explains it.
struct LeftoverAssessment {
    let confidence: LeftoverConfidence
    let reason: String

    /// Returns `nil` when the group must not be shown.
    init?(_ draft: LeftoverDraft, isRecent: Bool) {
        guard var confidence = Self.confidence(of: draft) else { return nil }
        if draft.hasRunningProgram { confidence = confidence.oneStepLower ?? .low }
        // The person must decide about their own files, even when the app is certainly gone.
        if draft.hasPersonalFiles { confidence = min(confidence, .medium) }
        if isRecent {
            guard let lower = confidence.oneStepLower else { return nil }
            confidence = lower
        }
        self.confidence = confidence
        reason = Self.reason(for: draft, isRecent: isRecent)
    }

    private static func confidence(of draft: LeftoverDraft) -> LeftoverConfidence? {
        if draft.isClaimedByApp { return .medium }
        if draft.hasCommand, draft.missingProgram == nil, !draft.hasAppData { return nil }

        switch draft.owner {
        case .name:
            guard draft.missingProgram != nil else { return .low }
            return draft.hasOnlyLaunchItems ? .high : .medium
        case .team:
            return .medium
        case .identifier:
            if draft.members.allSatisfy({ $0.isWeakIdentifier || $0.identifiers.isEmpty }) { return .low }
            if draft.hasCommand { return .medium }
            switch draft.relation {
            case .none: return .high
            // The app itself is gone when its own background task cannot start.
            case .sameVendor: return draft.missingProgram == nil ? .medium : .high
            case .sameName: return .medium
            }
        }
    }

    private static func reason(for draft: LeftoverDraft, isRecent: Bool) -> String {
        if draft.isClaimedByApp {
            return "A background task of an installed app starts a program that does not exist."
        }
        if draft.hasOnlyLaunchItems, let program = draft.missingProgram {
            return "This background task starts a program that no longer exists: \(program)."
        }
        let proof: String
        switch draft.owner {
        case .identifier(let identifier): proof = "No installed app uses the identifier \(identifier.text)"
        case .team(let team): proof = "No installed app is from the developer team \(team)"
        case .name: proof = "No installed app has the name \(draft.name)"
        }
        return proof + (doubt(about: draft, isRecent: isRecent).map { ", but \($0)." } ?? ".")
    }

    private static func doubt(about draft: LeftoverDraft, isRecent: Bool) -> String? {
        if draft.hasRunningProgram { return "a background task still starts a program from this folder" }
        if draft.hasPersonalFiles {
            return "its files can include your own work, such as documents or messages"
        }
        if isRecent { return "the files changed in the last 24 hours" }
        if draft.hasCommand { return "a command line tool has the same name" }
        switch draft.relation {
        case .none: return nil
        case .sameVendor: return "another app of the same developer is installed"
        case .sameName: return "an installed app has a similar name"
        }
    }
}

extension LeftoverConfidence {
    fileprivate var oneStepLower: LeftoverConfidence? { LeftoverConfidence(rawValue: rawValue - 1) }
}
