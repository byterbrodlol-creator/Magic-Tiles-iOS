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
    let releaseYear: Int?
    let backend: WaveBackend
    let canSave: Bool

    var tasteFeatures: WaveTasteVector.Features {
        .init(artist: artist, genre: genre, mood: mood, releaseYear: releaseYear)
    }

    init(id: String, title: String, artist: String, genre: String? = nil,
         mood: WaveMood? = nil, artwork: URL? = nil, duration: Double = 0,
         releaseYear: Int? = nil, backend: WaveBackend, canSave: Bool) {
        self.id = id
        self.title = title
        self.artist = artist
        self.genre = genre
        self.mood = mood
        self.artwork = artwork
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.releaseYear = releaseYear
        self.backend = backend
        self.canSave = canSave
    }
}
