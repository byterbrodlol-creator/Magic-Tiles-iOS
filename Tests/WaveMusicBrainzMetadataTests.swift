import Foundation

@main struct WaveMusicBrainzMetadataTests {
    static func main() {
        precondition(WaveMusicBrainzMetadata.discoveryTag(for: ["rock", "indie pop"]) == "indie pop")
        precondition(WaveMusicBrainzMetadata.discoveryTag(for: ["happy", "unknown"]) == nil)
        let artists: [MusicBrainzArtist] = [
            .init(id: "a", name: "Related artist", disambiguation: nil, tags: ["Indie Pop"]),
            .init(id: "b", name: "Other", disambiguation: nil, tags: ["indie rock"]),
            .init(id: "c", name: "Untagged", disambiguation: nil, tags: [])
        ]
        precondition(WaveMusicBrainzMetadata.relatedNames(artists, tagged: "indie pop") == ["Related artist"])
        precondition(WaveMusicBrainzMetadata.curatedMoodCandidates(for: .any, startAt: 0).isEmpty)
        for mood in WaveMood.allCases where mood != .any {
            let first = WaveMusicBrainzMetadata.curatedMoodCandidates(for: mood, startAt: 0)
            let next = WaveMusicBrainzMetadata.curatedMoodCandidates(for: mood, startAt: 5)
            precondition(first.count == 8 && Set(first.map(\.artist)).count == 8)
            precondition(first.allSatisfy {
                guard case .telegramQuery = $0.backend else { return false }
                return $0.mood == mood && !$0.canSave
            })
            precondition(!Set(next.map(\.id)).subtracting(first.map(\.id)).isEmpty)
            let ranked = WaveRanking.rank(first, mood: mood, known: Set(first.dropFirst().map(\.id)),
                                          blocked: [], preferredArtists: [], preferredGenres: [], limit: 3)
            precondition(ranked.count == 1 && ranked.first?.id == first.first?.id)
        }

        let recordingID = "7da22bd0-dc6b-4691-a10c-b27190a5468c"
        let artistID = "1b0ce841-9fb5-4db4-bf6c-030572baecfb"
        let track = WaveTelegramSuggestion(artist: "Known Artist", title: "Known Song", duration: 185)
        func mb(_ id: String, title: String = "Known Song", artist: String = "Known Artist",
                duration: Double? = 188, tags: [String] = ["calm", "trip hop"]) -> MusicBrainzRecording {
            .init(id: id, title: title, artist: artist, artistID: artistID, duration: duration, releaseYear: 1998,
                  album: "Record", genre: "electronic", tags: tags, disambiguation: nil)
        }
        let candidate = WaveMusicBrainzMetadata.shortlisted(telegram: [track], recordings: [mb(recordingID)],
                                                              preferredArtist: track.artist, mood: .calm)
        assert(candidate.count == 1 && candidate[0].duration == 185 && candidate[0].mood == .calm)
        precondition(candidate[0].musicBrainzArtistID == artistID && candidate[0].album == "Record")
        precondition(WaveRanking.catalogueIdentity(candidate[0]) == "musicbrainz-recording:" + recordingID)
        precondition(WaveRanking.rank(candidate, mood: .calm, known: [], blocked: ["musicbrainz-recording:" + recordingID],
                                      preferredArtists: [], preferredGenres: [], limit: 1).isEmpty)
        assert(candidate[0].genre == "electronic" && candidate[0].subgenre == "trip hop" && candidate[0].releaseYear == 1998)
        let missing = WaveMusicBrainzMetadata.shortlisted(telegram: [track], recordings: [],
                                                            preferredArtist: track.artist, mood: .any)
        assert(missing.count == 1 && missing[0].mood == nil)
        assert(WaveMusicBrainzMetadata.shortlisted(telegram: [track], recordings: [mb("a", tags: ["ambient", "trip hop"])],
                                                   preferredArtist: track.artist, mood: .calm).isEmpty)
        assert(WaveMusicBrainzMetadata.shortlisted(telegram: [track], recordings: [mb("a", tags: ["sad", "calm"])],
                                                   preferredArtist: track.artist, mood: .calm).isEmpty)
        assert(WaveMusicBrainzMetadata.shortlisted(telegram: [track], recordings: [mb("a"), mb("b")],
                                                   preferredArtist: track.artist, mood: .calm).isEmpty)
        assert(WaveMusicBrainzMetadata.shortlisted(telegram: [], recordings: [mb("a", artist: "Wrong")],
                                                   preferredArtist: track.artist, mood: .any).isEmpty)
        let publicOnly = WaveMusicBrainzMetadata.shortlisted(telegram: [], recordings: [mb("a")],
                                                               preferredArtist: track.artist, mood: .calm)
        guard case .telegramQuery = publicOnly.first?.backend else { fatalError("must resolve Telegram before playback") }
        let audio = TelegramMusicTrack(chatID: 1, messageID: 2, fileID: 3, title: track.title, artist: track.artist,
                                      duration: 245, size: 12)
        let wrongLength = WaveCandidate(id: "tg", title: track.title, artist: track.artist, duration: 245,
                                        backend: .telegram(audio), canSave: true)
        assert(WaveMusicBrainzMetadata.attach(to: wrongLength, query: candidate[0]) == nil)
        let matching = WaveCandidate(id: "tg", title: track.title, artist: track.artist, duration: 184,
                                     backend: .telegram(audio), canSave: true)
        let ready = WaveMusicBrainzMetadata.attach(to: matching, query: candidate[0])
        assert(ready?.mood == .calm && ready?.releaseYear == 1998 && ready?.duration == 184)
        precondition(ready?.album == "Record" && ready?.musicBrainzRecordingID == recordingID)
        print("Wave MusicBrainz enrichment tests passed")
    }
}
