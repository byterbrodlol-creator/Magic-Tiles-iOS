import SwiftUI
import AVFoundation
import UIKit

/// Archive and Cloud Music share this AVPlayer transport. The same OfflinePlayback
/// owns exposed transport, audio session, now-playing and the throttled UI clock.
@MainActor final class InternetArchivePlayback {
    enum Event { case ready(Double?), ended, failed }
    private var player: AVPlayer?
    private var observation: NSKeyValueObservation?
    private var ending: NSObjectProtocol?
    private var failing: NSObjectProtocol?
    private var generation = UUID()
    private var pendingSeek: (id: UUID, seconds: Double)?
    private(set) var hasFailed = false

    var time: Double {
        // A clock tick can arrive before AVPlayer has applied a seek. Keep the
        // user's position visible until the most recent request has settled.
        if let pendingSeek { return pendingSeek.seconds }
        let value = player?.currentTime().seconds ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    func open(_ url: URL, event: @escaping (Event) -> Void) {
        open(AVURLAsset(url:url),event:event)
    }

    func open(_ asset: AVURLAsset, event: @escaping (Event) -> Void) {
        close()
        let current = generation
        let item = AVPlayerItem(asset:asset)
        // Let AVFoundation adapt forward buffering to rate, format and throughput.
        item.preferredForwardBufferDuration = 0
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        self.player = player
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                if item.status == .readyToPlay {
                    let duration = item.duration.seconds
                    event(.ready(duration.isFinite && duration > 0 ? duration : nil))
                } else if item.status == .failed {
                    self.hasFailed = true
                    event(.failed)
                }
            }
        }
        ending = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard self?.generation == current else { return }
                event(.ended)
            }
        }
        failing = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.hasFailed = true
                event(.failed)
            }
        }
    }

    func setVolume(_ volume: Float) { player?.volume = volume }

    func play(volume: Float) { player?.volume = volume; player?.play() }
    func pause() { player?.pause() }
    func seek(_ seconds: Double) {
        guard let player, seconds.isFinite else { return }
        let id = UUID()
        pendingSeek = (id, seconds)
        let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                if self?.pendingSeek?.id == id { self?.pendingSeek = nil }
            }
        }
    }

    func close() {
        generation = UUID()
        pendingSeek = nil
        player?.pause()
        player = nil
        observation?.invalidate()
        observation = nil
        if let ending { NotificationCenter.default.removeObserver(ending) }
        if let failing { NotificationCenter.default.removeObserver(failing) }
        ending = nil
        failing = nil
        hasFailed = false
    }

    deinit {
        if let ending { NotificationCenter.default.removeObserver(ending) }
        if let failing { NotificationCenter.default.removeObserver(failing) }
    }
}

struct ArchiveRemoteArtwork: View {
    let url: URL?
    let size: CGFloat
    @State private var depictedURL: URL?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if depictedURL == url, let image { Image(uiImage: image).resizable().scaledToFill() }
            else {
                Rectangle().fill(SpectrumStyle.surface)
                    .overlay { OfflineGlyph("music.note", size: min(size * 0.45, 28)) }
            }
        }.frame(width: size, height: size).clipped().accessibilityHidden(true)
         .task(id: url) {
             guard let url else { image = nil; depictedURL = nil; return }
             let bytes = await ArchiveCoverCache.shared.image(url)
             guard !Task.isCancelled else { return }
             image = bytes.flatMap { UIImage(data: $0) }
             depictedURL = url
         }
    }
}
