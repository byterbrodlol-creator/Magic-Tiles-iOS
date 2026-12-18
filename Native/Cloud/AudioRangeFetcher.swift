import Foundation

struct CloudProgress: Equatable {
    enum Phase: String { case caching = "Caching audio", downloading = "Downloading audio", verifying = "Verifying audio", preparing = "Preparing audio", retrying = "Retrying connection", compressing = "Compressing offline copy" }
    var phase: Phase
    var bytes: Int64 = 0
    var total: Int64?
    var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return max(0,min(1,Double(bytes) / Double(total)))
    }
}
typealias CloudProgressHandler = @Sendable (CloudProgress) -> Void

/// A 200 response to Range is the whole object. Never concatenate it with an existing prefix.
enum CloudPayload {
    case bytes(Data,total: Int64)
    case whole(URL)
}

struct HTTPByteRange {
    let start: Int64
    let end: Int64
    var header: String { "bytes=\(start)-\(end)" }

    func validate(_ response: HTTPURLResponse, count: Int64, expected: Int64?) throws -> Int64 {
        guard response.statusCode == 206, count > 0, start >= 0, end >= start,
              let raw = response.value(forHTTPHeaderField:"Content-Range"),
              raw.lowercased().hasPrefix("bytes ") else { throw CloudError.range }
        let parts = raw.dropFirst(6).split(separator:"/",omittingEmptySubsequences:false)
        guard parts.count == 2, let total = Int64(parts[1]), total > start else { throw CloudError.range }
        if let expected, total != expected { throw CloudError.conflict }
        let span = parts[0].split(separator:"-",omittingEmptySubsequences:false)
        guard span.count == 2, Int64(span[0]) == start, let last = Int64(span[1]),
              last == min(total - 1,end), last - start + 1 == count else { throw CloudError.range }
        return total
    }
}

private final class CloudDownloadObserver: CloudHTTP, URLSessionDownloadDelegate, @unchecked Sendable {
    let limit: Int64
    let fallback: Bool
    let report: CloudProgressHandler
    private var previous: Int64 = -1
    init(limit: Int64, fallback: Bool, report: @escaping CloudProgressHandler) {
        self.limit = limit
        self.fallback = fallback
        self.report = report
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData count: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard expected <= limit, written <= limit else { downloadTask.cancel(); return }
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        guard fallback else { downloadTask.cancel(); return }
        if previous == -1 || written - previous >= 262144 || written == expected {
            report(.init(phase:.downloading,bytes:written,total:expected > 0 ? expected : nil))
            previous = written
        }
    }
}

/// One instance per open object. Temporary URLs live only for this reader's lifetime.
actor AudioRangeFetcher {
    let file: CloudFile
    private let provider: any CloudMusicProvider
    private let session: URLSession
    private let cellular: Bool
    private let limit: Int64
    private var cached: CloudSource?
    private var etag: String?

    init(file: CloudFile, provider: any CloudMusicProvider, cellular: Bool = true,
         limit: Int64 = Int64.max, session: URLSession = CloudHTTP.session) {
        self.file = file
        self.provider = provider
        self.cellular = cellular
        self.limit = limit
        self.session = session
    }

    private func resolved(force: Bool) async throws -> CloudSource {
        if let cached, !force { return cached }
        let value = try await provider.source(file,refresh:force)
        cached = value
        return value
    }

    func fetch(_ range: HTTPByteRange?, fallback: Bool = true,
               progress: @escaping CloudProgressHandler = { _ in }) async throws -> CloudPayload {
        if let bytes = file.bytes, bytes > limit { throw CloudError.tooLarge }
        var retries = 0
        var authAttempts = 0
        var refresh = false
        var retryAfter: TimeInterval = 0
        var requested = range
        while true {
            try Task.checkCancellation()
            do {
                let source = try await resolved(force:refresh)
                refresh = false
                switch source {
                case .scoped(let folder,let path):
                    guard fallback else { throw CloudError.unsupported }
                    progress(.init(phase:.downloading,total:file.bytes))
                    return try SystemDrive.access(folder,account:provider.account,path:path) { url in
                        .whole(try copyScoped(url,progress:progress))
                    }
                case .sdk(let read):
                    guard let total = file.bytes, total > 0, let requested,
                          requested.start >= 0, requested.start < total, requested.end >= requested.start else { throw CloudError.range }
                    let length = min(requested.end,total - 1) - requested.start + 1
                    guard let count = Int(exactly:length) else { throw CloudError.range }
                    let data = try await read(requested.start,count)
                    guard data.count == count else { throw CloudError.range }
                    return .bytes(data,total:total)
                case .http(var request):
                    request.allowsCellularAccess = cellular
                    request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
                    request.setValue(requested?.header,forHTTPHeaderField:"Range")
                    if let etag, !etag.hasPrefix("W/") { request.setValue(etag,forHTTPHeaderField:"If-Match") }
                    var transferLimit = limit
                    if !fallback, let requested, requested.start >= 0, requested.end >= requested.start {
                        let span = requested.end - requested.start
                        if span < Int64.max { transferLimit = min(limit, span + 1) }
                    }
                    // In strict mode only the requested block may touch temp storage,
                    // even if a server sends a malformed oversized 206 response.
                    let observer = CloudDownloadObserver(limit:transferLimit,fallback:fallback,report:progress)
                    let (temp,raw) = try await session.download(for:request,delegate:observer)
                    var keep = false
                    defer { if !keep { try? FileManager.default.removeItem(at:temp) } }
                    try Task.checkCancellation()
                    retryAfter = Double((raw as? HTTPURLResponse)?.value(forHTTPHeaderField:"Retry-After") ?? "") ?? 0
                    let response = try CloudHTTP.checked(raw)
                    guard let size = try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                          size > 0, Int64(size) <= limit else { throw CloudError.tooLarge }
                    if let stamp = response.value(forHTTPHeaderField:"ETag") {
                        if let etag, stamp != etag { throw CloudError.conflict }
                        etag = stamp
                    }
                    if response.statusCode == 200 {
                        guard fallback else { throw CloudError.unsupported }
                        if let bytes = file.bytes, bytes > 0, bytes != size { throw CloudError.conflict }
                        progress(.init(phase:.downloading,bytes:Int64(size),total:Int64(size)))
                        keep = true
                        return .whole(temp)
                    }
                    guard let requested else { throw CloudError.range }
                    let total = try requested.validate(response,count:Int64(size),expected:file.bytes)
                    guard total <= limit else { throw CloudError.tooLarge }
                    return .bytes(try Data(contentsOf:temp),total:total)
                }
            } catch CloudError.http(let code) where (code == 401 || code == 403) && authAttempts < 2 {
                cached = nil
                authAttempts += 1
                refresh = authAttempts == 2
            } catch CloudError.http(416) where requested != nil && fallback {
                requested = nil
                cached = nil
                progress(.init(phase:.downloading,total:file.bytes))
            } catch {
                try Task.checkCancellation()
                let retryable: Bool
                if case CloudError.http(let code) = error {
                    retryable = code == 429 || (500...599).contains(code)
                } else if let network = error as? URLError {
                    retryable = [.networkConnectionLost,.notConnectedToInternet,.timedOut,.cannotConnectToHost,.cannotFindHost,.dnsLookupFailed].contains(network.code)
                } else { retryable = false }
                guard retryable, retries < 4, retryAfter <= 120 else { throw error }
                progress(.init(phase:.retrying,bytes:requested?.start ?? 0,total:file.bytes))
                let delay = max(Double(1 << retries),retryAfter)
                retries += 1
                try await Task.sleep(nanoseconds:UInt64(delay * 1_000_000_000))
            }
        }
    }

    private func copyScoped(_ url: URL, progress: CloudProgressHandler) throws -> URL {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath:temp.path,contents:nil) else { throw CloudError.missing }
        do {
            let output = try FileHandle(forWritingTo:temp)
            defer { try? output.close() }
            var written: Int64 = 0
            while let data = try input.read(upToCount:1 << 20), !data.isEmpty {
                try Task.checkCancellation()
                written += Int64(data.count)
                guard written <= limit else { throw CloudError.tooLarge }
                try output.write(contentsOf:data)
                progress(.init(phase:.downloading,bytes:written,total:file.bytes))
            }
            return temp
        } catch {
            try? FileManager.default.removeItem(at:temp)
            throw error
        }
    }
}
