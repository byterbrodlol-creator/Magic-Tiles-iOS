import Foundation
import MediaPlayer
import UIKit

/// Owns the system controls only while the music mode owns audio playback.
@MainActor final class OfflineNowPlaying {
    private var targets: [(MPRemoteCommand, Any)] = []
    private(set) var info: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var motionTask: Task<[MotionArtworkClip], Never>?
    private var generation = UUID()
    private var artworkID: UUID?
    private var waveID: String?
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
        guard active else { return }
        guard let track else {
            cancelArtwork()
            clearFavorite()
            info.removeAll()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        updateFavorite(track: track, enabled: favoritable && OfflineLockScreenArtwork.favoriteEnabled)
        let settings = OfflineLockScreenArtwork.Settings.current
        let coverURL = SongLibrary.displayCoverURL(track)
        let archiveCover = player?.archiveRecording?.release.artwork
        let attributes = coverURL.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) }
        let imageRevision = coverURL.map { url in
            "\(url.lastPathComponent)-\(attributes?.contentModificationDate?.timeIntervalSince1970 ?? 0)-\(attributes?.fileSize ?? 0)"
        }
        let album = track.metadata?.album ?? track.archiveCredit?.album
        let revision = [imageRevision ?? archiveCover?.absoluteString ?? "", track.customCoverVersion?.uuidString ?? "", track.artist,
                        track.displayTitle, album ?? ""].joined(separator: "\u{0}")
        if artworkID != track.id || artworkSettings != settings || artworkRevision != revision {
            cancelArtwork()
            artworkID = track.id
            artworkSettings = settings
            artworkRevision = revision
            info = [MPMediaItemPropertyTitle: track.displayTitle,
                    MPMediaItemPropertyArtist: L10n.artist(track),
                    MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                    MPNowPlayingInfoPropertyExternalContentIdentifier: track.id.uuidString]
            if let album { info[MPMediaItemPropertyAlbumTitle] = album }
            let ticket = generation
            let lookup = MotionArtworkQuery(artist: track.artist, album: album, title: track.displayTitle)
            artworkTask = Task { [weak self] in
                var image = await OfflineLockScreenArtwork.image(at: coverURL)
                if image == nil, !Task.isCancelled, let archiveCover,
                   let bytes = await ArchiveCoverCache.shared.image(archiveCover) {
                    image = UIImage(data: bytes)
                }
                guard let self, !Task.isCancelled, self.active, self.generation == ticket else { return }
                if let image { self.installStill(image) }
#if compiler(>=6.2)
                if #available(iOS 26.0, *), settings.immersive {
                    let custom = settings.motion ? SongLibrary.customMotionCoverURL(track) : nil
                    self.prepareMotion(image: image, custom: custom,
                        query: track.customCover == true ? nil : lookup, ticket: ticket, settings: settings,
                        id: MotionArtworkStore.key(revision + String(settings.motion)))
                }
#endif
                self.publish()
            }
        }
        updateTransport(duration: duration, time: time, playing: playing)
    }

    private func updateTransport(duration: Double, time: Double, playing: Bool) {
        let length = duration.isFinite ? max(0, duration) : 0
        let position = time.isFinite ? max(0, time) : 0
        info[MPMediaItemPropertyPlaybackDuration] = length
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = length > 0 ? min(position, length) : position
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        publish()
    }

    private func cancelArtwork() {
        generation = UUID()
        artworkTask?.cancel()
        artworkTask = nil
        motionTask?.cancel()
        motionTask = nil
        artworkID = nil
        waveID = nil
        artworkRevision = nil
        artworkSettings = nil
    }

    private func installStill(_ image: UIImage) {
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

#if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func prepareMotion(image: UIImage?, custom: URL?, query: MotionArtworkQuery?,
                               ticket: UUID, settings: OfflineLockScreenArtwork.Settings, id: String) {
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        let supported = Set(MotionArtworkRatio.allCases.filter { keys.contains(OfflineLockScreenArtwork.key(for: $0)) })
        guard !supported.isEmpty else { return }
        let enabled = settings.motion && (custom != nil || query != nil)
        if let source = image?.cgImage {
            for ratio in supported {
                info[OfflineLockScreenArtwork.key(for: ratio)] = OfflineLockScreenArtwork.placeholder(
                    source: source, ratio: ratio, id: id
                ) { [weak self] in
                    guard enabled, let self else { return nil }
                    let clips = await self.resolveArtwork(ticket, custom: custom, query: query, supported: supported)
                    return clips.first { $0.ratio == ratio }?.url
                }
            }
        } else if enabled {
            // Without a local still there is no preview to solicit a video
            // request. Give short skips time to cancel the lookup.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                _ = await self?.resolveArtwork(ticket, custom: custom, query: query, supported: supported)
            }
        }
    }

    @available(iOS 26.0, *)
    private func resolveArtwork(_ ticket: UUID, custom: URL?, query: MotionArtworkQuery?,
                                supported: Set<MotionArtworkRatio>) async -> [MotionArtworkClip] {
        guard active, ticket == generation, !UIAccessibility.isReduceMotionEnabled else { return [] }
        // Both ratio handlers may run concurrently. Resolve the album once.
        if let motionTask { return await motionTask.value }
        let task = Task<[MotionArtworkClip], Never>(priority: .utility) { [weak self] in
            var clips: [MotionArtworkClip] = []
            if let custom {
                if let clip = try? await MotionArtworkClip(file: custom, id: custom.lastPathComponent),
                   supported.contains(clip.ratio) { clips.append(clip) }
            } else if let query {
                clips = await MotionArtworkStore.shared.clips(for: query, supported: supported, allowNetwork: true)
            }
            guard let self, self.active, self.generation == ticket, !Task.isCancelled,
                  let first = clips.first else { return [] }
            // A new ID gives the system a preview matching the actual first
            // frame. Remove placeholders for variants the album doesn't have.
            for variant in supported { self.info.removeValue(forKey: OfflineLockScreenArtwork.key(for: variant)) }
            for clip in clips {
                self.info[OfflineLockScreenArtwork.key(for: clip.ratio)] = OfflineLockScreenArtwork.movie(clip)
            }
            if self.info[MPMediaItemPropertyArtwork] == nil { self.installStill(UIImage(cgImage: first.firstFrame)) }
            self.publish()
            return clips
        }
        motionTask = task
        return await task.value
    }
#endif

    func updateWave(track: WaveCandidate?, duration: Double, time: Double, playing: Bool) {
        guard active else { return }
        if favoriteID != nil { clearFavorite() }
        guard let track else {
            cancelArtwork()
            info.removeAll()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        // A scene change republishes the clock. Keep the existing artwork
        // through that handoff, even after Wave evicts its temporary file.
        let revision = [track.artwork?.absoluteString ?? "", track.title, track.artist,
                        track.album ?? ""].joined(separator: "\u{0}")
        if waveID != track.id || artworkRevision != revision {
            cancelArtwork()
            waveID = track.id
            artworkRevision = revision
            info = [
                MPMediaItemPropertyTitle: track.title,
                MPMediaItemPropertyArtist: track.artist,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                MPNowPlayingInfoPropertyExternalContentIdentifier: track.id
            ]
            if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
            if let url = track.artwork, url.isFileURL {
                let ticket = generation
                artworkTask = Task { [weak self] in
                    guard let image = await OfflineLockScreenArtwork.image(at: url),
                          let self, self.active, !Task.isCancelled, self.generation == ticket else { return }
                    self.installStill(image)
                    self.publish()
                }
            }
        }
        updateTransport(duration: duration, time: time, playing: playing)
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
        cancelArtwork()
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
