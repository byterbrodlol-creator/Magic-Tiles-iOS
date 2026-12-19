import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Keep catalogue IDs separate from the local queue's UUIDs. A search result
// is never an audio file. Playback always goes through OfflinePlayback.
enum PlayerArtistCatalog {
    struct Song: Decodable, Identifiable {
        let trackId: Int64
        let trackName: String
        let artistName: String
        let artistId: Int64
        let collectionName: String?
        let artworkUrl100: URL?
        let trackViewUrl: URL?
        let previewUrl: URL?
        var promotionStoreURL: URL? {
            guard let link = trackViewUrl,
                  var components = URLComponents(url: link, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == "https",
                  let host = components.host?.lowercased(),
                  ["music.apple.com", "itunes.apple.com"].contains(host),
                  components.user == nil, components.password == nil, components.port == nil else { return nil }
            let identifier = String(trackId)
            guard components.queryItems?.contains(where: { $0.name == "i" && $0.value == identifier }) == true
                    || components.path.split(separator: "/").last == identifier[...] else { return nil }
            components.host = "itunes.apple.com"
            components.queryItems = (components.queryItems ?? []).filter { $0.name != "app" }
                + [.init(name: "app", value: "itunes")]
            return components.url
        }
        var promotionalPreview: URL? {
            guard promotionStoreURL != nil,
                  let previewUrl, previewUrl.scheme?.lowercased() == "https",
                  let host = previewUrl.host?.lowercased(),
                  host.hasSuffix(".itunes.apple.com"),
                  previewUrl.user == nil, previewUrl.password == nil, previewUrl.port == nil else { return nil }
            return previewUrl
        }
        let trackTimeMillis: Int?
        let primaryGenreName: String?
        var id: Int64 { trackId }
    }
    struct Release: Decodable, Identifiable {
        let collectionId: Int64
        let collectionName: String
        let artistName: String
        let artistId: Int64
        let artworkUrl100: URL?
        let releaseDate: String?
        let trackCount: Int?
        var id: Int64 { collectionId }
    }
    struct Article: Decodable {
        struct Thumbnail: Decodable { let source: URL }
        struct Properties: Decodable { let disambiguation: String? }
        let title: String
        let extract: String?
        let fullurl: URL?
        let thumbnail: Thumbnail?
        let pageprops: Properties?
    }
    private struct Pages: Decodable {
        struct Query: Decodable { let pages: [Article] }
        let query: Query
    }
    private struct Results<T: Decodable>: Decodable {
        let results: [T]
    }
    struct AlbumResponse: Decodable {
        struct Item: Decodable {
            let wrapperType: String
            let song: Song?
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: Keys.self)
                wrapperType = (try? box.decode(String.self, forKey: .wrapperType)) ?? ""
                let kind = try? box.decode(String.self, forKey: .kind)
                song = wrapperType == "track" && (kind == nil || kind == "song") ? (try? Song(from: decoder)) : nil
            }
            enum Keys: String, CodingKey { case wrapperType, kind }
        }
        let results: [Item]
        var songs: [Song] {
            var seen = Set<Int64>()
            return results.compactMap(\.song).filter { $0.id > 0 && seen.insert($0.id).inserted }
        }
    }
    static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(
            rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
    private static func request<T: Decodable>(_ path: String, _ params: [String:String]) async throws -> T {
        guard let base = URL(string: path),
              let url = OnlineMusicCatalog.endpoint(base, parameters: params) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 14)
        request.setValue("MagicTiles-iOS/1.0 (artist profile; https://github.com/byterbrodlol-creator/Magic-Tiles-iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
    static func trustedArtwork(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".mzstatic.com"), url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }

    struct DeezerAlbum: Decodable {
        struct Artist: Decodable { let name: String }
        let id: Int64
        let title: String
        let artist: Artist
        let nb_tracks: Int?
        let release_date: String?
    }
    private struct DeezerResults<T: Decodable>: Decodable { let data: [T] }
    private struct DeezerSong: Decodable {
        struct Album: Decodable { let title: String; let cover_medium: URL? }
        let title: String
        let artist: DeezerAlbum.Artist
        let album: Album
    }

    static func selectDeezerAlbum(_ found: [DeezerAlbum], title: String, artist: String,
                                 count: Int?, date: String?) -> DeezerAlbum? {
        let matches = found.filter {
            $0.id > 0 && same($0.title, title) && same($0.artist.name, artist)
                && (count == nil || $0.nb_tracks == nil || $0.nb_tracks == count)
        }
        let unique = Dictionary(grouping: matches, by: \.id).values.compactMap(\.first)
        if unique.count == 1 { return unique.first }
        if let date {
            let dated = unique.filter { $0.release_date.map { String($0.prefix(10)) } == String(date.prefix(10)) }
            if dated.count == 1 { return dated.first }
        }
        return nil
    }

    struct TelegramAlbumReference {
        struct Track: Decodable {
            let id: Int64
            let title: String
            let artist: DeezerAlbum.Artist
            let duration: Double?
        }
        let id: Int64
        let link: URL
        let tracks: [Track]
    }

    private struct DeezerAlbumDetails: Decodable {
        let id: Int64
        let title: String
        let artist: DeezerAlbum.Artist
        let nb_tracks: Int
        let tracks: DeezerResults<TelegramAlbumReference.Track>
    }

    static func telegramAlbumReference(_ release: Release, maximumCount: Int) async throws -> TelegramAlbumReference? {
        let safeArtist = release.artistName.replacingOccurrences(of: "\"", with: " ")
        let safeTitle = release.collectionName.replacingOccurrences(of: "\"", with: " ")
        let results: DeezerResults<DeezerAlbum> = try await request("https://api.deezer.com/search/album",
            ["q": "artist:\"\(safeArtist)\" album:\"\(safeTitle)\"", "limit": "30"])
        guard let candidate = selectDeezerAlbum(results.data, title: release.collectionName, artist: release.artistName,
                                                 count: release.trackCount, date: release.releaseDate),
              let link = URL(string: "https://www.deezer.com/album/\(candidate.id)") else { return nil }
        let details: DeezerAlbumDetails = try await request("https://api.deezer.com/album/\(candidate.id)", [:])
        let trackList = details.tracks.data
        let count = details.nb_tracks
        guard details.id == candidate.id, (1...maximumCount).contains(count), trackList.count == count,
              release.trackCount.map({ $0 == count }) != false,
              same(details.title, release.collectionName), same(details.artist.name, release.artistName),
              Set(trackList.map(\.id)).count == count,
              trackList.allSatisfy({ $0.id > 0 && !$0.title.isEmpty && !$0.artist.name.isEmpty }) else { return nil }
        return .init(id:candidate.id, link:link, tracks:trackList)
    }

    static func exactInternetArtwork(title: String, artist: String, album: String?) async -> URL? {
        guard let album, !album.isEmpty,
              let results: DeezerResults<DeezerSong> = try? await request("https://api.deezer.com/search",
                  ["q": "\(artist) \(title)", "limit": "20"]) else { return nil }
        let urls = Set(results.data.filter {
            same($0.title, title) && same($0.artist.name, artist) && same($0.album.title, album)
        }.compactMap { trustedDeezerArtwork($0.album.cover_medium) })
        return urls.count == 1 ? urls.first : nil
    }

    static func trustedDeezerArtwork(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              host == "cdn-images.dzcdn.net" || host.hasSuffix(".dzcdn.net"),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }

    static func songs(_ name: String, seed: String) async throws -> [Song] {
        let data: Results<Song> = try await request("https://itunes.apple.com/search",
            ["term":name,"entity":"song","attribute":"artistTerm","limit":"150"])
        let matches = data.results.filter { same($0.artistName, name) }
        let target = matches.first { same($0.trackName, seed) } ?? matches.first
        var seen = Set<Int64>()
        return matches.filter { $0.artistId == target?.artistId && seen.insert($0.id).inserted }
    }
    static func releases(_ name: String, artistID: Int64?) async throws -> [Release] {
        let data: Results<Release> = try await request("https://itunes.apple.com/search",
            ["term":name,"entity":"album","attribute":"artistTerm","limit":"100"])
        var seen = Set<Int64>()
        return data.results.filter {
            same($0.artistName, name) && (artistID == nil || $0.artistId == artistID) && seen.insert($0.id).inserted
        }
    }
    static func tracks(_ release: Release) async throws -> [Song] {
        let data: AlbumResponse = try await request("https://itunes.apple.com/lookup",
            ["id":String(release.id),"entity":"song","limit":"200"])
        return data.songs
    }
    struct RelatedArtist: Decodable, Identifiable, Sendable {
        let id: Int64
        let name: String
        let picture_medium: URL?
        var portrait: URL? { PlayerArtistCatalog.trustedArtistPortrait(picture_medium) }
    }

    /// The format is artist-specific. Album photos and the provider's blank
    /// image do not meet this contract and aren't shown as artist portraits.
    static func trustedArtistPortrait(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", url.host?.lowercased() == "cdn-images.dzcdn.net",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 4, parts[0] == "images", parts[1] == "artist",
              parts[2].count == 32, parts[2].utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }),
              parts[3] == "250x250-000000-80-0-0.jpg" else { return nil }
        return url
    }

    private static func validArtistName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 120
            && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func exactRelatedSeed(_ rows: [RelatedArtist], name: String) -> Int64? {
        let ids = Set(rows.filter { $0.id > 0 && validArtistName($0.name) && same($0.name, name) }.map(\.id))
        return ids.count == 1 ? ids.first : nil
    }

    static func filterRelated(_ rows: [RelatedArtist], excluding id: Int64, name: String) -> [RelatedArtist] {
        var seenIDs: Set<Int64> = [id]
        var seenNames = [name]
        var output: [RelatedArtist] = []
        for artist in rows where artist.id > 0 && validArtistName(artist.name) {
            guard !seenNames.contains(where: { same($0, artist.name) }),
                  seenIDs.insert(artist.id).inserted else { continue }
            seenNames.append(artist.name)
            output.append(artist)
            if output.count == 8 { break }
        }
        return output
    }

    static func related(to name: String) async -> [RelatedArtist] {
        guard validArtistName(name), !Task.isCancelled,
              let matches: DeezerResults<RelatedArtist> = try? await request(
                "https://api.deezer.com/search/artist", ["q": name, "limit": "20"]),
              let id = exactRelatedSeed(matches.data, name: name), !Task.isCancelled,
              let response: DeezerResults<RelatedArtist> = try? await request(
                "https://api.deezer.com/artist/\(id)/related", ["limit": "12"]) else { return [] }
        return filterRelated(response.data, excluding: id, name: name)
    }

    static func exactArtistArticle(_ title: String, for name: String) -> Bool {
        let endings = ["band", "singer", "musician", "rapper", "producer", "duo",
                       "группа", "певица", "певец", "музыкант", "рэпер", "дуэт"]
        return same(title, name) || endings.contains { same(title, "\(name) (\($0))") }
    }

    static func identifiesArtist(_ intro: String) -> Bool {
        let start = String(intro.lowercased().prefix(360))
        guard let separator = start.range(of: #"\b(?:is|are|was|were)\s|\s[—–-]\s"#,
                                          options: .regularExpression) else { return false }
        let lead = String(start[separator.upperBound...].prefix(130))
        guard let role = lead.range(of: #"\b(?:singer(?:-songwriter)?|musician|rapper|composer|vocalist|duo|band|music group|рэпер\p{L}*|пев\p{L}*|групп\p{L}*|музыкант\p{L}*|исполнитель\p{L}*|дуэт\p{L}*)\b"#,
                                   options: .regularExpression) else { return false }
        let object = lead.range(of: #"\b(?:album|single|song|film|novel|festival|soundtrack|record label|альбом\p{L}*|песн\p{L}*|фильм\p{L}*|роман\p{L}*|фестивал\p{L}*)\b"#,
                                options: .regularExpression)
        return object.map { role.lowerBound < $0.lowerBound } ?? true
    }

    static func exactPortraitURL(_ name: String) async -> URL? {
        guard validArtistName(name) else { return nil }
        return await article(name, exact: true)?.thumbnail?.source
    }

    static func article(_ name: String, exact: Bool = false) async -> Article? {
        let languages = Locale.preferredLanguages.first?.hasPrefix("ru") == true ? ["ru","en"] : ["en","ru"]
        for lang in languages {
            if Task.isCancelled { return nil }
            let suffixes = lang == "ru" ? ["группа","певица","музыкант"] : ["band","singer","musician"]
            let titles = [name] + suffixes.map { "\(name) (\($0))" }
            let data: Pages? = try? await request("https://\(lang).wikipedia.org/w/api.php",
                ["format":"json","formatversion":"2","action":"query","redirects":"1",
                 "prop":"extracts|pageimages|info|pageprops","inprop":"url","exintro":"1","explaintext":"1",
                 "exchars":"680","exlimit":"max","pithumbsize":"900","titles":titles.joined(separator:"|")])
            let pages = data?.query.pages.filter { page in
                guard let text = page.extract?.lowercased() else { return false }
                if exact {
                    return exactArtistArticle(page.title, for: name) && page.thumbnail != nil
                        && page.pageprops?.disambiguation == nil && identifiesArtist(text)
                }
                return ["групп","музык","пев","рэпер","исполн","дуэт","band","singer","music","rapper","duo","producer"].contains { text.contains($0) }
            } ?? []
            if let page = pages.first(where: { $0.title.contains("(") }) ?? pages.first { return page }
        }
        return nil
    }
}
