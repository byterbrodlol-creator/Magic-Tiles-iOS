import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum WaveCatalog {
    private enum Request: Sendable { case audius(String?), archive(String) }
    private struct Batch: Sendable { let index: Int; let tracks: [WaveCandidate] }

    static func search(seeds: [String], mood: WaveMood) async -> [WaveCandidate] {
        let words = publicSeeds(seeds)
        var requests: [Request] = [.audius(nil)]
        requests.append(contentsOf: words.map { .audius($0) })
        if mood == .any { requests.append(.archive(words.first ?? "music")) }
        return await withTaskGroup(of: Batch.self) { group in
            for (index, request) in requests.enumerated() {
                group.addTask {
                    let tracks: [WaveCandidate]
                    switch request {
                    case .audius(let seed): tracks = await audius(seed: seed, mood: mood)
                    case .archive(let seed): tracks = await archiveWithinBudget(seed)
                    }
                    return Batch(index: index, tracks: tracks)
                }
            }
            var batches = Array(repeating: [WaveCandidate](), count: requests.count)
            for await batch in group { batches[batch.index] = batch.tracks }
            return Task.isCancelled ? [] : mingle(batches, limit: 48)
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

    static func audiusURL(seed: String?, mood: WaveMood) -> URL? {
        let path = seed == nil && mood == .any ? "trending" : "search"
        var parts = URLComponents(string: "https://api.audius.co/v1/tracks/" + path)
        var items = [URLQueryItem(name: "limit", value: "16")]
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

    static func releaseYear(_ value: String?) -> Int? {
        guard let value,
              value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}(?:$|T| )"#, options: .regularExpression) != nil,
              let year = Int(value.prefix(4)), year >= 1877,
              year <= Calendar(identifier: .gregorian).component(.year, from: Date()) + 1 else { return nil }
        return year
    }

    private static func audius(seed: String?, mood: WaveMood) async -> [WaveCandidate] {
        guard !Task.isCancelled, let url = audiusURL(seed: seed, mood: mood) else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host?.lowercased() == "api.audius.co",
              data.count <= 2 * 1024 * 1024, !Task.isCancelled else { return [] }
        return audiusCandidates(data, mood: mood)
    }

    static func audiusCandidates(_ data: Data, mood: WaveMood) -> [WaveCandidate] {
        guard let tracks = try? OnlineMusicCatalog.decode(data, source: .audius),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = json["data"] as? [[String: Any]] else { return [] }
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
                mood: mapped, artwork: track.artwork, duration: Double(track.duration),
                releaseYear: releaseYear(row["release_date"] as? String), backend: .audius(track), canSave: OnlineMusicCatalog.audioURL(track, download: true) != nil)
        }
    }

    private static func archiveWithinBudget(_ seed: String) async -> [WaveCandidate] {
        await withTaskGroup(of: [WaveCandidate].self) { group in
            group.addTask { await archive(seed) }
            group.addTask { try? await Task.sleep(nanoseconds: 8_000_000_000); return [] }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }

    private static func archive(_ seed: String) async -> [WaveCandidate] {
        let catalog = InternetArchiveCatalog.shared
        guard !Task.isCancelled, let page = try? await catalog.search(seed) else { return [] }
        return await withTaskGroup(of: Batch.self) { group in
            let releases = Array(page.releases.prefix(3))
            for (index, release) in releases.enumerated() {
                group.addTask {
                    let rows = (try? await catalog.recordings(in: release)) ?? []
                    let tracks = rows.lazy.filter { $0.canStream && $0.media != nil }.prefix(4)
                    return Batch(index: index, tracks: tracks.map { track in
                        WaveCandidate(id: track.id, title: track.title, artist: track.artist,
                            artwork: release.artwork, duration: track.duration ?? 0,
                            backend: .archive(track), canSave: track.canImport)
                    })
                }
            }
            var batches = Array(repeating: [WaveCandidate](), count: releases.count)
            for await batch in group { batches[batch.index] = batch.tracks }
            return Task.isCancelled ? [] : mingle(batches, limit: 12)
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
