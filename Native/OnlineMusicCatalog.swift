import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum OnlineMusicError: Error { case invalidResponse, invalidAudio, unavailable }

enum OnlineMusicSource: String, CaseIterable, Sendable {
    case audius = "Audius", saavn = "JioSaavn"
}

struct OnlineMusicTrack: Identifiable, Sendable {
    let source: OnlineMusicSource
    let remoteID: String
    let title: String
    let artist: String
    let artwork: URL?
    let page: URL?
    let duration: Int
    let canDownload: Bool
    let canStream: Bool
    var id: String { source.rawValue + ":" + remoteID }
}

struct OnlineMusicBatch: Sendable {
    let tracks: [OnlineMusicTrack]
    let failed: [OnlineMusicSource]
}

enum OnlineMusicCatalog {
    private static let audius = URL(string: "https://api.audius.co/v1")!
    private static let saavn = URL(string: "https://saavn.dev/api/search/songs")!
    static let maxAudioBytes = 100 * 1024 * 1024

    static func endpoint(_ base: URL, parameters: [String: String]) -> URL? {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }

    static func safeURL(_ value: String?, host: String? = nil) -> URL? {
        guard let value = value, let url = URL(string: value), url.scheme == "https",
              let domain = url.host?.lowercased(), url.user == nil, url.password == nil else { return nil }
        if let host = host, domain != host && !domain.hasSuffix("." + host) { return nil }
        return url
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private struct AudiusResponse: Decodable { let data: [AudiusTrack] }
    private struct AudiusTrack: Decodable {
        struct User: Decodable { let name: String; let handle: String? }
        let id: String; let title: String; let user: User
        // Audius also puts an array of mirror hosts inside artwork. Decode just
        // the size keys we use, never treat every (including future) field as a URL.
        struct Artwork: Decodable {
            enum Key: String, CodingKey { case medium = "480x480", small = "150x150", large = "1000x1000" }
            let urls: [String]
            init(from decoder: Decoder) {
                guard let values = try? decoder.container(keyedBy: Key.self) else { urls = []; return }
                urls = [Key.medium, .small, .large].compactMap { try? values.decode(String.self, forKey: $0) }
            }
        }
        let duration: Int?; let artwork: Artwork?
        let permalink: String?
        let is_downloadable: Bool?; let downloadable: Bool?
        let is_stream_gated: Bool?; let is_download_gated: Bool?
        let is_unlisted: Bool?; let is_purchaseable: Bool?
        let stream_conditions: Condition?; let download_conditions: Condition?
        // The mere presence of a non-null condition is enough to disable anonymous access.
        struct Condition: Decodable { init(from decoder: Decoder) throws {} }
    }
    private struct SaavnResponse: Decodable {
        struct DataPage: Decodable { let results: [Song] }
        let data: DataPage
        struct Song: Decodable {
            struct Image: Decodable { let url: String }
            struct Artists: Decodable {
                struct Artist: Decodable { let name: String }
                let primary: [Artist]?
            }
            let id: String; let name: String; let duration: Int?
            let url: String?; let image: [Image]?; let artists: Artists?
        }
    }
    static func decode(_ data: Data, source: OnlineMusicSource) throws -> [OnlineMusicTrack] {
        let decoder = JSONDecoder()
        switch source {
        case .audius:
            return try decoder.decode(AudiusResponse.self, from: data).data.compactMap { track in
                guard validID(track.id), !track.title.isEmpty, track.is_unlisted != true else { return nil }
                let artwork = track.artwork?.urls.lazy.compactMap { safeURL($0) }.first
                let page = track.permalink.flatMap { value in
                    value.hasPrefix("/") && !value.hasPrefix("//") ? safeURL("https://audius.co" + value, host: "audius.co") : nil
                }
                let purchase = track.is_purchaseable == true
                return OnlineMusicTrack(source: source, remoteID: track.id, title: track.title, artist: track.user.name,
                    artwork: artwork, page: page, duration: max(0, track.duration ?? 0),
                    canDownload: (track.is_downloadable == true || track.downloadable == true) && !purchase && track.is_download_gated != true && track.download_conditions == nil,
                    canStream: !purchase && track.is_stream_gated != true && track.stream_conditions == nil)
            }
        case .saavn:
            return try decoder.decode(SaavnResponse.self, from: data).data.results.compactMap { track in
                guard validID(track.id), !track.name.isEmpty, let page = safeURL(track.url, host: "jiosaavn.com") else { return nil }
                return OnlineMusicTrack(source: source, remoteID: track.id, title: track.name,
                    artist: track.artists?.primary?.map(\.name).joined(separator: ", ") ?? "",
                    artwork: track.image?.reversed().compactMap { safeURL($0.url) }.first,
                    page: page, duration: max(0, track.duration ?? 0), canDownload: false, canStream: false)
            }
        }
    }

    static func search(_ query: String, sources: [OnlineMusicSource] = OnlineMusicSource.allCases) async throws -> OnlineMusicBatch {
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !query.isEmpty else { return OnlineMusicBatch(tracks: [], failed: []) }
        return try await withThrowingTaskGroup(of: (OnlineMusicSource, [OnlineMusicTrack]?).self) { group in
            for source in sources {
                group.addTask {
                    do {
                        let base = source == .audius ? audius.appendingPathComponent("tracks/search") : saavn
                        guard let url = endpoint(base, parameters: ["query": query, "limit": "25"]) else { throw OnlineMusicError.invalidResponse }
                        var request = URLRequest(url: url, timeoutInterval: 15)
                        request.setValue("application/json", forHTTPHeaderField: "Accept")
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                              data.count <= 4 * 1024 * 1024 else { throw OnlineMusicError.invalidResponse }
                        return (source, try decode(data, source: source))
                    } catch {
                        try Task.checkCancellation()
                        return (source, nil)
                    }
                }
            }
            var batches: [OnlineMusicSource: [OnlineMusicTrack]] = [:], failed: [OnlineMusicSource] = []
            for try await (source, items) in group {
                if let items = items { batches[source] = items } else { failed.append(source) }
            }
            var seen = Set<String>()
            let tracks = (0..<25).flatMap { index in sources.compactMap { source in
                let items = batches[source] ?? []
                return index < items.count ? items[index] : nil
            }}.filter { seen.insert($0.id).inserted }
            return OnlineMusicBatch(tracks: tracks, failed: failed)
        }
    }

    static func audioURL(_ track: OnlineMusicTrack, download: Bool) -> URL? {
        guard track.source == .audius, validID(track.remoteID),
              (download ? track.canDownload : track.canStream) else { return nil }
        return audius.appendingPathComponent("tracks").appendingPathComponent(track.remoteID)
            .appendingPathComponent(download ? "download" : "stream")
    }

    static func externalSearch(_ query: String, youtube: Bool) -> URL? {
        let base = youtube ? URL(string: "https://music.youtube.com/search") : URL(string: "https://soundcloud.com/search/sounds")
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard let base = base, !query.isEmpty else { return nil }
        return endpoint(base, parameters: ["q": query])
    }
}
