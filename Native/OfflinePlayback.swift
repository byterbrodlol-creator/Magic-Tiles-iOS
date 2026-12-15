import Foundation
import SwiftUI
import AVFoundation
import Combine

/// Only progress/lyrics subscribers observe the clock; the catalogue never
/// invalidates at audio tick frequency.
final class OfflinePlaybackClock: ObservableObject {
    @Published fileprivate(set) var time: Double = 0
}

@MainActor final class OfflinePlayback: ObservableObject {
    @Published private(set) var queue = OfflineQueue()
    @Published private(set) var playing = false
    /// Intent survives asynchronous track changes; artwork must not close between songs.
    @Published private(set) var artworkPlaying = false
    @Published private(set) var loading = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var samples: [Float] = []
    @Published private(set) var adaptiveAccent: Color?
    @Published private(set) var error: String?
    @Published private(set) var sleepMinutes = 0
    let clock = OfflinePlaybackClock()

    private weak var game: Game?
    private let playback = GamePlayback()
    private let nowPlaying = OfflineNowPlaying()
    private var foreground = true
    private var ownsAudioSession = false
    private var loadTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var request = UUID()
    private var pendingAutoplay = false
    private var timer: Timer?
    private var sleepTask: Task<Void, Never>?
    private static let orderKey = "MT.offlinePlayer.order"

    var track: SavedTrack? { track(queue.current) }
    func track(_ id: UUID?) -> SavedTrack? {
        guard let id = id else { return nil }
        return game?.library.first { $0.id == id }
    }

    func attach(_ game: Game) {
        self.game = game
        if queue.order.isEmpty {
            let saved = (UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []).compactMap { UUID(uuidString: $0) }
            queue.reconcile(saved)
        }
        reconcile()
        if queue.current == nil, let id = game.selectedTrackID ?? queue.order.first {
            select(id, source: queue.order, autoplay: false)
        }
    }

    func reconcile() {
        let old = queue.current
        queue.reconcile(game?.library.map(\.id) ?? [])
        if old != nil && queue.current == nil { stop() }
    }

    func reorder(_ ids: [UUID]) {
        queue.setOrder(ids)
        UserDefaults.standard.set(queue.order.map(\.uuidString), forKey: Self.orderKey)
    }
    func moveUpcoming(_ id: UUID, before target: UUID) { queue.moveUpcoming(id, before: target) }
    func enqueue(_ id: UUID) { queue.append(id) }
    func playNext(_ id: UUID) { queue.playNext(id) }
    func removeUpcoming(_ id: UUID) { queue.remove(id) }
    func toggleShuffle() { queue.shuffle.toggle(); if queue.shuffle { queue.shuffleUpcoming() } }
    func shuffleUpcoming() { queue.shuffleUpcoming() }
    func cycleRepeat() { queue.repeatMode = OfflineQueue.RepeatMode(rawValue: (queue.repeatMode.rawValue + 1) % 3) ?? .off }

    func select(_ id: UUID, source: [UUID]? = nil, autoplay: Bool = true) {
        guard track(id) != nil else { return }
        if queue.current == id && source == nil && playback.player != nil {
            if autoplay { resume() }
            return
        }
        queue.select(id, from: source)
        if queue.shuffle && source != nil { queue.shuffleUpcoming() }
        load(id, autoplay: autoplay)
    }

    func skip(_ direction: Int, automatic: Bool = false) {
        let wasPlaying = playing || pendingAutoplay || automatic
        let old = queue.current
        guard let id = direction > 0 ? queue.advance(automatic: automatic, randomIndex: { _ in 0 }) : queue.previous() else {
            if automatic { pause() }
            return
        }
        if old == id, playback.player != nil {
            seek(0)
            if wasPlaying { resume() }
        } else { load(id, autoplay: wasPlaying) }
    }

    private func load(_ id: UUID, autoplay: Bool) {
        cancelLoad()
        playback.player?.stop()
        playback.player = nil
        stopClock()
        artworkPlaying = autoplay
        playing = false; error = nil; samples = []
        clock.time = 0
        guard let track = track(id), let url = game?.audioURL(for: id) else {
            duration = 0; loading = false; artworkPlaying = false; error = "Offline audio unavailable"; nowPlaying.deactivate(); return
        }
        duration = max(0, track.duration)
        publishNowPlaying()
        loading = true
        pendingAutoplay = autoplay
        let token = request
        // Decode/prepare outside the main thread. A superseded result never
        // installs a player or overwrites the new track's state.
        loadTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> AVAudioPlayer? in
                guard !Task.isCancelled, let audio = try? AVAudioPlayer(contentsOf: url),
                      !Task.isCancelled, audio.prepareToPlay() else { return nil }
                return Task.isCancelled ? nil : audio
            }
            let prepared = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self = self, !Task.isCancelled, self.request == token else { return }
            self.loading = false
            let shouldPlay = self.pendingAutoplay
            self.pendingAutoplay = false
            guard let audio = prepared else { self.artworkPlaying = false; self.error = "Offline playback failed"; self.nowPlaying.deactivate(); return }
            self.playback.player = audio
            self.duration = max(0, audio.duration)
            self.seek(self.clock.time)
            self.playback.didFinish = { [weak self] success in
                Task { @MainActor in
                    guard let self = self, self.request == token, self.playing else { return }
                    if success { self.skip(1, automatic: true) }
                    else { self.pause(); self.error = "Offline playback failed" }
                }
            }
            if shouldPlay { self.resume() }
        }
        let cover = SongLibrary.displayCoverURL(track)
        let key = track.fingerprint
        analysisTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { () -> ([Float], Color)? in
                guard !Task.isCancelled else { return nil }
                let palette = ThemeStyle.coverPalette(cover)
                let waveform = (try? AudioWaveform.samples(url, key: key)) ?? []
                guard !Task.isCancelled else { return nil }
                return (waveform, palette.accent)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self = self, !Task.isCancelled, self.request == token, let result = result else { return }
            self.samples = result.0; self.adaptiveAccent = result.1
        }
    }

    private func cancelLoad() {
        request = UUID()
        pendingAutoplay = false
        loadTask?.cancel(); loadTask = nil
        analysisTask?.cancel(); analysisTask = nil
    }
    func clearError() { error = nil }
    func toggle() { artworkPlaying ? pause() : resume() }
    func resume() {
        if loading { pendingAutoplay = true; artworkPlaying = true; return }
        guard let audio = playback.player else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            ownsAudioSession = true
            audio.volume = Float(min(1, max(0, GamePreferences.volume)))
            if audio.currentTime >= audio.duration { audio.currentTime = 0 }
            guard audio.play() else { artworkPlaying = false; error = "Offline playback failed"; return }
            error = nil; playing = true; artworkPlaying = true
            nowPlaying.activate(player: self)
            publishNowPlaying()
            startClock()
        } catch { self.artworkPlaying = false; self.error = "Offline playback failed" }
    }
    func pause() {
        artworkPlaying = false
        pendingAutoplay = false
        playback.player?.pause()
        if let audio = playback.player { clock.time = audio.currentTime }
        playing = false; stopClock()
        publishNowPlaying()
    }
    func seek(_ value: Double) {
        guard value.isFinite else { return }
        let time = max(0, min(duration, value))
        playback.player?.currentTime = time
        clock.time = time
        publishNowPlaying()
    }
    func stop() {
        cancelLoad(); pause()
        playback.player?.stop(); playback.player = nil
        loading = false; duration = 0; clock.time = 0; samples = []
        adaptiveAccent = nil; setSleep(0)
        nowPlaying.deactivate()
        if ownsAudioSession {
            ownsAudioSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    /// Keep audio alive during locking/backgrounding. Only the UI clock sleeps.
    func setForeground(_ value: Bool) {
        foreground = value
        if let audio = playback.player { clock.time = audio.currentTime }
        if value && playing { startClock() } else { stopClock() }
        publishNowPlaying()
    }
    private func publishNowPlaying() {
        nowPlaying.update(track: track, duration: duration, time: playback.player?.currentTime ?? clock.time, playing: playing)
    }
    func setSleep(_ minutes: Int) {
        sleepTask?.cancel(); sleepTask = nil; sleepMinutes = max(0, min(60, minutes))
        guard sleepMinutes > 0 else { return }
        let delay = UInt64(sleepMinutes) * 60_000_000_000
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.pause(); self?.sleepMinutes = 0
        }
    }
    private func startClock() {
        stopClock()
        guard foreground else { return }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.playing, let audio = self.playback.player else { return }
                self.clock.time = audio.currentTime
            }
        }
        if let timer = timer { RunLoop.main.add(timer, forMode: .common) }
    }
    private func stopClock() { timer?.invalidate(); timer = nil }
    deinit { timer?.invalidate(); loadTask?.cancel(); analysisTask?.cancel(); sleepTask?.cancel() }
}
