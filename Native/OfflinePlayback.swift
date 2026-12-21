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
    @Published private(set) var queue = OfflineQueue() {
        didSet {
            if oldValue.transitionTarget != queue.transitionTarget || oldValue.current != queue.current {
                // Queue edits can land during asynchronous preparation or an overlap.
                refreshDeck()
            }
        }
    }
    @Published private(set) var crossfade = CrossfadeSettings.read(CrossfadeSettings.key, default: CrossfadeSettings())
    @Published private var trackFades = CrossfadeSettings.read(CrossfadeSettings.overridesKey, default: [String: TrackCrossfade]())
    private var deck: CrossfadeDeck?
    private var loadedID: UUID?
    private var outputLevel: Float { Float(min(1, max(0, GamePreferences.volume))) }

    func setCrossfade(_ settings: CrossfadeSettings) {
        guard settings != crossfade, let data = try? JSONEncoder().encode(settings) else { return }
        crossfade = settings
        UserDefaults.standard.set(data, forKey: CrossfadeSettings.key)
        refreshDeck()
    }

    func crossfadeOverride(for track: SavedTrack) -> TrackCrossfade? { trackFades[track.fingerprint] }
    func setCrossfadeOverride(_ value: TrackCrossfade?, for track: SavedTrack) {
        guard !track.fingerprint.isEmpty else { return }
        trackFades[track.fingerprint] = value
        UserDefaults.standard.set(try? JSONEncoder().encode(trackFades), forKey: CrossfadeSettings.overridesKey)
        if track.id == queue.current { refreshDeck() }
    }

    private func refreshDeck() {
        deck?.cancel()
        deck = nil
        guard crossfade.enabled, playing, archiveRecording == nil, cloud == nil, waveSession == nil,
              let song = track, loadedID == song.id, let outgoing = playback.player,
              let next = queue.transitionTarget, let target = track(next), target.cloud == nil,
              let source = localAudio(song.id), let destination = localAudio(next) else { return }
        let edit = crossfadeOverride(for: song)
        guard edit?.mode != .off, crossfade.duration > 0 || edit?.mode == .manual else { return }
        let pending = CrossfadeDeck(target: next, player: outgoing, volume: outputLevel) { [weak self] deck in
            _ = self?.commitTransition(deck)
        }
        deck = pending
        pending.prepare(from: source, to: destination, settings: crossfade, override: edit,
                        bpm: song.bpm, nextBPM: target.bpm)
    }

    private func commitTransition(_ pending: CrossfadeDeck) -> Bool {
        guard pending === deck, playing, queue.transitionTarget == pending.target,
              let audio = pending.takePlaying() else { return false }
        deck = nil
        let wrapped = queue.upcoming.isEmpty
        guard let id = queue.advance(automatic: true), id == pending.target else { audio.stop(); return false }
        listening.finish(.transition)
        if wrapped && smartShuffle { rebuildMix() }
        trimDiscoveries()
        load(id, autoplay: true, continuing: audio)
        return true
    }
    @Published private(set) var playing = false
    /// Intent survives asynchronous track changes; artwork must not close between songs.
    @Published private(set) var artworkPlaying = false
    @Published private(set) var loading = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var seekPeaks: [CGFloat] = []
    @Published private(set) var adaptiveAccent: Color?
    @Published private(set) var error: String?
    @Published private(set) var sleepMinutes = 0
    let clock = OfflinePlaybackClock()
    @Published private(set) var archiveRecording: ArchiveRecording?
    @Published private(set) var archiveSong: SavedTrack?
    private let archivePlayback = InternetArchivePlayback()
    private var cloud: CloudPlayerSession?
    private let prefetch = CloudPrefetcher()
    @Published private(set) var cloudStatus: String?
    private var archiveLyrics: Task<Void, Never>?

    private weak var game: Game?
    private let playback = GamePlayback()
    private let listening = SpectrumListener()

    private func recordStart() {
        guard let song = track else { return }
        if let cover = song.smartWaveCover { WeeklyArtwork.retain(cover, for: song.id) }
        let source: String
        if archiveRecording != nil { source = "archive" }
        else if cloud != nil { source = "cloud" }
        else if isWavePick(song.id) { source = "smartShuffle" }
        else { source = "library" }
        listening.play(SpectrumMedia(song, duration: duration), source: source) { [weak self] in
            guard let self else { return 0 }
            if self.archiveRecording != nil || self.cloud != nil { return self.archivePlayback.time }
            return self.playback.player?.currentTime ?? self.clock.time
        }
    }
    private let nowPlaying = OfflineNowPlaying()
    private weak var waveSession: WaveSession?
    private var smartSession: WaveSession?
    private var smartItems: [UUID: SmartWaveItem] = [:]
    private var smartSeen = Set<String>()
    private var smartRanking: Task<Void, Never>?
    private var heartSaves = Set<UUID>()
    private var savedPicks: [UUID: UUID] = [:]
    var smartShuffle: Bool { queue.smartShuffle }
    func isTemporary(_ id: UUID) -> Bool { smartItems[id] != nil }
    func isWavePick(_ id: UUID) -> Bool { queue.isWavePick(id) || isTemporary(id) }

    func profileChanged() {
        endDiscovery()
        let temporary = Set(smartItems.keys)
        let replaceCurrent = queue.current.map { temporary.contains($0) } == true
        let wasPlaying = artworkPlaying
        queue = queue.bookmark(excluding: temporary)
        smartItems.removeAll()
        savedPicks.removeAll()
        smartSeen.removeAll()
        if replaceCurrent {
            listening.finish(.stop)
            if let local = queue.current ?? queue.order.first { select(local, source: queue.order, autoplay: wasPlaying) }
            else { stop() }
        } else { rebuildMix() }
    }

    private func endDiscovery() {
        smartSession?.onExit()
        smartSession = nil
        smartRanking?.cancel()
        smartRanking = nil
    }

    func rebuildMix() {
        endDiscovery()
        trimDiscoveries()
        guard smartShuffle, let game, queue.current != nil, waveSession == nil else { return }
        let owner = game.accountOwner
        let profile = WaveHistory.storageKey(owner: owner)
        let snapshot = queue, library = game.library
        smartRanking = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                SmartShuffleRanking.rank(library: library, queue: snapshot, profile: profile)
            }
            let ranked = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled, self.smartShuffle, self.game?.accountOwner == owner else { return }
            let valid = Set(self.queue.order)
            let staged = self.queue.waveSlots.filter { self.isTemporary($0) }
            self.queue.arrangeWave(staged + ranked.filter { valid.contains($0) })
            self.trimDiscoveries()
            self.remember()
            self.requestDiscovery()
        }
    }

    private func requestDiscovery() {
        guard smartShuffle, foreground, playing, waveSession == nil, archiveRecording == nil,
              WaveTelegram.isAutomaticEnabled, let game, !queue.upcoming.isEmpty,
              !queue.upcoming.contains(where: isTemporary) else { return }
        if let smartSession { smartSession.requestSmartItem(); return }
        let session = WaveSession()
        smartSession = session
        session.startSmartBuffer(game: game) { [weak self] item in
            guard let self, self.smartShuffle, self.waveSession == nil, self.foreground,
                  WaveTelegram.isAutomaticEnabled, !self.queue.upcoming.isEmpty else { return false }
            let key = WaveRanking.identity(title: item.track.displayTitle, artist: item.track.artist)
            guard !self.smartSeen.contains(key), !self.smartSeen.contains(item.track.fingerprint) else { return false }
            var next = self.queue
            next.arrangeWave([item.id] + next.waveSlots)
            guard next.upcoming.contains(item.id) else { return false }
            self.smartSeen.formUnion([key, item.track.fingerprint])
            self.smartItems[item.id] = item
            self.queue = next
            self.remember()
            return true
        }
    }

    private func trimDiscoveries() {
        guard !smartItems.isEmpty else { return }
        let keep = Set(queue.upcoming).union(queue.history.suffix(4)).union([queue.current].compactMap { $0 })
        let expired = Set(smartItems.keys).subtracting(keep)
        guard !expired.isEmpty else { return }
        for id in expired { smartItems[id] = nil; savedPicks[id] = nil }
        queue.reconcile(queue.order, temporary: Set(smartItems.keys))
    }

    func toggleFavorite(_ song: SavedTrack) {
        guard let game else { return }
        guard let pick = smartItems[song.id] else { game.toggleFavorite(song); return }
        if let saved = savedPicks[song.id], let row = track(saved) { game.toggleFavorite(row); return }
        guard heartSaves.insert(song.id).inserted else { return }
        let owner = game.accountOwner
        Task { [weak self] in
            defer { self?.heartSaves.remove(song.id) }
            do {
                let data = await Task.detached { pick.cover.flatMap { try? Data(contentsOf: $0) } }.value
                guard game.accountOwner == owner else { return }
                let id = try await game.importExternalAudio(pick.audio, title: song.displayTitle,
                    artist: song.artist, fallbackCover: data, sourceName: "Telegram")
                guard game.accountOwner == owner else { return }
                self?.savedPicks[song.id] = id
                game.setFavorite(id, value: true)
                self?.objectWillChange.send()
            } catch { self?.error = "Like saved. Tap again to retry download" }
        }
    }

    func setWaveSession(_ session: WaveSession?) {
        guard waveSession !== session else { return }
        if session != nil {
            endDiscovery()
            pause()
            if ownsAudioSession {
                ownsAudioSession = false
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        waveSession?.onPlaybackChanged = nil
        waveSession = session
        if session == nil && smartShuffle { rebuildMix() }
        if let session {
            nowPlaying.activate(player: self)
            session.setForeground(foreground)
            session.onPlaybackChanged = { [weak self] in self?.publishNowPlaying() }
        }
        publishNowPlaying()
    }

    func remotePlay() {
        guard let waveSession else { resume(); return }
        waveSession.play()
    }

    func remotePause() {
        guard let waveSession else { pause(); return }
        waveSession.pause()
    }

    func remoteToggle() {
        if let waveSession { waveSession.togglePlayback() } else { toggle() }
    }

    func remoteSkip(_ direction: Int) {
        guard let waveSession else { skip(direction); return }
        if direction > 0 { waveSession.next() } else { waveSession.previous() }
    }

    func remoteSeek(_ value: Double) {
        if let waveSession { waveSession.seek(value) } else { seek(value) }
    }

    private var foreground = true
    private var ownsAudioSession = false
    private var loadTask: Task<Void, Never>?
    private var accentTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var request = UUID()
    private var pendingAutoplay = false
    private var timer: Timer?
    private var sleepTask: Task<Void, Never>?
    private static let orderKey = "MT.offlinePlayer.order"

    var track: SavedTrack? { archiveSong ?? track(queue.current) }
    func track(_ id: UUID?) -> SavedTrack? {
        guard let id = id else { return nil }
        if var item = smartItems[id]?.track {
            if let saved = savedPicks[id] { item.favorite = game?.library.first { $0.id == saved }?.favorite }
            return item
        }
        return game?.library.first { $0.id == id }
    }

    private func localAudio(_ id: UUID) -> URL? { smartItems[id]?.audio ?? game?.audioURL(for: id) }

    func attach(_ game: Game) {
        self.game = game
        if queue.order.isEmpty {
            let bookmark = CloudPlaybackHistory.shared.value
            if let current = bookmark.queue.current, game.library.contains(where:{ $0.id == current }) {
                queue = bookmark.queue
                reconcile()
                if smartShuffle { rebuildMix() }
                load(current,autoplay:false)
                clock.time = bookmark.position
                return
            }
            let saved = (UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []).compactMap { UUID(uuidString: $0) }
            queue.reconcile(saved)
        }
        reconcile()
        if queue.current == nil, let id = game.selectedTrackID ?? queue.order.first {
            select(id, source: queue.order, autoplay: false)
        }
    }

    func restoreQueue() {
        if playing { return }
        queue = CloudPlaybackHistory.shared.value.queue
        reconcile()
        rebuildMix()
        if let id = queue.current {
            load(id,autoplay:false)
            clock.time = CloudPlaybackHistory.shared.value.position
        }
    }

    func reconcile() {
        let old = queue.current
        queue.reconcile(game?.library.map(\.id) ?? [], temporary: Set(smartItems.keys))
        if old != nil && queue.current == nil { stop() }
    }

    func reorder(_ ids: [UUID]) {
        queue.setOrder(ids)
        UserDefaults.standard.set(queue.order.map(\.uuidString), forKey: Self.orderKey)
        remember()
    }
    func moveUpcoming(_ id: UUID, before target: UUID) { queue.moveUpcoming(id, before: target); remember() }
    func enqueue(_ id: UUID) { queue.append(id); remember() }
    func playNext(_ id: UUID) { queue.playNext(id); remember() }
    func removeUpcoming(_ id: UUID) { queue.remove(id); trimDiscoveries(); remember() }
    func cycleShuffle() {
        queue.cycleShuffle()
        rebuildMix()
        remember()
    }
    func shuffleUpcoming() { queue.shuffleUpcoming(); remember() }
    func cycleRepeat() { queue.repeatMode = OfflineQueue.RepeatMode(rawValue: (queue.repeatMode.rawValue + 1) % 3) ?? .off; remember() }

    func select(_ id: UUID, source: [UUID]? = nil, autoplay: Bool = true) {
        guard track(id) != nil else { return }
        if archiveRecording != nil || queue.current != id { listening.finish(.selection) }
        leaveArchive()
        if queue.current == id && source == nil && playback.player != nil {
            if autoplay { resume() }
            return
        }
        queue.select(id, from: source)
        if source != nil {
            smartSeen.removeAll()
            rebuildMix()
        }
        load(id, autoplay: autoplay)
    }

    func skip(_ direction: Int, automatic: Bool = false) {
        if archiveRecording != nil {
            if !automatic, let id = queue.current {
                listening.finish(direction > 0 ? .next : .previous)
                let play = artworkPlaying
                leaveArchive()
                load(id, autoplay: play)
            }
            return
        }
        if automatic { listening.finish(.natural, position: duration > 0 ? duration : nil) }
        let wasPlaying = playing || pendingAutoplay || automatic
        let old = queue.current
        let newCycle = direction > 0 && queue.upcoming.isEmpty
        guard let id = direction > 0 ? queue.advance(automatic: automatic) : queue.previous() else {
            if automatic { pause() }
            return
        }
        if !automatic { listening.finish(direction > 0 ? .next : .previous) }
        if newCycle && smartShuffle && old != id { rebuildMix() }
        trimDiscoveries()
        if old == id, playback.player != nil {
            seek(0)
            if wasPlaying { resume() }
        } else { load(id, autoplay: wasPlaying) }
    }

    private func remember(played: Bool = false, force: Bool = true) {
        guard archiveRecording == nil else { return }
        let temporary = Set(smartItems.keys)
        let transient = queue.current.map { temporary.contains($0) } ?? false
        CloudPlaybackHistory.shared.save(queue.bookmark(excluding: temporary),
            time: transient ? 0 : clock.time, played: played && !transient, force: force)
    }

    private func prefetchNext() {
        let next = track(queue.nextPreview)?.cloud
        prefetch.schedule(next,account:next.flatMap { CloudAccountManager.shared.account($0.account) })
    }

    private func load(_ id: UUID, autoplay: Bool, continuing: AVAudioPlayer? = nil) {
        listening.finish(.stop)
        cancelLoad()
        playback.player?.stop()
        playback.player = nil
        stopClock()
        artworkPlaying = autoplay
        playing = false; error = nil; seekPeaks = []
        clock.time = continuing?.currentTime ?? 0
        if let item = track(id), let remote = item.cloud {
            duration = max(0,item.duration)
            loading = false
            nowPlaying.deactivate()
            let cover = SongLibrary.displayCoverURL(item)
            loadAccent { ThemeStyle.coverPalette(cover).accent }
            // Browsing, queue restoration and a paused selection incur no network traffic.
            guard autoplay else { return }
            loading = true
            pendingAutoplay = true
            let token = request
            let account = CloudAccountManager.shared.account(remote.account)
            let session = CloudPlayerSession(item,account:account) { [weak self] event in
                guard let self, self.request == token else { return }
                self.handleCloud(event,song:item,token:token)
            }
            cloud = session
            session.start()
            return
        }
        guard let track = track(id), let url = localAudio(id) else {
            duration = 0; loading = false; artworkPlaying = false; error = "Offline audio unavailable"; nowPlaying.deactivate(); return
        }
        duration = max(0, track.duration)
        publishNowPlaying()
        loading = true
        pendingAutoplay = autoplay
        let token = request
        // Decode/prepare outside the main thread. A superseded result never
        // installs a player or overwrites the new track's state.
        if let continuing {
            install(continuing, id: id, token: token, continuing: true)
        } else {
            loadTask = Task { [weak self] in
                let worker = Task.detached(priority: .userInitiated) { () -> AVAudioPlayer? in
                    guard !Task.isCancelled, let audio = try? AVAudioPlayer(contentsOf: url),
                          !Task.isCancelled, audio.prepareToPlay() else { return nil }
                    return Task.isCancelled ? nil : audio
                }
                let prepared = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                guard let self = self, !Task.isCancelled, self.request == token else { return }
                self.install(prepared, id: id, token: token, continuing: false)
            }
        }
        let cover = SongLibrary.displayCoverURL(track)
        loadAccent {
            return ThemeStyle.coverPalette(cover).accent
        }
        let key = track.fingerprint
        analysisTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { () -> [CGFloat]? in
                guard !Task.isCancelled else { return nil }
                let waveform = (try? AudioWaveform.samples(url, key: key, envelope: .rms)) ?? []
                guard !Task.isCancelled else { return nil }
                return OfflineSeekGeometry.downsample(waveform)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self = self, !Task.isCancelled, self.request == token, let result = result else { return }
            self.seekPeaks = result
        }
    }

    private func install(_ audio: AVAudioPlayer?, id: UUID, token: UUID, continuing: Bool) {
        loading = false
        let shouldPlay = pendingAutoplay
        pendingAutoplay = false
        guard let audio else { artworkPlaying = false; error = "Offline playback failed"; nowPlaying.deactivate(); return }
        loadedID = id
        playback.player = audio
        duration = max(0, audio.duration)
        playback.didFinish = { [weak self] success in
            Task { @MainActor in
                guard let self, self.request == token, self.playing else { return }
                if success {
                    if let deck = self.deck, self.commitTransition(deck) { return }
                    self.skip(1, automatic: true)
                } else { self.listening.finish(.failure); self.pause(); self.error = "Offline playback failed" }
            }
        }
        if continuing {
            // The incoming deck is already audible. Never seek, reopen or
            // reactivate the audio session when promoting it.
            clock.time = audio.currentTime
            playing = true
            recordStart()
            remember(played: true)
            prefetchNext()
            publishNowPlaying()
            startClock()
            refreshDeck()
            requestDiscovery()
        } else {
            applySeek(clock.time, persist: false)
            if shouldPlay { resume() }
        }
    }

    private func handleCloud(_ event: CloudPlayerSession.Event, song: SavedTrack, token: UUID) {
        switch event {
        case .status(let status): cloudStatus = status
        case .failure(let message):
            let position = clock.time
            listening.finish(.failure)
            pause()
            clock.time = position
            remember()
            cloud?.close(); cloud = nil; cloudStatus = nil; archivePlayback.close()
            loading = false; error = message; nowPlaying.deactivate()
        case .metadata(var info):
            if let existing = track(song.id) {
                if existing.metadata?.lyrics?.isEmpty == false && info.metadata.lyrics?.isEmpty != false {
                    info.metadata.lyrics = existing.metadata?.lyrics
                }
                if existing.metadata?.artwork == true { info.metadata.artwork = true }
            }
            guard let updated = game?.updateCloudSong(song,info:info) else { return }
            listening.update(SpectrumMedia(updated, duration: duration > 0 ? duration : updated.duration))
            if let peaks = info.peaks { seekPeaks = peaks }
            let cover = SongLibrary.displayCoverURL(updated)
            loadAccent { ThemeStyle.coverPalette(cover).accent }
            publishNowPlaying()
        case .open(let asset):
            archivePlayback.open(asset) { [weak self] message in
                guard let self, self.request == token else { return }
                switch message {
                case .ready(let length):
                    self.loading = false
                    self.cloudStatus = nil
                    if let length { self.duration = length }
                    self.applySeek(self.clock.time, persist: false)
                    if self.pendingAutoplay { self.resume() }
                    self.pendingAutoplay = false
                case .ended:
                    if self.playing { self.skip(1,automatic:true) }
                case .failed:
                    let intent = self.pendingAutoplay || self.playing
                    self.listening.pause()
                    self.stopClock()
                    if self.cloud?.fallback() == true {
                        self.pendingAutoplay = intent
                        self.playing = false; self.loading = true
                    } else { self.handleCloud(.failure("Cloud unavailable"),song:song,token:token) }
                }
            }
        }
    }

    func openArchive(_ recording: ArchiveRecording) {
        guard recording.canStream, let source = recording.media else { return }
        listening.finish(archiveRecording?.id == recording.id ? .stop : .selection)
        endDiscovery()
        cancelLoad()
        stopClock()
        playback.player?.stop()
        playback.player = nil
        leaveArchive()
        duration = recording.duration ?? 0
        seekPeaks = []
        clock.time = 0
        error = nil
        loading = true
        var item = SavedTrack(id: UUID(), title: recording.title, filename: recording.filename,
                              fingerprint: recording.id, duration: duration)
        item.metadata = TrackMetadata(title: recording.title, artist: recording.artist, album: recording.album)
        archiveSong = item
        archiveRecording = recording
        loadAccent { [id = item.id] in
            guard let data = await InternetArchiveTransfer.cover(recording.release), !Task.isCancelled else { return nil }
            await MainActor.run { WeeklyArtwork.retain(data, for: id) }
            return ThemeStyle.coverPalette(data: data).accent
        }
        archivePlayback.open(source) { [weak self] event in
            guard let self, self.archiveRecording?.id == recording.id else { return }
            self.handleArchive(event, recording: recording)
        }
        startArchiveAudio()
    }

    private func startArchiveAudio() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            ownsAudioSession = true
            archivePlayback.play(volume: Float(min(1, max(0, GamePreferences.volume))))
            playing = true; artworkPlaying = true; error = nil
            recordStart()
            nowPlaying.activate(player: self)
            publishNowPlaying()
            startClock()
        } catch {
            loading = false; playing = false; artworkPlaying = false
            self.error = "Offline playback failed"
        }
    }

    private func handleArchive(_ event: InternetArchivePlayback.Event, recording: ArchiveRecording) {
        switch event {
        case .ready(let realDuration):
            loading = false
            if let realDuration { duration = realDuration }
            if let archiveSong { listening.update(SpectrumMedia(archiveSong, duration: duration)) }
            let length = duration
            publishNowPlaying()
            archiveLyrics?.cancel()
            archiveLyrics = Task { [weak self] in
                let lrc = await InternetArchiveLyrics.shared.lookup(recording, audioDuration: length)
                guard let self, !Task.isCancelled, self.archiveRecording?.id == recording.id,
                      let lrc, var song = self.archiveSong else { return }
                song.userLyrics = lrc
                self.archiveSong = song
            }
        case .ended:
            listening.finish(.natural)
            pause()
            clock.time = duration
            publishNowPlaying()
        case .failed:
            listening.finish(.failure)
            pause()
            loading = false
            error = "Archive playback unavailable"
        }
    }

    func returnToLocal() {
        let resume = artworkPlaying
        listening.finish(.selection)
        leaveArchive()
        if let id = queue.current { load(id, autoplay: resume) }
        else { stop() }
    }

    private func leaveArchive() {
        guard archiveRecording != nil else { return }
        archiveLyrics?.cancel()
        archiveLyrics = nil
        archivePlayback.close()
        stopClock()
        archiveRecording = nil
        archiveSong = nil
        artworkPlaying = false
        playing = false
        loading = false
        duration = 0
        clock.time = 0
    }

    private func loadAccent(_ resolve: @escaping @Sendable () async -> Color?) {
        let token = request
        accentTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { await resolve() }
            let accent = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled, self.request == token else { return }
            self.adaptiveAccent = accent
        }
    }

    private func cancelLoad() {
        deck?.cancel()
        deck = nil
        loadedID = nil
        request = UUID()
        if cloud != nil {
            cloud?.close(); cloud = nil; cloudStatus = nil
            archivePlayback.close()
        }
        prefetch.cancel()
        pendingAutoplay = false
        loadTask?.cancel(); loadTask = nil
        analysisTask?.cancel(); analysisTask = nil
        accentTask?.cancel(); accentTask = nil
        adaptiveAccent = nil
    }
    func clearError() { error = nil }
    func toggle() { artworkPlaying ? pause() : resume() }
    func resume() {
        if let current = archiveRecording {
            if archivePlayback.hasFailed { openArchive(current); return }
            if duration > 0 && clock.time >= duration - 0.1 { archivePlayback.seek(0); clock.time = 0 }
            startArchiveAudio()
            return
        }
        if loading { pendingAutoplay = true; artworkPlaying = true; return }
        if let item = track, item.cloud != nil {
            if cloud == nil {
                let position = clock.time
                load(item.id,autoplay:true)
                clock.time = position
                return
            }
            if duration > 0 && clock.time >= duration - 0.1 { seek(0) }
            startArchiveAudio()
            if playing { remember(played:true); prefetchNext() }
            return
        }
        guard let audio = playback.player else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            ownsAudioSession = true
            if deck == nil { audio.volume = outputLevel }
            if audio.currentTime >= audio.duration { audio.currentTime = 0 }
            guard audio.play() else { artworkPlaying = false; error = "Offline playback failed"; return }
            recordStart()
            error = nil; playing = true; artworkPlaying = true
            if let deck { deck.resume() } else { refreshDeck() }
            requestDiscovery()
            remember(played:true); prefetchNext()
            nowPlaying.activate(player: self)
            publishNowPlaying()
            startClock()
        } catch { self.artworkPlaying = false; self.error = "Offline playback failed" }
    }
    func setVolume(_ value: Double) {
        waveSession?.setVolume(value)
        let volume = Float(max(0, min(1, value)))
        if let deck { deck.setVolume(volume) } else { playback.player?.volume = volume }
        archivePlayback.setVolume(volume)
    }

    func pause() {
        listening.pause()
        deck?.pause()
        artworkPlaying = false
        pendingAutoplay = false
        playback.player?.pause()
        if archiveRecording != nil || cloud != nil { archivePlayback.pause(); if !loading { clock.time = archivePlayback.time } }
        else if let audio = playback.player { clock.time = audio.currentTime }
        playing = false; stopClock()
        remember()
        publishNowPlaying()
    }
    func seek(_ value: Double) {
        applySeek(value, persist: true)
        refreshDeck()
    }

    // Applying a saved position after asynchronous preparation must not create
    // another playback edit for the next sync round.
    private func applySeek(_ value: Double, persist: Bool) {
        guard value.isFinite else { return }
        let time = max(0, min(duration, value))
        if persist { listening.seek(to: time) }
        if archiveRecording != nil || cloud != nil { archivePlayback.seek(time) } else { playback.player?.currentTime = time }
        clock.time = time
        if persist && !loading && !pendingAutoplay { remember() }
        publishNowPlaying()
    }
    func stop() {
        listening.finish(.stop)
        waveSession?.onExit(); setWaveSession(nil)
        endDiscovery()
        pause(); cancelLoad(); leaveArchive()
        playback.player?.stop(); playback.player = nil
        loading = false; duration = 0; clock.time = 0; seekPeaks = []
        setSleep(0)
        nowPlaying.deactivate()
        if ownsAudioSession {
            ownsAudioSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    /// Keep audio alive during locking/backgrounding. Only the UI clock sleeps.
    func setForeground(_ value: Bool) {
        listening.checkpoint()
        foreground = value
        smartSession?.setForeground(value)
        if value { requestDiscovery() }
        waveSession?.setForeground(value)
        if (archiveRecording != nil || cloud != nil) && !loading { clock.time = archivePlayback.time }
        else if let audio = playback.player { clock.time = audio.currentTime }
        if value && playing { startClock() } else { stopClock(); remember() }
        publishNowPlaying()
    }
    func refreshLockScreen() { publishNowPlaying() }

    func setLockScreenFavorite(_ value: Bool, trackID: UUID) {
        guard nowPlaying.active, OfflineLockScreenArtwork.favoriteEnabled,
              archiveRecording == nil, track?.id == trackID,
              let game = game, track(trackID) != nil else { return }
        // Feedback events carry the desired state, not a blind toggle.
        if let row = track(trackID), isTemporary(trackID) {
            if (row.favorite == true) != value { toggleFavorite(row) }
        } else { game.setFavorite(trackID, value: value) }
        publishNowPlaying()
    }

    private func publishNowPlaying() {
        if let waveSession {
            nowPlaying.updateWave(track: waveSession.current, duration: waveSession.duration, time: waveSession.elapsed, playing: waveSession.playing)
            return
        }
        nowPlaying.update(track: track, duration: duration, time: archiveRecording != nil || cloud != nil ? clock.time : (playback.player?.currentTime ?? clock.time), playing: playing, favoritable: archiveRecording == nil && track(queue.current) != nil)
    }
    func setSleep(_ minutes: Int) {
        sleepTask?.cancel(); sleepTask = nil; sleepMinutes = max(0, min(60, minutes))
        guard sleepMinutes > 0 else { return }
        let delay = UInt64(sleepMinutes) * 60_000_000_000
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.remotePause(); self?.sleepMinutes = 0
        }
    }
    private func startClock() {
        stopClock()
        guard foreground else { return }
        timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playing else { return }
                if self.archiveRecording != nil || self.cloud != nil { self.clock.time = self.archivePlayback.time }
                else if let audio = self.playback.player { self.clock.time = audio.currentTime }
                self.remember(force:false)
            }
        }
        if let timer = timer { RunLoop.main.add(timer, forMode: .common) }
    }
    private func stopClock() { timer?.invalidate(); timer = nil }
    deinit { timer?.invalidate(); loadTask?.cancel(); analysisTask?.cancel(); sleepTask?.cancel(); archiveLyrics?.cancel() }
}
