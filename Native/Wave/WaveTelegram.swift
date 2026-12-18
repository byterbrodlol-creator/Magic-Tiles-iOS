import Foundation

/// Searches previously sent music in the verified bot chat. Search does not
/// send messages to the bot or disclose the user's Wave query or mood.
@MainActor enum WaveTelegram {
    static let enabledKey = "wave.telegram.enabled"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static func search(query: String, mood _: WaveMood) async -> [WaveCandidate] {
        guard isEnabled, !Task.isCancelled else { return [] }
        let tracks = (try? await TelegramMusicSession.shared.waveSearch(terms: terms(query))) ?? []
        guard isEnabled, !Task.isCancelled else { return [] }
        return tracks.map { track in
            WaveCandidate(id: "telegram:" + track.id, title: track.title, artist: track.artist,
                          duration: Double(track.duration), backend: .telegram(track), canSave: true)
        }
    }

    static func download(_ track: TelegramMusicTrack,
                         progress: @escaping @MainActor (WaveTrackProgress.Stage, Double?) -> Void) async throws -> URL {
        guard isEnabled else { throw TelegramMusicError.notReady }
        return try await TelegramMusicSession.shared.waveDownload(track, progress: progress)
    }

    nonisolated static func stage(_ cached: URL) async throws -> URL {
        try Task.checkCancellation()
        let ext = cached.pathExtension.lowercased()
        guard ["mp3", "m4a", "flac", "wav", "aac", "aiff", "aif", "caf", "mp4", "ogg", "opus"].contains(ext) else {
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
