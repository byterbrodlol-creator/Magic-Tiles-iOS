import Foundation

/// Telegram-only Wave adapter. Sending new bot requests requires separate,
/// explicit consent; history remains read-only.
@MainActor enum WaveTelegram {
    static let enabledKey = "wave.telegram.enabled"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static let automaticEnabledKey = "wave.telegram.automatic.enabled"
    static var isAutomaticEnabled: Bool {
        isEnabled && UserDefaults.standard.bool(forKey: automaticEnabledKey)
    }

    static func suggest(query: String) async throws -> [WaveTelegramSuggestion] {
        try await TelegramMusicSession.shared.waveSuggest(query)
    }

    static func resolve(_ suggestion: WaveTelegramSuggestion) async throws -> WaveCandidate {
        let track = try await TelegramMusicSession.shared.waveResolve(suggestion)
        return WaveCandidate(id: "telegram:" + track.id, title: track.title, artist: track.artist,
                             duration: Double(track.duration), backend: .telegram(track), canSave: true)
    }

    static func search(query: String, mood: WaveMood) async -> [WaveCandidate] {
        await searchResult(query: query, mood: mood) ?? []
    }

    /// nil means the source was unavailable, not an empty catalog.
    static func searchResult(query: String, mood _: WaveMood, excluding: Set<String> = []) async -> [WaveCandidate]? {
        guard isEnabled, !Task.isCancelled else { return nil }
        guard let tracks = try? await TelegramMusicSession.shared.waveSearch(terms: terms(query), excluding: excluding),
              isEnabled, !Task.isCancelled else { return nil }
        return tracks.map { track in
            WaveCandidate(id: "telegram:" + track.id, title: track.title, artist: track.artist,
                          duration: Double(track.duration), backend: .telegram(track), canSave: true)
        }
    }

    static func download(_ track: TelegramMusicTrack, maximumBytes: Int64 = 100 * 1024 * 1024,
                         progress: @escaping @MainActor (WaveTrackProgress.Stage, Double?) -> Void) async throws -> (audio: URL, cover: Data?) {
        guard isEnabled else { throw TelegramMusicError.notReady }
        return try await TelegramMusicSession.shared.waveDownload(track, maximumBytes: maximumBytes, progress: progress)
    }

    nonisolated static func stage(_ cached: URL, metadataExtension: String? = nil) async throws -> URL {
        try Task.checkCancellation()
        // TDLib cache paths are opaque (they may have no extension).
        // Pick a suffix only from trusted structured audio metadata or the old cache name.
        guard let ext = metadataExtension.flatMap({ TelegramMusicResults.audioExtension(filename: "audio." + $0) })
                ?? TelegramMusicResults.audioExtension(filename: cached.lastPathComponent) else {
            throw TelegramMusicError.invalidReply
        }
        // The importer owns this staging file, not TDLib's managed copy.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        do {
            try await Task.detached(priority: .utility) { try FileManager.default.copyItem(at: cached, to: temp) }.value
            try Task.checkCancellation()
            return temp
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    nonisolated static func terms(_ text: String) -> [String] {
        String(text.prefix(320))
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(24).map(String.init)
    }
}
