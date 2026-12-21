import Foundation

#if canImport(UIKit)
extension SpectrumMedia {
    init(_ song: SavedTrack, duration: Double) {
        self.init(trackID: song.id, fingerprint: song.fingerprint, title: song.displayTitle,
                  artist: song.artist, album: song.metadata?.album ?? "",
                  duration: duration.isFinite ? max(duration, 0) : 0,
                  bpm: song.bpm.flatMap { $0.isFinite ? $0 : nil },
                  origin: song.sourceName, hasArtwork: song.customCover == true || song.metadata?.artwork == true)
    }
}
#endif

/// Attached to the audio transport, never to the profile or its UI timer.
/// Each active player supplies its real playhead. Heartbeats continue on lock.
@MainActor final class SpectrumListener {
    private let store: SpectrumStatistics
    private let sample: (Double) -> SpectrumTimeline.Sample
    private var timeline: SpectrumTimeline?
    private var timer: Timer?
    private var read: (() -> Double)?

    init(store: SpectrumStatistics = .shared,
         sample: @escaping (Double) -> SpectrumTimeline.Sample = { .init(position: $0) }) {
        self.store = store
        self.sample = sample
        store.register(self)
    }

    // Rebase at the live position without controlling playback or touching
    // the timer. A paused player stays paused until the transport resumes it.
    func restartAfterReplacement() {
        guard let old = timeline, let position = read?() else { return }
        let now = sample(position.isFinite ? max(0, position) : 0)
        var current = SpectrumTimeline(media: old.media, source: old.source, started: now.date)
        var events = current.observe(.start, now)
        if old.paused { events += current.observe(.pause, now) }
        timeline = current
        store.record(current, events: events, generation: store.playbackGeneration)
    }

    func play(_ media: SpectrumMedia, source: String, position: @escaping () -> Double) {
        read = position
        if let timeline, timeline.media.matches(media) {
            self.timeline?.media = media
            if timeline.paused { submit(.resume) }
        } else {
            timeline = SpectrumTimeline(media: media, source: source, started: Date())
            submit(.start)
        }
        guard timer == nil else { return }
        let heartbeat = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkpoint() }
        }
        heartbeat.tolerance = 0.4
        RunLoop.main.add(heartbeat, forMode: .common)
        timer = heartbeat
    }

    func update(_ media: SpectrumMedia) {
        if timeline?.media.matches(media) == true { timeline?.media = media }
    }

    func checkpoint() {
        guard timeline?.paused == false else { return }
        submit(.listen)
    }

    func seek(to position: Double) { submit(.seek, target: position) }

    func pause() {
        guard timeline?.paused == false else { return }
        submit(.pause)
        timer?.invalidate()
        timer = nil
    }

    func finish(_ action: SpectrumAction, position: Double? = nil) {
        submit(action, position: position)
        timer?.invalidate()
        timer = nil
        read = nil
        timeline = nil
    }

    private func submit(_ action: SpectrumAction, position: Double? = nil, target: Double? = nil) {
        guard var current = timeline, let value = position ?? read?() else { return }
        let events = current.observe(action, sample(value), seekTo: target)
        timeline = current
        store.record(current, events: events, generation: store.playbackGeneration)
    }

    deinit { timer?.invalidate() }
}
