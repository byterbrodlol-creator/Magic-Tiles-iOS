import Foundation
import MediaPlayer
import UIKit
import ImageIO

/// Owns the system controls only while the music mode owns audio playback.
@MainActor final class OfflineNowPlaying {
    private var targets: [(MPRemoteCommand, Any)] = []
    private var info: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var artworkID: UUID?
    private(set) var active = false

    func activate(player: OfflinePlayback) {
        guard !active else { return }
        active = true
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { [weak player] _ in
            Task { @MainActor in player?.resume() }; return .success
        }
        register(center.pauseCommand) { [weak player] _ in
            Task { @MainActor in player?.pause() }; return .success
        }
        register(center.togglePlayPauseCommand) { [weak player] _ in
            Task { @MainActor in player?.toggle() }; return .success
        }
        register(center.nextTrackCommand) { [weak player] _ in
            Task { @MainActor in player?.skip(1) }; return .success
        }
        register(center.previousTrackCommand) { [weak player] _ in
            Task { @MainActor in player?.skip(-1) }; return .success
        }
        register(center.changePlaybackPositionCommand) { [weak player] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                  position.isFinite else { return .commandFailed }
            Task { @MainActor in player?.seek(position) }; return .success
        }
    }

    private func register(_ command: MPRemoteCommand, handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: handler)))
    }

    func update(track: SavedTrack?, duration: Double, time: Double, playing: Bool) {
        guard active, let track = track else { return }
        if artworkID != track.id {
            artworkTask?.cancel()
            artworkID = track.id
            info = [MPMediaItemPropertyTitle: track.displayTitle,
                    MPMediaItemPropertyArtist: L10n.artist(track),
                    MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                    MPNowPlayingInfoPropertyExternalContentIdentifier: track.id.uuidString]
            let id = track.id
            if let url = SongLibrary.displayCoverURL(track) {
                artworkTask = Task { [weak self] in
                    let worker = Task.detached(priority: .utility) { () -> UIImage? in
                        guard !Task.isCancelled,
                              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceThumbnailMaxPixelSize: 1600
                              ] as CFDictionary) else { return nil }
                        return UIImage(cgImage: image)
                    }
                    let image = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                    guard let self = self, !Task.isCancelled, self.active, self.artworkID == id, let image = image else { return }
                    self.info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.publish()
                }
            }
        }
        info[MPMediaItemPropertyPlaybackDuration] = max(0, duration)
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, min(time, duration))
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        publish()
    }

    private func publish() { MPNowPlayingInfoCenter.default().nowPlayingInfo = info }

    func deactivate() {
        guard active else { return }
        active = false
        artworkTask?.cancel(); artworkTask = nil; artworkID = nil
        for (command, token) in targets {
            command.removeTarget(token)
            command.isEnabled = false
        }
        targets.removeAll()
        info.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
