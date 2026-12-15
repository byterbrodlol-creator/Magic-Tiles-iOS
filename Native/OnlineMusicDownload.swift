import Foundation

enum OnlineMusicDownload {
    static func fetch(_ track: OnlineMusicTrack) async throws -> URL {
        guard let url = OnlineMusicCatalog.audioURL(track, download: true) else { throw OnlineMusicError.unavailable }
        // Use the provider's download endpoint, never save its streaming endpoint.
        let (temporary, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 90))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              http.url?.scheme == "https",
              let size = (try FileManager.default.attributesOfItem(atPath: temporary.path)[.size]) as? NSNumber,
              size.int64Value > 0, size.int64Value <= Int64(OnlineMusicCatalog.maxAudioBytes) else { throw OnlineMusicError.invalidAudio }
        let mime = (http.mimeType ?? "").lowercased()
        let ext: String
        switch mime {
        case "audio/mpeg", "audio/mp3": ext = "mp3"
        case "audio/mp4", "audio/x-m4a", "video/mp4": ext = "m4a"
        case "audio/wav", "audio/x-wav": ext = "wav"
        case "audio/flac", "audio/x-flac": ext = "flac"
        case "audio/aac": ext = "aac"
        case "application/octet-stream":
            let suggested = URL(fileURLWithPath: http.suggestedFilename ?? "").pathExtension.lowercased()
            guard ["mp3","m4a","wav","flac","aac","aiff","caf","mp4"].contains(suggested) else { throw OnlineMusicError.invalidAudio }
            ext = suggested
        default: throw OnlineMusicError.invalidAudio
        }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }
}
