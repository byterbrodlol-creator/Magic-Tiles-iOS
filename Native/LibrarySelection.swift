import Foundation

enum LibrarySelection {
    static func tracks(in library: [SavedTrack], playlists: [SongPlaylist],
                       query: String, filter: String, sort: String, playlistFilter: UUID?) -> [SavedTrack] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let fingerprints = playlistFilter.flatMap { id in
            playlists.first(where: { $0.id == id }).map { Set($0.fingerprints) }
        }
        let tracks=library.filter { track in
            let matches=term.isEmpty || [track.displayTitle,track.title,track.artist,track.metadata?.album ?? ""].contains{ $0.localizedCaseInsensitiveContains(term) }
            let inPlaylist=playlistFilter == nil || fingerprints?.contains(track.fingerprint)==true
            return inPlaylist && matches && (playlistFilter != nil || filter=="All" || (filter=="Completed" && track.completions>0) || (filter=="New" && track.completions==0) || (filter=="Favorites" && track.favorite==true))
        }
        switch sort {
        case "Queue": return tracks
        case "Date added": return tracks.sorted { ($0.addedAt ?? .distantPast) < ($1.addedAt ?? .distantPast) }
        case "Album": return tracks.sorted {
            let comparison = ($0.metadata?.album ?? "").localizedStandardCompare($1.metadata?.album ?? "")
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
        }
        case "Title": return tracks.sorted{$0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending}
        case "Artist": return tracks.sorted{$0.artist.localizedStandardCompare($1.artist) == .orderedAscending}
        case "Best": return tracks.sorted{$0.best>$1.best}
        case "BPM": return tracks.sorted{($0.bpm ?? 0)>($1.bpm ?? 0)}
        case "Duration": return tracks.sorted{$0.duration>$1.duration}
        default: return tracks.sorted{a,b in
            let x=a.lastPlayed ?? a.addedAt ?? .distantPast, y=b.lastPlayed ?? b.addedAt ?? .distantPast
            if x != y{return x>y};return a.id.uuidString<b.id.uuidString
        }
        }
    }
}
