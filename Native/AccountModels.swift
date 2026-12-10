import Foundation

struct AccountProfile: Codable, Equatable, Identifiable {
    let id: String
    let username: String
    let nickname: String
    let avatar: String
    let avatarJpeg: String?
    let createdMs: Double
    let revision: Int
    var appearance: String? = nil
    var usernameRenameRequired: Bool? = nil
    var displayNameRenameRequired: Bool? = nil
}
struct AccountStats: Codable, Equatable {
    let played: Int, completed: Int, wins: Int
    let accuracy: Double
    let bestCombo: Int, seconds: Int
    var xp:Int? = nil
    var xpToday:Int? = nil
}
struct AccountPublicProfile:Decodable {
    let profile:AccountProfile
    let stats:AccountStats?
}
struct AccountMatch: Codable, Equatable, Identifiable {
    let id: String
    let playedMs: Double
    let mode: String
    let difficulty: String
    let score: Int
    let accuracy: Double
    let place: Int, players: Int
    let won: Bool
}
struct AccountRecord: Codable, Equatable, Identifiable {
    let id: String
    let fingerprint: String
    let difficulty: String
    let engine: String
    let chartKey: String
    let score: Int
    let perfect: Int, great: Int, cool: Int, miss: Int, combo: Int, seconds: Int
    let completed: Bool
    let playedMs: Double
    var xpSeconds:Int? = nil
    var custom:Bool? = nil
    init(_ r:PlayRecord) {
        id=r.id.uuidString.lowercased();fingerprint=r.fingerprint
        difficulty=r.mode;engine=r.engine ?? "Classic";chartKey=String((r.chartKey ?? "").prefix(100))
        score=r.score;perfect=r.perfect;great=r.great;cool=r.cool;miss=r.totalMisses
        combo=r.maxCombo;seconds=Int(min(86400,max(0,r.seconds)))
        completed=r.completed ?? (r.stars>=3);playedMs=(r.date.timeIntervalSince1970*1000).rounded(.down)
        xpSeconds=r.xpSeconds.map{Int(min(Double(seconds),max(0,$0)))}
        custom=r.custom ? true:nil
    }
}
