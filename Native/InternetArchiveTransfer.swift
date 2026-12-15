import Foundation

enum InternetArchiveTransfer {
    /// Stream to a bounded temporary file. The caller owns a completed file;
    /// cancellation or failed validation removes the partial file automatically.
    static func download(_ recording: ArchiveRecording, onProgress: @Sendable (Double?) async -> Void) async throws -> URL {
        guard recording.canImport, let url = recording.media else { throw ArchiveError.unavailable }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("audio/*, application/octet-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let source = http.url, approved(source) else { throw ArchiveError.invalidResponse }
        let mime = (http.mimeType ?? "").lowercased()
        guard mime.hasPrefix("audio/") || ["application/octet-stream","video/mp4","application/x-flac"].contains(mime)
        else { throw ArchiveError.invalidMedia }
        let expected = http.expectedContentLength
        guard expected <= InternetArchiveCatalog.maxBytes,
              (recording.size ?? 0) <= InternetArchiveCatalog.maxBytes else { throw ArchiveError.tooLarge }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(recording.format)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw ArchiveError.unavailable }
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: target) } }
        let file = try FileHandle(forWritingTo: target)
        defer { try? file.close() }
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        var size: Int64 = 0
        var lastUpdate = Date.distantPast
        await onProgress(expected > 0 ? 0 : nil)
        for try await byte in bytes {
            size += 1
            guard size <= InternetArchiveCatalog.maxBytes else { throw ArchiveError.tooLarge }
            buffer.append(byte)
            if buffer.count == 64 * 1024 {
                try Task.checkCancellation()
                try file.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                if expected > 0, Date().timeIntervalSince(lastUpdate) >= 0.125 {
                    lastUpdate = Date()
                    await onProgress(min(1, Double(size) / Double(expected)))
                }
            }
        }
        try Task.checkCancellation()
        guard size > 0, expected <= 0 || size == expected else { throw ArchiveError.invalidMedia }
        if !buffer.isEmpty { try file.write(contentsOf: buffer) }
        try file.synchronize()
        complete = true
        await onProgress(1)
        return target
    }

    static func approved(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return host == "archive.org" || host.hasSuffix(".archive.org")
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(InternetArchiveTransfer.approved) == true ? request : nil)
        }
    }

    static func cover(_ release: ArchiveRelease) async -> Data? { await ArchiveCoverCache.shared.image(release.artwork) }

    fileprivate static func fetchCover(_ url: URL) async -> Data? {
        guard approved(url),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12)),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url.map(approved) == true, http.mimeType?.hasPrefix("image/") == true,
              data.count <= 3 * 1024 * 1024 else { return nil }
        return CoverCache.jpeg(data)
    }
}

/// A small in-memory thumbnail cache reused by source rows, Vinyl and import.
actor ArchiveCoverCache {
    static let shared = ArchiveCoverCache()
    private var images: [URL: Data] = [:]
    private var order: [URL] = []
    private var pending: [URL: Task<Data?, Never>] = [:]

    func image(_ url: URL) async -> Data? {
        if let hit = images[url] { touch(url); return hit }
        if let loading = pending[url] { return await loading.value }
        let task = Task.detached(priority: .utility) { await InternetArchiveTransfer.fetchCover(url) }
        pending[url] = task
        let image = await task.value
        pending[url] = nil
        if let image, image.count <= 256 * 1024 {
            images[url] = image
            touch(url)
            if order.count > 24 { images.removeValue(forKey: order.removeFirst()) }
        }
        return image
    }

    private func touch(_ url: URL) {
        order.removeAll { $0 == url }
        order.append(url)
    }
}
