import Foundation

enum WaveMood: String, CaseIterable, Codable, Hashable, Sendable {
    case any, joy, sad, calm, energy
}

enum WaveBackend: Sendable {
    /// Shortlisted metadata; the bot must resolve this exact title before download.
    case telegramQuery
    case telegram(TelegramMusicTrack)
}

struct WaveCandidate: Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    let genre: String?
    let subgenre: String?
    let mood: WaveMood?
    let artwork: URL?
    let duration: Double
    let releaseYear: Int?
    let album: String?
    let musicBrainzRecordingID: String?
    let musicBrainzArtistID: String?
    let backend: WaveBackend
    let canSave: Bool

    func withArtwork(_ url: URL) -> Self {
        .init(id: id, title: title, artist: artist, genre: genre, mood: mood, artwork: url,
              duration: duration, releaseYear: releaseYear, subgenre: subgenre, album: album,
              musicBrainzRecordingID: musicBrainzRecordingID, musicBrainzArtistID: musicBrainzArtistID,
              backend: backend, canSave: canSave)
    }

    var tasteFeatures: WaveTasteVector.Features {
        .init(artist: artist, genre: genre, mood: mood, releaseYear: releaseYear, subgenre: subgenre)
    }

    init(id: String, title: String, artist: String, genre: String? = nil,
         mood: WaveMood? = nil, artwork: URL? = nil, duration: Double = 0,
         releaseYear: Int? = nil, subgenre: String? = nil, album: String? = nil,
         musicBrainzRecordingID: String? = nil, musicBrainzArtistID: String? = nil,
         backend: WaveBackend, canSave: Bool) {
        self.id = id
        self.title = title
        self.artist = artist
        self.genre = genre
        self.subgenre = subgenre
        self.mood = mood
        self.artwork = artwork
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.releaseYear = releaseYear
        self.album = album
        self.musicBrainzRecordingID = musicBrainzRecordingID
        self.musicBrainzArtistID = musicBrainzArtistID
        self.backend = backend
        self.canSave = canSave
    }
}

/// Describes one real preparation or save operation. Streaming has no byte
/// denominator; the UI must not present a playable stream as an offline file.
struct WaveTrackProgress: Equatable, Sendable {
    enum Stage: Equatable, Sendable { case stream, download, verify, importing }
    let trackID: String
    let title: String
    let stage: Stage
    let fraction: Double?

    init(trackID: String, title: String, stage: Stage, fraction: Double? = nil) {
        self.trackID = trackID
        self.title = title
        self.stage = stage
        if stage == .download, let fraction, fraction.isFinite, (0...1).contains(fraction) {
            self.fraction = fraction
        } else {
            self.fraction = nil
        }
    }

    /// Avoid waking the whole player on every TDLib chunk. Keep exact fractions;
    /// emit only a new visible percent and never roll back for late updates.
    func shouldReplace(_ previous: Self) -> Bool {
        guard previous.trackID == trackID, previous.stage == stage else { return true }
        guard let fraction else { return false }
        guard let old = previous.fraction else { return true }
        return Int(fraction * 100) > Int(old * 100)
    }

    static func byteFraction(received: Int64, total: Int64?) -> Double? {
        guard let total, total > 0, (0...total).contains(received) else { return nil }
        return Double(received) / Double(total)
    }
}

/// Reserves one completed unit for building the request plan, one per eligible
/// provider request, and one for applying the local ranker. Not a byte count.
struct WaveSearchWork: Equatable, Sendable {
    let sourceCount: Int
    init(sourceCount: Int) { self.sourceCount = max(1, sourceCount) }

    func fraction(completedSources: Int, ranked: Bool = false) -> Double {
        let done = min(sourceCount, max(0, completedSources))
        let ranking = ranked && done == sourceCount ? 1 : 0
        return Double(1 + done + ranking) / Double(sourceCount + 2)
    }
}
