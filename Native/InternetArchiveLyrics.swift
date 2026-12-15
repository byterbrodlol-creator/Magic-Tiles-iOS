import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Deliberately conservative: match the actual recording, not just a similarly named song.
actor InternetArchiveLyrics {
    private struct Entry { let value: String?; let expires: Date }
    static let shared = InternetArchiveLyrics()
    private var cache: [String: Entry] = [:]
    struct Match: Decodable {
        let trackName: String
        let artistName: String
        let albumName: String?
        let duration: Double
        let syncedLyrics: String?
    }

    func lookup(_ track: ArchiveRecording, audioDuration: Double? = nil) async -> String? {
        guard let length = audioDuration ?? track.duration, length.isFinite, length > 0, length < 86_400,
              !track.title.isEmpty, !track.artist.isEmpty else { return nil }
        let key = [track.title, track.artist, track.album, String(Int(length.rounded()))].joined(separator: "\u{1F}")
        if let hit = cache[key], hit.expires > Date() { return hit.value }
        let exact: [URLQueryItem] = [.init(name: "track_name", value: track.title), .init(name: "artist_name", value: track.artist),
                                  .init(name: "album_name", value: track.album), .init(name: "duration", value: String(Int(length.rounded())))]
        if let result: Match = await fetch("get", query: exact), let lyrics = Self.match([result], track: track, duration: length) {
            store(key, lyrics); return lyrics
        }
        guard !Task.isCancelled, let candidates: [Match] = await fetch("search", query: Array(exact.prefix(2))) else { return nil }
        let lyrics = Self.match(candidates, track: track, duration: length)
        if !Task.isCancelled { store(key, lyrics) }
        return lyrics
    }

    private func store(_ key: String, _ value: String?) {
        if cache.count >= 128 { cache.removeAll(keepingCapacity: true) }
        cache[key] = Entry(value: value, expires: Date().addingTimeInterval(value == nil ? 600 : 3_600))
    }

    private func fetch<T: Decodable>(_ path: String, query: [URLQueryItem]) async -> T? {
        var url = URLComponents(string: "https://lrclib.net/api/\(path)")
        url?.queryItems = query
        guard let endpoint = url?.url else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 6)
        request.setValue("MagicTiles-iOS/Archive", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host?.lowercased() == "lrclib.net", http.url?.scheme == "https",
              data.count <= 512 * 1024, !Task.isCancelled else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func match(_ values: [Match], track: ArchiveRecording, duration: Double) -> String? {
        let title = normalize(track.title), artist = normalize(track.artist), album = normalize(track.album)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let candidates = values.filter { row in
            guard let lyrics = row.syncedLyrics, !lyrics.isEmpty, lyrics.utf8.count <= 16_000,
                  row.duration.isFinite, abs(row.duration - duration) <= 2 else { return false }
            return normalize(row.trackName) == title && normalize(row.artistName) == artist
        }
        let exactAlbum = candidates.filter { normalize($0.albumName ?? "") == album }
        if let first = exactAlbum.min(by: { abs($0.duration - duration) < abs($1.duration - duration) }) {
            return first.syncedLyrics
        }
        // Ambiguous versions at the same duration can drift even with matching title.
        let distinct = Set(candidates.compactMap(\.syncedLyrics))
        return distinct.count == 1 ? distinct.first : nil
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}
