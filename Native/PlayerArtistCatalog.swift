import Foundation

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
        let title: String
        let extract: String?
        let fullurl: URL?
        let thumbnail: Thumbnail?
    }
    private struct Pages: Decodable {
        struct Query: Decodable { let pages: [Article] }
        let query: Query
    }
    private struct Results<T: Decodable>: Decodable {
        let results: [T]
    }
    private struct AlbumResponse: Decodable {
        struct Item: Decodable {
            let wrapperType: String
            let song: Song?
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: Keys.self)
                wrapperType = try box.decode(String.self, forKey: .wrapperType)
                song = wrapperType == "track" ? try Song(from: decoder) : nil
            }
            enum Keys: String, CodingKey { case wrapperType }
        }
        let results: [Item]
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
        return data.results.compactMap(\.song)
    }
    static func related(to song: Song) async -> [String] {
        struct Chart: Decodable {
            struct Feed: Decodable {
                struct Entry: Decodable {
                    struct Genre: Decodable { let name: String }
                    let artistName: String
                    let genres: [Genre]
                }
                let results: [Entry]
            }
            let feed: Feed
        }
        guard let genre = song.primaryGenreName,
              let data: Chart = try? await request("https://rss.marketingtools.apple.com/api/v2/us/music/most-played/100/songs.json", [:]) else { return [] }
        var seen: Set<String> = [song.artistName.lowercased()]
        return Array(data.feed.results.filter { entry in
            entry.genres.contains { same($0.name, genre) } && seen.insert(entry.artistName.lowercased()).inserted
        }.prefix(8).map(\.artistName))
    }
    static func article(_ name: String) async -> Article? {
        let languages = Locale.preferredLanguages.first?.hasPrefix("ru") == true ? ["ru","en"] : ["en","ru"]
        for lang in languages {
            if Task.isCancelled { return nil }
            let suffixes = lang == "ru" ? ["группа","певица","музыкант"] : ["band","singer","musician"]
            let titles = [name] + suffixes.map { "\(name) (\($0))" }
            let data: Pages? = try? await request("https://\(lang).wikipedia.org/w/api.php",
                ["format":"json","formatversion":"2","action":"query","redirects":"1",
                 "prop":"extracts|pageimages|info","inprop":"url","exintro":"1","explaintext":"1",
                 "exchars":"680","exlimit":"max","pithumbsize":"900","titles":titles.joined(separator:"|")])
            let pages = data?.query.pages.filter { page in
                guard let text = page.extract?.lowercased() else { return false }
                return ["групп","музык","пев","рэпер","исполн","дуэт","band","singer","music","rapper","duo","producer"].contains { text.contains($0) }
            } ?? []
            if let page = pages.first(where: { $0.title.contains("(") }) ?? pages.first { return page }
        }
        return nil
    }
}
