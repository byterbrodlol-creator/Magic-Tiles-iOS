import Foundation

/// Only a public MBID leaves the device. Cache and throttle even empty responses.
actor ListenBrainzClient {
    static let shared = ListenBrainzClient()
    static let enabledKey = "wave.listenbrainz.enabled.v1"
    private var cache: [UUID: (Date, [String])] = [:]
    private var nextRequest = Date.distantPast
    private let session = URLSession(configuration: .ephemeral)

    private struct Row: Decodable {
        let similar_artist_mbid: UUID
        let similar_artist_name: String
    }

    static func names(_ data: Data, excluding seed: UUID) -> [String] {
        guard data.count <= 131072,
              let rows = try? JSONDecoder().decode([String: [Row]].self, from: data) else { return [] }
        let names = rows.keys.sorted().compactMap { key -> String? in
            guard let id = UUID(uuidString: key), id != seed, let row = rows[key]?.first,
                  row.similar_artist_mbid == id else { return nil }
            return row.similar_artist_name
        }
        // Validate every name before it can become a Telegram query.
        return Array(names.filter { !WaveCatalog.artistSeeds([$0]).isEmpty }.prefix(12))
    }

    func neighbors(_ seed: UUID) async -> [String] {
        guard !Task.isCancelled, UserDefaults.standard.bool(forKey: Self.enabledKey) else { return [] }
        let now = Date()
        if let hit = cache[seed], hit.0 > now { return hit.1 }
        guard now >= nextRequest,
              let url = URL(string: "https://api.listenbrainz.org/1/lb-radio/artist/\(seed.uuidString.lowercased())?mode=medium&max_similar_artists=12&max_recordings_per_artist=2&pop_begin=0&pop_end=100") else { return [] }
        nextRequest = now.addingTimeInterval(10)
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.setValue("MagicTilesWave/1.0 (https://github.com/byterbrodlol-creator/Magic-Tiles-iOS)", forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 131072, !Task.isCancelled else { return [] }
                data.append(byte)
            }
            let result = Self.names(data, excluding: seed)
            if cache.count >= 32, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) { cache[oldest.key] = nil }
            cache[seed] = (now.addingTimeInterval(result.isEmpty ? 300 : 86400), result)
            return result
        } catch { return [] }
    }
}
