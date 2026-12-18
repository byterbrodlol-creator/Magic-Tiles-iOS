import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum WaveCatalog {
    struct SearchResult: Sendable {
        let tracks: [WaveCandidate]
        let answered: Bool
    }
    private struct Batch: Sendable { let index: Int; let tracks: [WaveCandidate]? }
    static let pageSize = 16
    static let pageCount = 7 // the public trending catalogue is capped at 100

    static func nextPage(after page: Int?) -> Int {
        guard let page, (0..<pageCount).contains(page) else { return 0 }
        return (page + 1) % pageCount
    }

    /// The caller counts completed source requests rather than guessing time remaining.
    static func search(seeds: [String], mood: WaveMood, page: Int, refresh: Bool,
                       load: (@Sendable (String?, WaveMood, Int, Bool) async -> [WaveCandidate]?)? = nil,
                       completed: @escaping @Sendable (Int) async -> Void) async -> SearchResult {
        let fetch: @Sendable (String?, WaveMood, Int, Bool) async -> [WaveCandidate]? = load ?? { seed, mood, page, refresh in
            await audius(seed: seed, mood: mood, page: page, refresh: refresh)
        }
        let requests: [String?] = [nil] + publicSeeds(seeds).map { Optional($0) }
        return await withTaskGroup(of: Batch.self) { group in
            for (index, seed) in requests.enumerated() {
                group.addTask {
                    Batch(index: index, tracks: await fetch(seed, mood, page, refresh))
                }
            }
            var batches = Array(repeating: [WaveCandidate](), count: requests.count)
            var answered = false, done = 0
            for await batch in group {
                if let tracks = batch.tracks {
                    batches[batch.index] = tracks
                    answered = true
                }
                done += 1
                await completed(done)
            }
            return SearchResult(tracks: Task.isCancelled ? [] : mingle(batches, limit: 48), answered: answered)
        }
    }

    static func publicSeeds(_ input: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in input.prefix(12) {
            guard !raw.contains("/"), !raw.contains("\\"), !raw.contains("@") else { continue }
            let seed = raw.prefix(64).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            guard seed.count >= 2, seen.insert(seed.lowercased()).inserted else { continue }
            result.append(seed)
            if result.count == 2 { break }
        }
        return result
    }

    static func audiusURL(seed: String?, mood: WaveMood, page: Int = 0) -> URL? {
        let path = seed == nil && mood == .any ? "trending" : "search"
        var parts = URLComponents(string: "https://api.audius.co/v1/tracks/" + path)
        guard (0..<pageCount).contains(page) else { return nil }
        var items = [URLQueryItem(name: "limit", value: String(pageSize))]
        if page > 0 { items.append(.init(name: "offset", value: String(page * pageSize))) }
        if let seed { items.append(.init(name: "query", value: seed)) }
        items += providerMoods(mood).map { URLQueryItem(name: "mood", value: $0) }
        parts?.queryItems = items
        return parts?.url
    }

    private static func providerMoods(_ mood: WaveMood) -> [String] {
        switch mood {
        case .any: return []
        case .joy: return ["Upbeat", "Excited"]
        case .sad: return ["Melancholy", "Yearning"]
        case .calm: return ["Peaceful", "Easygoing", "Tender"]
        case .energy: return ["Energizing", "Fiery", "Empowering"]
        }
    }

    static func appMood(_ value: String?) -> WaveMood? {
        guard let value else { return nil }
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return [WaveMood.joy, .sad, .calm, .energy].first { mood in
            providerMoods(mood).contains { $0.lowercased() == key }
        }
    }

    /// Audius usually advertises publisher-selected replica hostnames. Resolve
    /// only the cover's alphanumeric CID at Audius' fixed, approved content node;
    /// never forward catalogue-provided redirects, hosts, paths, or query strings.
    static func coverURL(cid: String?) -> URL? {
        guard let cid else { return nil }
        let bytes = cid.utf8
        guard (32...120).contains(bytes.count) else { return nil }
        let base32 = cid.hasPrefix("b") && bytes.allSatisfy {
            (97...122).contains($0) || (50...55).contains($0)
        }
        let alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
        let base58 = cid.hasPrefix("Qm") && bytes.count == 46 && cid.allSatisfy { alphabet.contains($0) }
        guard base32 || base58 else { return nil }
        return URL(string: "https://creatornode.audius.co/content/" + cid + "/480x480.jpg")
    }

    static func releaseYear(_ value: String?) -> Int? {
        guard let value,
              value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}(?:$|T| )"#, options: .regularExpression) != nil,
              let year = Int(value.prefix(4)), year >= 1877,
              year <= Calendar(identifier: .gregorian).component(.year, from: Date()) + 1 else { return nil }
        return year
    }

    private static func audius(seed: String?, mood: WaveMood, page: Int, refresh: Bool) async -> [WaveCandidate]? {
        guard !Task.isCancelled, let url = audiusURL(seed: seed, mood: mood, page: page) else { return nil }
        var request = URLRequest(url: url, cachePolicy: refresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
                                 timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host?.lowercased() == "api.audius.co",
              data.count <= 2 * 1024 * 1024, !Task.isCancelled else { return nil }
        return decodedCandidates(data, mood: mood)
    }

    static func audiusCandidates(_ data: Data, mood: WaveMood) -> [WaveCandidate] {
        decodedCandidates(data, mood: mood) ?? []
    }

    private static func decodedCandidates(_ data: Data, mood: WaveMood) -> [WaveCandidate]? {
        guard let tracks = try? OnlineMusicCatalog.decode(data, source: .audius),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = json["data"] as? [[String: Any]] else { return nil }
        var fields: [String: [String: Any]] = [:]
        for row in rows {
            guard let id = row["id"] as? String, OnlineMusicCatalog.validID(id) else { continue }
            fields[id] = row
        }
        return tracks.compactMap { track in
            guard let row = fields[track.remoteID], (row["is_streamable"] as? Bool) != false,
                  OnlineMusicCatalog.audioURL(track, download: false) != nil else { return nil }
            let mapped = appMood(row["mood"] as? String)
            guard mood == .any || mapped == Optional(mood) else { return nil }
            let genre = (row["genre"] as? String).map { String($0.prefix(64)) }
            return WaveCandidate(id: track.id, title: track.title, artist: track.artist, genre: genre,
                mood: mapped, artwork: coverURL(cid: row["cover_art_sizes"] as? String) ?? track.artwork, duration: Double(track.duration),
                releaseYear: releaseYear(row["release_date"] as? String), backend: .audius(track), canSave: OnlineMusicCatalog.audioURL(track, download: true) != nil)
        }
    }

    private static func mingle(_ batches: [[WaveCandidate]], limit: Int) -> [WaveCandidate] {
        var unique = Set<String>()
        var result: [WaveCandidate] = []
        for offset in 0..<(batches.map(\.count).max() ?? 0) {
            for batch in batches where offset < batch.count {
                let track = batch[offset]
                guard unique.insert(track.id).inserted else { continue }
                result.append(track)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
