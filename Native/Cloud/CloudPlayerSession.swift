import Foundation
import AVFoundation

@MainActor final class CloudPlayerSession {
    enum Event {
        case open(AVURLAsset)
        case status(String?)
        case failure(String)
        case metadata(CloudMetadata)
    }
    private var compact: CloudLocalAudio?
    private var streamingOnly = false
    private var engine: CloudStreamingEngine?
    private var load: Task<Void,Never>?
    private var tags: Task<Void,Never>?
    private var wave: Task<Void,Never>?
    private let song: SavedTrack
    private let account: CloudAccount?
    private let event: (Event) -> Void
    private var closed = false
    private var fallingBack = false

    init(_ song: SavedTrack, account: CloudAccount?, event: @escaping (Event) -> Void) {
        self.song = song
        self.account = account
        self.event = event
    }
    func start() {
        guard let ref = song.cloud else { return }
        event(.status(L10n.text("Cloud connecting")))
        load = Task { [weak self] in
            guard let self else { return }
            do {
                streamingOnly = await CloudAudioCache.shared.isCloudOnly(ref)
                if !streamingOnly, let copy = try await CloudAudioCache.shared.compactAudio(ref) {
                    try Task.checkCancellation()
                    guard !closed else { return }
                    compact = copy
                    event(.status(nil))
                    event(.open(AVURLAsset(url:copy.audio.url)))
                    return
                }
                let reader = try await CloudAudioReader.open(ref,account:account,streamingOnly:streamingOnly,progress:{ [weak self] value in
                    Task { @MainActor in
                        guard let self, !self.closed, self.engine == nil || self.fallingBack else { return }
                        self.event(.status(value.label))
                    }
                },onComplete:{ [weak self] audio in
                    Task { @MainActor in
                        if self?.engine?.streaming == true { self?.analyze(audio) }
                    }
                })
                let length = try await reader.prime()
                let local = await reader.local
                try install(reader,length:length,local:local)
            } catch { failure(error) }
        }
    }

    private func install(_ reader: CloudAudioReader, length: Int64, local: CloudLocalAudio?) throws {
        try Task.checkCancellation()
        guard !closed else { return }
        let current = try CloudStreamingEngine(reader:reader,length:length,local:local)
        engine = current
        event(.status(current.streaming ? L10n.text("Cloud buffering") : nil))
        event(.open(current.asset))
        tags?.cancel()
        tags = Task { [weak self] in
            guard let self else { return }
            do {
                let info = try await CloudMetadata.extract(current.asset,song:song,account:account,local:local,
                                                           waveform:false,sidecars:true)
                if !closed && !Task.isCancelled { event(.metadata(info)) }
            } catch { /* Missing tags are independent of AVPlayer readiness. */ }
        }
        if let local { analyze(local) }
    }
    private func analyze(_ audio: CloudLocalAudio) {
        guard !closed else { return }
        wave?.cancel()
        wave = Task { [weak self] in
            guard let self else { return }
            let metadata = try? await CloudMetadata.extract(AVURLAsset(url:audio.audio.url),song:song,
                                                            account:nil,local:audio,waveform:true,sidecars:false)
            if let metadata, !closed, !Task.isCancelled { event(.metadata(metadata)) }
        }
    }

    func fallback() -> Bool {
        guard !streamingOnly, let engine, engine.streaming, !closed, !fallingBack else { return false }
        fallingBack = true
        tags?.cancel()
        engine.cancel()
        event(.status(L10n.text("Downloading audio")))
        load = Task { [weak self] in
            guard let self else { return }
            do {
                let local = try await engine.reader.materialize()
                fallingBack = false
                try install(engine.reader,length:local.audio.bytes,local:local)
            } catch { failure(error) }
        }
        return true
    }
    private func failure(_ error: Error) {
        guard !closed, !Task.isCancelled else { return }
        event(.failure((error as? CloudError)?.key ?? "Cloud request failed"))
    }
    func close() {
        closed = true
        load?.cancel()
        tags?.cancel()
        wave?.cancel()
        engine?.cancel()
        engine = nil
        compact = nil
    }
}

struct CloudPlaybackState: Codable {
    var queue = OfflineQueue()
    var position: Double = 0
    var recent: [UUID] = []
    var modified = Date.distantPast
}

@MainActor final class CloudPlaybackHistory {
    static let shared = CloudPlaybackHistory()
    static let restored = Notification.Name("MagicTiles.cloudPlaybackRestored")
    private let writer = DispatchQueue(label:"cloud.playback.history",qos:.utility)
    private(set) var value = LocalProgressStore.read("MT.playback.v1",fallback:CloudPlaybackState())
    private var lastSave = Date.distantPast
    func save(_ snapshot: @autoclosure () -> OfflineQueue, time: Double, played: Bool = false, force: Bool = true) {
        guard time.isFinite, force || Date().timeIntervalSince(lastSave) >= 30 else { return }
        let queue = snapshot()
        guard queue.current != nil else { return }
        lastSave = Date()
        value.queue = queue
        value.position = max(0,time)
        value.modified = lastSave
        if let id = queue.current, played, value.recent.first != id {
            value.recent.removeAll { $0 == id }
            value.recent.insert(id,at:0)
        }
        persist()
        if force { NotificationCenter.default.post(name:SongLibrary.changed,object:nil) }
    }
    func restore(_ bookmark: CloudPlaybackState) {
        value = bookmark
        persist()
        NotificationCenter.default.post(name:Self.restored,object:nil)
    }
    private func persist() {
        let snapshot = value
        writer.async { LocalProgressStore.write(snapshot,key:"MT.playback.v1") }
    }
}
