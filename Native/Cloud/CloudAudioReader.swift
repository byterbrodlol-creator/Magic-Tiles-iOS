import Foundation
import Network

final class CloudLocalAudio: @unchecked Sendable {
    let audio: CachedAudio
    let lease: CloudLease
    init(_ audio: CachedAudio, lease: CloudLease) {
        self.audio = audio
        self.lease = lease
    }
}

actor CloudAudioReader {
    nonisolated let track: CloudTrack
    private let cache: CloudAudioCache
    private let fetcher: AudioRangeFetcher?
    private let progress: CloudProgressHandler
    private let onComplete: @Sendable (CloudLocalAudio) -> Void
    private let lease: CloudLease?
    private var memoryBlock: (index: Int64, data: Data)?
    private(set) var local: CloudLocalAudio?
    private(set) var total: Int64?

    static func open(_ track: CloudTrack, account: CloudAccount?, cache: CloudAudioCache = .shared,
                     cellular: Bool = true, streamingOnly: Bool = false, limit: Int64 = Int64.max, transport: AudioRangeFetcher? = nil,
                     progress: @escaping CloudProgressHandler = { _ in },
                     onComplete: @escaping @Sendable (CloudLocalAudio) -> Void = { _ in }) async throws -> CloudAudioReader {
        let lease = streamingOnly ? nil : try await cache.acquire(track)
        let hit = streamingOnly ? nil : try await cache.verified(track)
        let fetcher: AudioRangeFetcher?
        if let transport { fetcher = transport }
        else if hit != nil { fetcher = nil }
        else {
            guard let account, account.id == track.account, account.enabled, !track.missing,
                  account.folders.contains(where:{ $0.id == track.folder }) else { throw CloudError.missing }
            fetcher = AudioRangeFetcher(file:track.file,provider:try account.provider(),cellular:cellular,limit:limit)
        }
        guard (hit?.bytes ?? track.file.bytes ?? 0) <= limit else { throw CloudError.tooLarge }
        try Task.checkCancellation()
        return CloudAudioReader(track,cache:cache,fetcher:fetcher,lease:lease,hit:hit,progress:progress,onComplete:onComplete)
    }

    private init(_ track: CloudTrack, cache: CloudAudioCache, fetcher: AudioRangeFetcher?, lease: CloudLease?,
                 hit: CachedAudio?, progress: @escaping CloudProgressHandler,
                 onComplete: @escaping @Sendable (CloudLocalAudio) -> Void) {
        self.track = track
        self.cache = cache
        self.fetcher = fetcher
        self.lease = lease
        self.total = hit?.bytes ?? track.file.bytes
        if let hit, let lease { self.local = CloudLocalAudio(hit,lease:lease) }
        self.progress = progress
        self.onComplete = onComplete
    }

    private func ready(_ audio: CachedAudio) {
        guard local == nil, let lease else { return }
        let value = CloudLocalAudio(audio,lease:lease)
        local = value
        total = audio.bytes
        onComplete(value)
    }

    /// Aligned chunks allow a seek and the subsequent full-game preparation to share bytes.
    private func block(_ index: Int64, fallback: Bool = true) async throws -> Data {
        try Task.checkCancellation()
        if let memoryBlock, memoryBlock.index == index { return memoryBlock.data }
        if lease != nil, let total, let hit = try await cache.read(track,index:index,total:total) { return hit }
        guard let fetcher else { throw CloudError.missing }
        let offset = index * CloudAudioCache.chunk
        let last = min((total ?? Int64.max) - 1,offset + CloudAudioCache.chunk - 1)
        guard offset <= last else { throw CloudError.range }
        let range = HTTPByteRange(start:offset,end:last)
        switch try await fetcher.fetch(range,fallback:fallback && lease != nil,progress:progress) {
        case .whole(let temp):
            guard lease != nil else {
                try? FileManager.default.removeItem(at:temp)
                throw CloudError.range
            }
            progress(.init(phase:.verifying,bytes:total ?? 0,total:total))
            ready(try await cache.install(temp,track:track))
            guard let data = try await cache.read(track,index:index,total:total) else { throw CloudError.corrupt }
            return data
        case .bytes(let data,let length):
            try Task.checkCancellation()
            if let total, total != length { throw CloudError.conflict }
            total = length
            if lease == nil {
                memoryBlock = (index,data)
                return data
            }
            if try await cache.store(data,index:index,total:length,track:track) {
                progress(.init(phase:.verifying,bytes:length,total:length))
                ready(try await cache.assemble(track,total:length))
            }
            return data
        }
    }

    func prime(prefetch: Bool = false) async throws -> Int64 {
        if local == nil { _ = try await block(0,fallback:!prefetch) }
        guard let total, total > 0 else { throw CloudError.corrupt }
        return total
    }

    func read(offset: Int64, count: Int) async throws -> Data {
        guard offset >= 0, count > 0, let total, offset < total else { throw CloudError.range }
        let data = try await block(offset / CloudAudioCache.chunk)
        let start = Int(offset % CloudAudioCache.chunk)
        guard start < data.count else { throw CloudError.range }
        return data.subdata(in:start..<(start + min(count,data.count - start)))
    }

    func materialize() async throws -> CloudLocalAudio {
        guard lease != nil else { throw CloudError.range }
        if let local { return local }
        var written: Int64 = 0
        repeat {
            try Task.checkCancellation()
            progress(.init(phase:.caching,bytes:written,total:total))
            let data = try await block(written / CloudAudioCache.chunk)
            if let local { return local }
            written += Int64(data.count)
        } while written < (total ?? 0)
        // A previous process may have stopped between the last part and the atomic move.
        guard let total, written == total else { throw CloudError.corrupt }
        progress(.init(phase:.verifying,bytes:written,total:total))
        ready(try await cache.assemble(track,total:total))
        guard let local else { throw CloudError.corrupt }
        return local
    }
}

final class CloudPrefetcher: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private var task: Task<Void,Never>?
    init() { monitor.start(queue:DispatchQueue(label:"cloud.prefetch.path")) }
    @MainActor func cancel() { task?.cancel(); task = nil }
    @MainActor func schedule(_ track: CloudTrack?, account: CloudAccount?) {
        cancel()
        guard let track, let account, account.enabled, !account.kind.system, !track.missing else { return }
        let path = monitor
        task = Task.detached(priority:.background) {
            do {
                try await Task.sleep(nanoseconds:1_500_000_000)
                let allow = UserDefaults.standard.bool(forKey:CloudAudioCache.cellularKey)
                let network = path.currentPath
                guard network.status == .satisfied, !network.isConstrained,
                      allow || (!network.usesInterfaceType(.cellular) && !network.isExpensive) else { return }
                guard !(await CloudAudioCache.shared.isCloudOnly(track)),
                      await CloudAudioCache.shared.compactBytes(track) == nil else { return }
                let reader = try await CloudAudioReader.open(track,account:account,cellular:allow)
                _ = try await reader.prime(prefetch:true)
            } catch {
                // A failed speculative read must never interrupt the current track.
            }
        }
    }
    deinit { task?.cancel(); monitor.cancel() }
}
