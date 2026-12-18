import Foundation
import MediaPlayer
import UIKit
import ImageIO
import AVFoundation

/// Owns the system controls only while the music mode owns audio playback.
@MainActor final class OfflineNowPlaying {
    private var targets: [(MPRemoteCommand, Any)] = []
    private var info: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var artworkID: UUID?
    private var artworkSettings: OfflineLockScreenArtwork.Settings?
    private var artworkRevision: String?
    private weak var player: OfflinePlayback?
    private var favoriteTarget: Any?
    private var favoriteID: UUID?
    private(set) var active = false

    func activate(player: OfflinePlayback) {
        guard !active else { return }
        active = true
        self.player = player
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { [weak player] _ in
            Task { @MainActor in player?.remotePlay() }; return .success
        }
        register(center.pauseCommand) { [weak player] _ in
            Task { @MainActor in player?.remotePause() }; return .success
        }
        register(center.togglePlayPauseCommand) { [weak player] _ in
            Task { @MainActor in player?.remoteToggle() }; return .success
        }
        register(center.nextTrackCommand) { [weak player] _ in
            Task { @MainActor in player?.remoteSkip(1) }; return .success
        }
        register(center.previousTrackCommand) { [weak player] _ in
            Task { @MainActor in player?.remoteSkip(-1) }; return .success
        }
        register(center.changePlaybackPositionCommand) { [weak player] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                  position.isFinite else { return .commandFailed }
            Task { @MainActor in player?.remoteSeek(position) }; return .success
        }
    }

    private func register(_ command: MPRemoteCommand, handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: handler)))
    }

    func update(track: SavedTrack?, duration: Double, time: Double, playing: Bool, favoritable: Bool) {
        guard active, let track = track else { return }
        updateFavorite(track: track, enabled: favoritable && OfflineLockScreenArtwork.favoriteEnabled)
        let settings = OfflineLockScreenArtwork.Settings.current
        let coverURL = SongLibrary.displayCoverURL(track)
        let attributes = coverURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) }
        let revision = coverURL.map { url in
            "\(url.lastPathComponent)-\(attributes?.contentModificationDate?.timeIntervalSince1970 ?? 0)-\(attributes?.fileSize ?? 0)"
        }
        if artworkID != track.id || artworkSettings != settings || artworkRevision != revision {
            artworkTask?.cancel()
            artworkID = track.id
            artworkSettings = settings
            artworkRevision = revision
            info = [MPMediaItemPropertyTitle: track.displayTitle,
                    MPMediaItemPropertyArtist: L10n.artist(track),
                    MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                    MPNowPlayingInfoPropertyExternalContentIdentifier: track.id.uuidString]
            let id = track.id
            if let url = coverURL {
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
                    guard let self = self, !Task.isCancelled, self.active, self.artworkID == id, self.artworkSettings == settings, self.artworkRevision == revision, let image = image else { return }
                    self.info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    // The system requests the video only when immersive art is visible.
#if compiler(>=6.2)
                    if #available(iOS 26.0, *), settings.immersive, let source = image.cgImage {
                        self.info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = OfflineLockScreenArtwork.make(source: source, id: id, revision: revision ?? "cover", portrait: true, motion: settings.motion)
                        self.info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = OfflineLockScreenArtwork.make(source: source, id: id, revision: revision ?? "cover", portrait: false, motion: settings.motion)
                    }
#endif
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

    func updateWave(track: WaveCandidate?, duration: Double, time: Double, playing: Bool) {
        guard active else { return }
        if artworkID != nil { artworkTask?.cancel(); artworkTask = nil; artworkID = nil; artworkRevision = nil }
        if favoriteID != nil { clearFavorite() }
        guard let track else {
            info.removeAll()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let length = duration.isFinite ? max(0, duration) : 0
        let position = time.isFinite ? max(0, time) : 0
        info = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: length > 0 ? min(position, length) : position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyExternalContentIdentifier: track.id
        ]
        publish()
    }

    private func updateFavorite(track: SavedTrack, enabled: Bool) {
        let command = MPRemoteCommandCenter.shared().likeCommand
        if !enabled {
            clearFavorite()
            return
        }
        if favoriteID != track.id {
            clearFavorite()
            let id = track.id
            favoriteID = id
            favoriteTarget = command.addTarget { [weak player = self.player] event in
                guard let feedback = event as? MPFeedbackCommandEvent else { return .commandFailed }
                let selected = !feedback.isNegative
                Task { @MainActor in player?.setLockScreenFavorite(selected, trackID: id) }
                return .success
            }
        }
        command.localizedTitle = L10n.text("Add to favorites")
        command.localizedShortTitle = L10n.text("Favorites")
        command.isActive = track.favorite == true
        command.isEnabled = true
    }

    private func clearFavorite() {
        let command = MPRemoteCommandCenter.shared().likeCommand
        if let favoriteTarget = favoriteTarget { command.removeTarget(favoriteTarget) }
        favoriteTarget = nil; favoriteID = nil
        command.isEnabled = false; command.isActive = false
    }

    private func publish() { MPNowPlayingInfoCenter.default().nowPlayingInfo = info }

    func deactivate() {
        guard active else { return }
        active = false
        artworkTask?.cancel(); artworkTask = nil; artworkID = nil; artworkSettings = nil; artworkRevision = nil
        clearFavorite(); player = nil
        for (command, token) in targets {
            command.removeTarget(token)
            command.isEnabled = false
        }
        targets.removeAll()
        info.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
