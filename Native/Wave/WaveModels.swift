import Foundation

enum WaveMood: String, CaseIterable, Codable, Hashable, Sendable {
    case any, joy, sad, calm, energy
}

enum WaveBackend: Sendable {
    case audius(OnlineMusicTrack), archive(ArchiveRecording), telegram(TelegramMusicTrack)

    var isPlayable: Bool {
        switch self {
        case .audius(let track): return track.canStream
        case .archive(let recording): return recording.canStream
        case .telegram: return true
        }
    }
}

struct WaveCandidate: Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    let genre: String?
    let mood: WaveMood?
    let artwork: URL?
    let duration: Double
    let backend: WaveBackend
    let canSave: Bool

    init(id: String, title: String, artist: String, genre: String? = nil,
         mood: WaveMood? = nil, artwork: URL? = nil, duration: Double = 0,
         backend: WaveBackend, canSave: Bool) {
        self.id = id
        self.title = title
        self.artist = artist
        self.genre = genre
        self.mood = mood
        self.artwork = artwork
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.backend = backend
        self.canSave = canSave
    }
}
