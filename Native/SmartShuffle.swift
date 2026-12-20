import Foundation

/// Local fallback for offline, limited-network and signed-out listening. Use
/// Wave's actual profile and ranking, without issuing a provider lookup.
enum SmartShuffleRanking {
    static func rank(library: [SavedTrack], queue: OfflineQueue, profile: String) -> [UUID] {
        let history = WaveHistory.load(storageKey: profile)
        let saved = Set(history.saved.values)
        let played = Set(queue.history).union([queue.current].compactMap { $0 })
        let members = Set(queue.upcoming)
        var known = Set<String>(), fingerprints = Set<String>()
        for track in library where played.contains(track.id) || (members.contains(track.id) && track.cloud != nil) {
            known.insert(WaveRanking.identity(title: track.displayTitle, artist: track.artist))
            fingerprints.insert(track.fingerprint)
        }
        var preferred = Set<UUID>()
        var candidates: [WaveCandidate] = []
        // Never introduce a second copy of a song already in the source.
        for inSource in [true, false] {
            for track in library where members.contains(track.id) == inSource {
                if Task.isCancelled { return [] }
                guard !played.contains(track.id), track.cloud == nil, track.unavailable != true,
                      fingerprints.insert(track.fingerprint).inserted else { continue }
                let alias = WaveRanking.identity(title: track.displayTitle, artist: track.artist)
                guard !known.contains(alias) else { continue }
                if inSource { known.insert(alias) }
                if !inSource || saved.contains(track.id) { preferred.insert(track.id) }
                candidates.append(.init(id: track.id.uuidString, title: track.displayTitle,
                    artist: track.artist, duration: track.duration, album: track.metadata?.album,
                    backend: .telegramQuery, canSave: false))
            }
        }
        let result = WaveRanking.rank(candidates, mood: .any, known: [], blocked: history.blocked,
            preferredArtists: history.discoveryArtists(), preferredGenres: history.genres,
            limit: candidates.count, taste: history.taste()).compactMap { UUID(uuidString: $0.id) }
        return result.filter { preferred.contains($0) } + result.filter { !preferred.contains($0) }
    }
}
