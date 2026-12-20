import Foundation
import CryptoKit
import CoreGraphics

/// Hold an independent file link for as long as MediaPlayer retains the
/// handlers. An edit, track removal or cache eviction cannot break playback.
final class MotionArtworkClip: Sendable {
    let url: URL
    let ratio: MotionArtworkRatio
    let firstFrame: CGImage
    let id: String

    init(file: URL, id: String) async throws {
        let manager = FileManager.default
        let pin = manager.temporaryDirectory.appendingPathComponent("NowPlaying-\(UUID().uuidString)")
            .appendingPathExtension(file.pathExtension)
        try manager.linkItem(at: file, to: pin)
        do {
            let (variant, frame) = try await MotionArtworkVideo.read(pin, requireSilent: true)
            self.url = pin
            self.id = id
            self.ratio = variant
            self.firstFrame = frame
        } catch {
            try? manager.removeItem(at: pin)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

actor MotionArtworkStore {
    static let shared = MotionArtworkStore()
    private struct Entry: Codable {
        let checked: Date
        let release: MotionArtworkRelease?
    }

    private let manager = FileManager.default
    private let catalog: InternetArchiveCatalog
    private let download: @Sendable (URL) async throws -> URL
    private let root: URL

    init(directory: URL? = nil, catalog: InternetArchiveCatalog? = nil,
         download: (@Sendable (URL) async throws -> URL)? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForResource = 10
        self.catalog = catalog ?? InternetArchiveCatalog(session: URLSession(configuration: config))
        let transfers = ArtworkTransfers()
        self.download = download ?? { try await transfers.download($0) }
        root = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlbumMotion-v1", isDirectory: true)
    }

    static func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func release(for query: MotionArtworkQuery, online: Bool) async throws -> MotionArtworkRelease? {
        let key = Self.key(query.artist + "\u{0}" + query.album)
        let url = root.appendingPathComponent(key + ".json")
        if let data = try? Data(contentsOf: url), let cached = try? JSONDecoder().decode(Entry.self, from: data) {
            if let match = cached.release { return match.matches(query) ? match : nil }
            if Date().timeIntervalSince(cached.checked) < 86400 { return nil }
        }
        guard online else { return nil }
        let match = try await catalog.motionRelease(for: query)
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(Entry(checked: Date(), release: match))
        try data.write(to: url, options: .atomic)
        trim()
        return match?.matches(query) == true ? match : nil
    }

    /// Only requested by the system while artwork is visible. Check stored
    /// assets first, including during Low Power Mode and offline playback.
    func clips(for query: MotionArtworkQuery, supported: Set<MotionArtworkRatio>,
               allowNetwork: Bool) async -> [MotionArtworkClip] {
        var result: [MotionArtworkClip] = []
        do {
            try Task.checkCancellation()
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            let online = allowNetwork && !ProcessInfo.processInfo.isLowPowerModeEnabled
            guard let match = try await release(for: query, online: online) else { return [] }
            for url in match.files.prefix(2) where !Task.isCancelled {
                guard ArtworkTransfers.trusted(url), url.host == "archive.org",
                      url.path.hasPrefix("/download/"), ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
                else { continue }
                let id = Self.key(url.absoluteString)
                let file = root.appendingPathComponent(id).appendingPathExtension(url.pathExtension.lowercased())
                if !manager.fileExists(atPath: file.path) {
                    guard online else { continue }
                    do {
                        let temp = try await download(url)
                        defer { try? manager.removeItem(at: temp) }
                        try Task.checkCancellation()
                        try manager.moveItem(at: temp, to: file)
                    } catch { continue }
                }
                do {
                    let clip = try await MotionArtworkClip(file: file, id: id)
                    try Task.checkCancellation()
                    try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                    if supported.contains(clip.ratio) {
                        guard !result.contains(where: { $0.ratio == clip.ratio }) else { return [] }
                        result.append(clip)
                    }
                } catch {
                    if !Task.isCancelled { try? manager.removeItem(at: file) }
                }
            }
            trim()
        } catch { return [] }
        return Task.isCancelled ? [] : result
    }

    private func trim() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        let sorted = files.compactMap { url -> (URL, Date, Int)? in
            guard let info = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, info.contentModificationDate ?? .distantPast, info.fileSize ?? 0)
        }.sorted { $0.1 > $1.1 }
        var bytes = 0
        for (index, item) in sorted.enumerated() {
            bytes += item.2
            if index >= 256 || bytes > 96 * 1024 * 1024 { try? manager.removeItem(at: item.0) }
        }
    }
}

/// Delegate-based background transfers avoid loading a movie into a Data buffer.
/// The current playback request owns cancellation, including on a settings change.
private final class ArtworkTransfers: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<URL, Error>] = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "com.byterbrod.magictiles.artwork.v1")
#if os(iOS)
        config.sessionSendsLaunchEvents = false
#endif
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.allowsCellularAccess = false
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    static func trusted(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return url.scheme == "https" && (host == "archive.org" || host.hasSuffix(".archive.org")) &&
            url.user == nil && url.password == nil && url.port == nil
    }

    func download(_ url: URL) async throws -> URL {
        let job = session.downloadTask(with: url)
        job.priority = URLSessionTask.lowPriority
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                waiting[job.taskIdentifier] = continuation
                lock.unlock()
                if Task.isCancelled {
                    take(job)?.resume(throwing: CancellationError())
                } else { job.resume() }
            }
        }, onCancel: { job.cancel() })
    }

    private func take(_ task: URLSessionTask) -> CheckedContinuation<URL, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return waiting.removeValue(forKey: task.taskIdentifier)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let max = Int64(MotionArtworkVideo.maxBytes)
        if totalBytesWritten > max || totalBytesExpectedToWrite > max { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let continuation = take(downloadTask) else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  let url = response.url, Self.trusted(url),
                  let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...MotionArtworkVideo.maxBytes).contains(size) else { throw URLError(.badServerResponse) }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: temp)
            continuation.resume(returning: temp)
        } catch { continuation.resume(throwing: error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        take(task)?.resume(throwing: error ?? URLError(.badServerResponse))
    }
}
