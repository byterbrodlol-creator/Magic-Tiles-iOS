import Foundation

enum FirstExperienceState {
    static let completedKey = "MT.firstExperience.completed.v1"
    static let tipsKey = "MT.firstExperience.tipsEnabled"
    static let seenKey = "MT.firstExperience.seen.v1"

    static func shouldPresent(completed: Bool, hasLibrary: Bool, signedIn: Bool) -> Bool {
        !completed && !hasLibrary && !signedIn
    }
    static func seen(_ value: String) -> Set<String> {
        Set(value.split(separator: "|").map(String.init))
    }
    static func marking(_ id: String, in value: String) -> String {
        seen(value).union([id]).sorted().joined(separator: "|")
    }
    static func removing(_ ids: [String], from value: String) -> String {
        seen(value).subtracting(ids).sorted().joined(separator: "|")
    }
}
