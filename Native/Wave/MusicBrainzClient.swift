import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Public catalogue facts, never an audio URL or an authorization to download.
struct MusicBrainzRecording: Sendable, Equatable {
    let id: String
    let title: String
    let artist: String
    let artistID: String?
    let duration: Double?
    let releaseYear: Int?
    let album: String?
    let genre: String?
    let tags: [String]
    let disambiguation: String?
}

struct MusicBrainzArtist: Sendable, Equatable {
    let id: String
    let name: String
    let disambiguation: String?
    let tags: [String]
}

struct MusicBrainzAlbum: Sendable, Equatable {
    let id: String
    let title: String
    let artist: String?
    let releaseYear: Int?
}

/// Single shared rate budget per application process. Accepts only public
/// artist/recording/album text; there is no profile, user ID, token or server.
actor MusicBrainzClient {
    static let shared = MusicBrainzClient(cacheURL: defaultCacheURL)
    static let enabledKey = "wave.musicbrainz.metadata.enabled"
    static let maximumResponseBytes = 512 * 1024
    private static let maximumDiskBytes = 5 * 1024 * 1024
    private static let maximumDataBytes = 3 * 1024 * 1024
    private static let maximumEntries = 96
    private static let freshAge: TimeInterval = 7 * 86_400
    private static let staleAge: TimeInterval = 60 * 86_400
    private static let interval: UInt64 = 1_000_000_000

    enum Failure: Error, Equatable {
        case invalidQuery, invalidResponse, tooLarge, server(Int), overloaded
    }
    struct HTTPResult: Sendable {
        let data: Data
        let status: Int
        var retryAfter: String? = nil
    }
    typealias Transport = @Sendable (URLRequest) async throws -> HTTPResult

    struct Timing: Sendable {
        let ticks: @Sendable () -> UInt64
        let date: @Sendable () -> Date
        let sleep: @Sendable (UInt64) async throws -> Void
        static let system = Timing(ticks: { DispatchTime.now().uptimeNanoseconds }, date: { Date() },
                                   sleep: { try await Task.sleep(nanoseconds: $0) })
    }

    private struct Entry: Codable {
        let bytes: Data
        let saved: Date
    }

    private let cacheURL: URL?
    private let timing: Timing
    private let transport: Transport
    private var cache: [String: Entry] = [:]
    private var readCache = false
    private var lastCompletion: UInt64?
    private var requestInFlight = false
    private var backoffUntil: UInt64 = 0

    init(cacheURL: URL? = nil, timing: Timing = .system, transport: Transport? = nil) {
        self.cacheURL = cacheURL
        self.timing = timing
        self.transport = transport ?? { try await Self.fetch($0) }
    }

    func recordings(artist: String, title: String? = nil, moodTags: [String] = [], limit: Int = 16, offset: Int = 0,
                    offline: Bool = false) async throws -> [MusicBrainzRecording] {
        let fields = [("artistname", artist)] + (title.map { [("recording", $0)] } ?? [])
        return try await search("recording", fields: fields, anyTags: moodTags, limit: limit, offset: offset, offline: offline) { bytes in
            try JSONDecoder().decode(RecordingPage.self, from: bytes).recordings.compactMap(\.value)
        }
    }

    func artists(named name: String, limit: Int = 12, offline: Bool = false) async throws -> [MusicBrainzArtist] {
        try await search("artist", fields: [("artist", name)], limit: limit, offline: offline) { bytes in
            try JSONDecoder().decode(ArtistPage.self, from: bytes).artists.compactMap(\.value)
        }
    }

    func artists(tagged tag: String, limit: Int = 12) async throws -> [MusicBrainzArtist] {
        try await search("artist", fields: [("tag", tag)], limit: limit, offline: false) { bytes in
            try JSONDecoder().decode(ArtistPage.self, from: bytes).artists.compactMap(\.value)
        }
    }

    func albums(named name: String, artist: String? = nil, limit: Int = 12,
                offline: Bool = false) async throws -> [MusicBrainzAlbum] {
        let fields = [("releasegroup", name)] + (artist.map { [("artistname", $0)] } ?? [])
        return try await search("release-group", fields: fields, limit: limit, offline: offline) { bytes in
            try JSONDecoder().decode(AlbumPage.self, from: bytes).groups.compactMap(\.value)
        }
    }

    private func search<T: Sendable>(_ endpoint: String, fields: [(String, String)],
                                     anyTags: [String] = [], limit: Int, offset: Int = 0,
                                     offline: Bool, decode: (Data) throws -> [T]) async throws -> [T] {
        try Task.checkCancellation()
        let limit = min(25, max(1, limit))
        let offset = min(48, max(0, offset))
        var query = try fields.map { key, text in
            guard let phrase = Self.phrase(text) else { throw Failure.invalidQuery }
            return key + ":" + phrase
        }.joined(separator: " AND ")
        let tags = Array(Set(anyTags)).sorted().prefix(12)
        if !tags.isEmpty {
            let alternatives = try tags.map { tag in
                guard let phrase = Self.phrase(tag) else { throw Failure.invalidQuery }
                return "tag:" + phrase
            }
            query += " AND (" + alternatives.joined(separator: " OR ") + ")"
        }
        guard var url = URLComponents(string: "https://musicbrainz.org/ws/2/" + endpoint) else {
            throw Failure.invalidQuery
        }
        url.queryItems = [.init(name: "fmt", value: "json"), .init(name: "limit", value: String(limit)),
                          .init(name: "query", value: query)]
        if offset > 0 { url.queryItems?.append(.init(name: "offset", value: String(offset))) }
        // URI query components allow literal +; form-style servers treat it
        // as a space unless encoded, which would change real artist titles.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let address = url.url else { throw Failure.invalidQuery }
        let cacheKey = endpoint + "|" + String(limit) + (offset > 0 ? "|page=" + String(offset) : "") + "|" + query.lowercased()
        loadCache()
        func cached(maxAge: TimeInterval) -> [T]? {
            guard let entry = cache[cacheKey], (0...maxAge).contains(timing.date().timeIntervalSince(entry.saved)),
                  let values = try? decode(entry.bytes) else { return nil }
            return Array(values.prefix(limit))
        }
        if offline { return cached(maxAge: Self.staleAge) ?? [] }
        if let values = cached(maxAge: Self.freshAge) { return values }
        do {
            // Reevaluate after every suspension: concurrent callers cannot all
            // claim the same slot, and waiting on a duplicate can hit its cache.
            while true {
                try Task.checkCancellation()
                if let values = cached(maxAge: Self.freshAge) { return values }
                let now = timing.ticks()
                guard now >= backoffUntil else { throw Failure.overloaded }
                if requestInFlight {
                    try await timing.sleep(100_000_000)
                    continue
                }
                if let last = lastCompletion {
                    let elapsed = now >= last ? now - last : 0
                    if elapsed < Self.interval {
                        try await timing.sleep(Self.interval - elapsed)
                        continue
                    }
                }
                requestInFlight = true
                break
            }
            // Wait one full second after completion as well as preventing
            // queued URLSession requests from reaching the server in a burst.
            defer { lastCompletion = timing.ticks(); requestInFlight = false }
            var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            let result = try await transport(request)
            if result.status == 429 || result.status == 503 {
                let seconds = Self.retrySeconds(result.retryAfter, now: timing.date())
                let now = timing.ticks()
                let delay = UInt64(seconds * 1_000_000_000)
                backoffUntil = max(backoffUntil, now > UInt64.max - delay ? UInt64.max : now + delay)
            }
            try Task.checkCancellation()
            guard result.status == 200 else { throw Failure.server(result.status) }
            guard result.data.count <= Self.maximumResponseBytes else { throw Failure.tooLarge }
            let values = try decode(result.data)
            cache[cacheKey] = Entry(bytes: result.data, saved: timing.date())
            pruneCache()
            saveCache()
            return Array(values.prefix(limit))
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if let values = cached(maxAge: Self.staleAge) { return values }
            throw error
        }
    }

    private static func phrase(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 256,
              value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func retrySeconds(_ header: String?, now: Date) -> Double {
        guard let header, header.utf8.count <= 64 else { return 30 }
        if let seconds = Double(header), seconds.isFinite, seconds >= 0 { return min(3600, max(30, seconds)) }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let until = date.date(from: header) { return min(3600, max(30, until.timeIntervalSince(now))) }
        return 30
    }

    private static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.43.0"
        let safe = String(version.prefix(24).filter { $0.isASCII && ($0.isNumber || $0 == ".") })
        return "MagicTiles-iOS/" + (safe.isEmpty ? "0.43.0" : safe)
            + " (https://github.com/byterbrodlol-creator/Magic-Tiles-iOS)"
    }

    private static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("WaveMusicBrainz", isDirectory: true)
            .appendingPathComponent("metadata-v1.json")
    }

    private func loadCache() {
        guard !readCache else { return }
        readCache = true
        guard let url = cacheURL,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...Self.maximumDiskBytes).contains(size),
              let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: Self.maximumDiskBytes + 1),
              bytes.count <= Self.maximumDiskBytes,
              let entries = try? JSONDecoder().decode([String: Entry].self, from: bytes) else { return }
        cache = entries
        pruneCache()
    }

    private func pruneCache() {
        let now = timing.date()
        var bytes = 0, kept: [String: Entry] = [:]
        for (key, entry) in cache.sorted(by: {
            $0.value.saved == $1.value.saved ? $0.key < $1.key : $0.value.saved > $1.value.saved
        }) {
            guard kept.count < Self.maximumEntries else { break }
            let count = entry.bytes.count
            guard key.utf8.count <= 900, count <= Self.maximumResponseBytes,
                  bytes + count <= Self.maximumDataBytes,
                  (0...Self.staleAge).contains(now.timeIntervalSince(entry.saved)) else { continue }
            kept[key] = entry
            bytes += count
        }
        cache = kept
    }

    private func saveCache() {
        guard let url = cacheURL, let data = try? JSONEncoder().encode(cache),
              data.count <= Self.maximumDiskBytes else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch { /* Memory caching still works. */ }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let connection: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func fetch(_ request: URLRequest) async throws -> HTTPResult {
#if canImport(Darwin)
        let (stream, response) = try await connection.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
        if http.statusCode != 200 {
            return HTTPResult(data: Data(), status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        guard http.expectedContentLength <= Int64(maximumResponseBytes) else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < maximumResponseBytes else { throw Failure.tooLarge }
            data.append(byte)
        }
        return HTTPResult(data: data, status: http.statusCode)
#else
        let (data, response) = try await connection.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
        guard data.count <= maximumResponseBytes else { throw Failure.tooLarge }
        return HTTPResult(data: data, status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
#endif
    }
}

private struct MBTag: Decodable {
    let name: String
    let count: Int?
    static func names(_ tags: [Self]?) -> [String] {
        var seen = Set<String>()
        return Array((tags ?? []).prefix(100).sorted {
            if $0.count != $1.count { return ($0.count ?? 0) > ($1.count ?? 0) }
            return $0.name < $1.name
        }.compactMap { tag -> String? in
            guard (tag.count ?? 1) > 0, let name = mbText(tag.name), seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }.prefix(16))
    }
}
private struct MBCredit: Decodable {
    struct Person: Decodable { let id: String; let name: String }
    let artist: Person
    let name: String?
    let joinphrase: String?
    static func text(_ credits: [Self]) -> String? {
        mbText(credits.prefix(10).map { ($0.name ?? $0.artist.name) + ($0.joinphrase ?? "") }.joined())
    }
}
private struct RecordingPage: Decodable { let recordings: [MBRecording] }
private struct ArtistPage: Decodable { let artists: [MBArtist] }
private struct AlbumPage: Decodable {
    let groups: [MBAlbum]
    enum CodingKeys: String, CodingKey { case groups = "release-groups" }
}
private struct MBRecording: Decodable {
    struct Release: Decodable { let title: String; let date: String?; let status: String? }
    let id: String
    let title: String
    let length: Int?
    let disambiguation: String?
    let credits: [MBCredit]?
    let releases: [Release]?
    let date: String?
    let tags: [MBTag]?
    let genres: [MBTag]?

    enum CodingKeys: String, CodingKey {
        case id, title, length, disambiguation, releases, tags, genres
        case credits = "artist-credit"
        case date = "first-release-date"
    }

    var value: MusicBrainzRecording? {
        guard let id = mbID(id), let title = mbText(title), let credits, let artist = MBCredit.text(credits) else { return nil }
        let duration = length.flatMap { (1...86_400_000).contains($0) ? Double($0) / 1000 : nil }
        let release = (releases ?? []).prefix(30).filter { $0.status?.lowercased() == "official" }
            .min { ($0.date ?? "9999", $0.title) < ($1.date ?? "9999", $1.title) }
        return MusicBrainzRecording(id: id, title: title, artist: artist,
                                    artistID: credits.first.flatMap { mbID($0.artist.id) }, duration: duration,
                                    releaseYear: mbYear(date) ?? mbYear(release?.date),
                                    album: release.flatMap { mbText($0.title) },
                                    genre: MBTag.names(genres).first, tags: MBTag.names(tags),
                                    disambiguation: mbText(disambiguation))
    }
}
private struct MBArtist: Decodable {
    let id: String
    let name: String
    let disambiguation: String?
    let tags: [MBTag]?
    var value: MusicBrainzArtist? {
        guard let id = mbID(id), let name = mbText(name) else { return nil }
        return MusicBrainzArtist(id: id, name: name, disambiguation: mbText(disambiguation), tags: MBTag.names(tags))
    }
}
private struct MBAlbum: Decodable {
    let id: String
    let title: String
    let date: String?
    let credits: [MBCredit]?
    enum CodingKeys: String, CodingKey {
        case id, title
        case date = "first-release-date"
        case credits = "artist-credit"
    }
    var value: MusicBrainzAlbum? {
        guard let id = mbID(id), let title = mbText(title) else { return nil }
        return MusicBrainzAlbum(id: id, title: title, artist: credits.flatMap(MBCredit.text), releaseYear: mbYear(date))
    }
}

private func mbID(_ id: String) -> String? {
    guard id.utf8.count == 36 else { return nil }
    return UUID(uuidString: id)?.uuidString.lowercased()
}

private func mbText(_ input: String?) -> String? {
    guard let input else { return nil }
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty,
          value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
    return String(value.prefix(200))
}

private func mbYear(_ input: String?) -> Int? {
    guard let input, input.count >= 4, let year = Int(input.prefix(4)), (1800...2100).contains(year) else { return nil }
    return year
}
