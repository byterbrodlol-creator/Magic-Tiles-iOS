import AVFoundation

extension CloudProgress {
    var label: String {
        if phase == .compressing { return L10n.text(phase.rawValue) }
        let amount = Double(bytes) / 1_000_000
        let formatted = String(format:"%.1f",amount)
        let size = total.map { " / " + String(format:"%.1f",Double($0) / 1_000_000) } ?? ""
        return L10n.text(phase.rawValue) + " · " + formatted + size + " " + L10n.text("MB")
    }
}

/// Keeps network latency out of gameplay. The previous playable lease is released
/// only when SongPreparation successfully commits a replacement player.
final class CloudGamePreparation {
    private var worker: Task<Void,Never>?
    private var generation = UUID()
    private var prepared: CloudLocalAudio?
    private var active: CloudLocalAudio?
    private(set) var progress: CloudProgress?
    private(set) var retry: UUID?
    var running: Bool { worker != nil }
    func cancel() { worker?.cancel() }
    func clearRetry() { retry = nil }
    func committed(_ url: URL?) {
        if let prepared, prepared.audio.url == url { active = prepared }
        else if active?.audio.url != url { active = nil }
        prepared = nil
    }
    func finished() { prepared = nil }

    func begin(_ song: SavedTrack, game: Game, ready: @escaping (URL,SavedTrack) -> Void, failed: @escaping () -> Void) {
        guard let remote = song.cloud else { return }
        let id = UUID()
        generation = id
        progress = CloudProgress(phase:.caching,total:remote.file.bytes)
        game.status = progress?.label ?? ""
        worker = Task { @MainActor [weak game] in
            guard let game else { return }
            do {
                let account = CloudAccountManager.shared.account(remote.account)
                let reader = try await CloudAudioReader.open(remote,account:account,progress:{ [weak self,weak game] update in
                    Task { @MainActor in
                        guard let self, self.generation == id, self.worker != nil else { return }
                        self.progress = update
                        game?.status = update.label
                    }
                })
                let local = try await reader.materialize()
                try Task.checkCancellation()
                progress = .init(phase:.preparing,bytes:local.audio.bytes,total:local.audio.bytes)
                game.status = progress?.label ?? ""
                let info = try await CloudMetadata.extract(AVURLAsset(url:local.audio.url),song:song,account:account,
                                                           local:local,waveform:false,sidecars:false)
                try Task.checkCancellation()
                guard let updated = game.updateCloudSong(song,info:info) else { throw CloudError.conflict }
                prepared = local
                worker = nil
                progress = nil
                ready(local.audio.url,updated)
            } catch {
                worker = nil
                progress = nil
                retry = song.id
                game.status = Task.isCancelled ? "Cloud cancelled" : (error as? CloudError)?.key ?? "Cloud request failed"
                failed()
            }
        }
    }
    deinit { worker?.cancel() }
}
