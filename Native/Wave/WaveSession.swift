import AVFoundation
import Combine
import Foundation
import Network

/// A Wave suggestion is playable while the queue holds it. Dropping the last
/// copy releases both staging files without importing them into the library.
struct SmartWaveItem: Identifiable {
    let track: SavedTrack
    var id: UUID { track.id }
    var audio: URL { file.url }
    var cover: URL? { artwork?.url }
    fileprivate let file: WaveTemporaryFile
    fileprivate let artwork: WaveTemporaryFile?
}

/// A radio queue separate from the user's saved OfflineQueue. Only this
/// session starts its transport while the host gives it playback focus.
@MainActor final class WaveSession: ObservableObject {
    @Published private(set) var mood: WaveMood = .any
    @Published private(set) var current: WaveCandidate?
    @Published private(set) var upcoming: [WaveCandidate] = []
    static let readyTarget = 3
    @Published private(set) var preparation: WaveTrackProgress?
    @Published private(set) var saving: [String: WaveTrackProgress] = [:]
    /// Only read app-owned local audio, never open a streamed URL to draw a waveform.
    var waveformFile: URL? {
#if SPECTRUM_VISUAL_CAPTURE
        if let fixtureWaveform { return fixtureWaveform }
#endif
        if let file = active?.file { return file.url }
        guard let song = current, let id = savedID(song) else { return nil }
        return game?.audioURL(for: id)
    }
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var status: String?
    @Published private(set) var searchProgress: Double?
    @Published private(set) var paletteMoods: [WaveMood] = []
    private var retainedEmptyStatus: String?
    @Published private(set) var isAnalyzingMusicTaste = false
    @Published private(set) var analyzedMusicTrackCount: Int?
    private var tasteAnalysisTask: Task<Void, Never>?
    private var cataloguePages: [String: Int] = [:]

    func analyzeMusicTaste() {
        guard entered, tasteAnalysisTask == nil, let game else { return }
        let epoch = profileEpoch
        let guest = profileKey == WaveHistory.key
        let ownTracks = Set(prefs.saved.values)
        // The global library can contain other accounts' downloads. Never
        // use their metadata or favorites to build a signed-in taste profile.
        let tracks = game.library
        isAnalyzingMusicTaste = true
        tasteAnalysisTask = Task { [weak self] in
            var labels: [WaveHistory.LibraryTrack] = []
            for (index, track) in tracks.enumerated() {
                if index.isMultiple(of: 256) {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                }
                guard guest || ownTracks.contains(track.id), track.unavailable != true else { continue }
                labels.append(.init(title: track.displayTitle, artist: track.artist,
                                    favorite: guest ? track.favorite == true : true,
                                    playCount: guest ? track.completions : 0))
            }
            let input = labels
            let worker = Task.detached(priority: .utility) { WaveHistory.LibraryAnalysis.scan(input) }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, self.profileEpoch == epoch, !Task.isCancelled else { return }
            self.tasteAnalysisTask = nil
            self.isAnalyzingMusicTaste = false
            guard let result else { return }
            self.prefs.libraryAnalysis = result
            self.prefs.write(storageKey: self.profileKey)
            self.analyzedMusicTrackCount = result.trackCount
            self.refreshPalette()
            // Don't interrupt the current track or lose downloaded audio.
            self.invalidateFill(clearBuffer: false)
            self.pool.removeAll()
            self.lastSearch = nil
            self.requestFill()
        }
    }

    private func cancelTasteAnalysis() {
        tasteAnalysisTask?.cancel()
        tasteAnalysisTask = nil
        isAnalyzingMusicTaste = false
    }

    private var musicBrainzEnabled: Bool { UserDefaults.standard.bool(forKey: MusicBrainzClient.enabledKey) }

    func cataloguePermissionChanged() {
        radio.forgetGraph()
        invalidateFill(clearBuffer: false)
        pool.removeAll()
        lastSearch = nil
        requestFill()
    }

    var canForceSearch: Bool {
#if SPECTRUM_VISUAL_CAPTURE
        if fixtureEmpty { return searchProgress == nil }
#endif
        return entered && foreground && allowBulk && WaveTelegram.isAutomaticEnabled
            && current == nil && buffer.isEmpty && fillTask == nil
    }

    /// The empty-state button owns a single real discovery. Don't evict active
    /// audio, bypass source opt-in, or race a canceled Telegram operation.
    func forceSearch() {
        guard canForceSearch, entered else { return }
        attempted.removeAll() // allow retrying a transient failed transfer
        lastSearch = nil
        needsItem = true
        requestFill()
    }

    /// Revocation cancels the active lookup before any later result can stage audio.
    func telegramPermissionChanged() {
        invalidateFill(clearBuffer: true)
        lastSearch = nil
        requestFill()
    }

    private func setStatus(_ text: String?) {
        guard text != status else { return }
        status = text
    }

    private func refreshPalette() {
        longTaste = prefs.taste()
        shortTaste = sessionTaste.taste()
        let next = longTaste?.paletteMoods ?? []
        if next != paletteMoods { paletteMoods = next }
    }
    @Published private(set) var liked = false
    var onPlaybackChanged: (() -> Void)?

    private struct Prepared {
        let song: WaveCandidate
        let asset: AVURLAsset
        let file: WaveTemporaryFile?
        let digest: String?
        let measuredDuration: Double
        var source: WavePersonalization.Source = .telegram
        var reason = "Wave discovery reason"
        var quality = 0.0
        var exploration: WaveExploration.Exposure? = nil
        var cover: WaveTemporaryFile? = nil
    }

    private enum Failure: Error { case unavailable, storage }
    private static let bufferLimit: Int64 = 100 * 1024 * 1024
    private static let spareSpace: Int64 = 32 * 1024 * 1024
    private let audio = InternetArchivePlayback()
    private let listening = SpectrumListener()
    private var radio = WavePersonalization()
    private var sources: [String: WavePersonalization.Source] = [:]
    private var reasons: [String: String] = [:]
    @Published private(set) var gameMix = false
    @Published private(set) var explanation = "Wave discovery reason"

    func setGameMix(_ enabled: Bool) {
        guard enabled != gameMix else { return }
        if active != nil { finishBehavior(.contextChange); settleExploration() }
        gameMix = enabled
        radio.gaming = enabled
        radio.resetSession()
        radio.forgetGraph()
        sessionTaste.reset()
        recentTracks.removeAll()
        refreshPalette()
        if let item = active { beginBehavior(item.song) }
        invalidateFill(clearBuffer: true)
        lastSearch = nil
        requestFill()
    }

    func guide(_ choice: WavePersonalization.Choice) {
        guard let song = active?.song else { return }
        radio.feedback(choice, for: song, audio: audioFeatures[key(song)])
        if choice == .sound {
            let id = key(song)
            likedAudioKeys = Array((likedAudioKeys.filter { $0 != id } + [id]).suffix(8))
        }
        radio.save(profileKey)
        reorderReady()
        rerankPool()
        if choice == .later || choice == .tired {
            explicitFeedback = true
            // Temporary feedback is not a permanent skip or an exploration failure.
            advance(reason: .userChange, action: choice == .later ? .later : .tired)
        }
    }

    private func reorderReady() {
        guard buffer.count > 1 else { return }
        var audio: [String: WaveAudioFeatures] = [:]
        var origins: [String: WavePersonalization.Source] = [:]
        var quality: [String: Double] = [:]
        for item in buffer {
            audio[item.song.id] = audioFeatures[key(item.song)]
            origins[item.song.id] = item.source
            quality[item.song.id] = item.quality - 0.12 * (audio[item.song.id]?.silence ?? 0)
        }
        let order = radio.plan(buffer.map(\.song), sources: origins, features: audio,
                               previous: active.flatMap { audioFeatures[key($0.song)] },
                               quality: quality, avoiding: active?.song.artist ?? prior?.song.artist)
        buffer = order.map { buffer[$0] }
        publishBuffer()
    }

    private func rerankPool() {
        guard !pool.isEmpty else { return }
        pool = WaveRanking.rank(pool, mood: mood, known: [], blocked: prefs.blocked,
                                preferredArtists: rankArtists, preferredGenres: rankGenres,
                                limit: 28, taste: longTaste, context: rankingContext(for: pool))
    }

#if DEBUG
    func replayReport() async -> String {
        let copy = radio
        let stats = await Task.detached(priority: .utility) { copy.replay() }.value
        return "Next artist · top 5 hits \(stats.hits) / \(stats.predictions) predictions · \(stats.eligible) possible"
    }

    func diagnostics(skips: Int) -> String {
        let songs = buffer.map(\.song) + pool
        var origins = sources
        for item in buffer { origins[item.song.id] = item.source }
        return "Offered → attempted → ready · last 256 outcomes (*completion signal)\n" + radio.report +
            "\n\nPool \(pool.count) · ready \(buffer.count) · streak \(radio.streak)\n" +
            "Simulated skips \(skips) · score adjustments\n" + radio.simulate(songs, sources: origins, skips: skips)
    }
#endif


    private var prefs = WaveHistory.load()
    private var profileKey = WaveHistory.key
    private var profileEpoch = UUID()
    private weak var game: Game?
    private var buffer: [Prepared] = []
    private var active: Prepared?
    private var prior: Prepared?
    private var pool: [WaveCandidate] = []
    private var handled = Set<String>()
    private var attempted = Set<String>()
    private var fillTask: Task<Void, Never>?
    private var fillRevision = UUID()
    private var smartReceiver: ((SmartWaveItem) -> Bool)?
    private var smartDemand: UUID?
    // Files can outlive a session, e.g. switching modes during a song. Count
    // them against the same budget as the radio without keeping them alive.
    private static let smartFiles = NSHashTable<WaveTemporaryFile>(
        options: [.weakMemory, .objectPointerPersonality])
    private var playbackRevision = UUID()
    private var clock: AnyCancellable?
    private var monitor: NWPathMonitor?
    private var interruptions: AnyCancellable?
    private var wantPlayback = false
    private var needsItem = false
    private var entered = false
    private var foreground = true
    private var reachable = false
    private var allowBulk = false
    private var ownsAudioSession = false
    private var saveJobs: [String: Task<Void, Never>] = [:]
    private var savePins: [String: Prepared] = [:]
    private var importing = Set<String>()
    private var lastSearch: Date?
    private var evidence = WavePlaybackEvidence()
    private var behaviorID = UUID()
    private var explicitFeedback = false
    private var recordedExposure = false
    private var settleAfterSeek: TimeInterval = 0
    private var sessionTaste = WaveTasteVector.Session()
    private var longTaste: WaveTasteVector?
    private var shortTaste: WaveTasteVector?
    private var recentTracks: [WaveRanking.RecentTrack] = []
    private var rankArtists: [String] = []
    private var rankGenres: [String] = []
    private var rankFactors: WaveRanking.Factors?
    private static let legacyAdaptationKey = "MT.wave.ranking.adaptation.v2"
    private var adaptationKey: String {
        profileKey == WaveHistory.key ? Self.legacyAdaptationKey : profileKey + ".ranking.v2"
    }
    private var rankingAdaptation = WaveSession.loadAdaptation(WaveSession.legacyAdaptationKey)

    private static func loadAdaptation(_ key: String) -> WaveRanking.Adaptation {
        guard let data = UserDefaults.standard.data(forKey: key), data.count <= 16_384,
              let state = try? JSONDecoder().decode(WaveRanking.Adaptation.self, from: data) else { return .init() }
        return state
    }

    private var audioFeatureTask: Task<Void, Never>?
    private var pendingAudioFeatures: [String: Task<Void, Never>] = [:]
    private var audioFeatures: [String: WaveAudioFeatures] = [:]
    private var audioFeatureKeys: [String] = []
    private var likedAudioKeys: [String] = []
    private var explorationBudget = WaveExploration.Budget()
    private var activeExposure: WaveExploration.Exposure?
    private var settledExploration = Set<String>()
    private var familiarArtistKeys = Set<String>()
    private var adjacentGenreKeys = Set<String>()
    private var adjacentArtistKeys = Set<String>()

    func configure(game: Game) {
        let next = WaveHistory.storageKey(owner: game.accountOwner)
        guard next != profileKey else { self.game = game; return }
        let resumeRadio = entered && smartReceiver == nil
        if entered { onExit() } // Finish the old exposure using the old namespace.
        profileEpoch = UUID()
        for job in saveJobs.values { job.cancel() }
        saveJobs.removeAll(); savePins.removeAll(); importing.removeAll(); saving.removeAll()
        profileKey = next
        radio.load(next)
        gameMix = false
        audioFeatures.removeAll()
        audioFeatureKeys.removeAll()
        prefs = WaveHistory.load(storageKey: profileKey)
        rankingAdaptation = Self.loadAdaptation(adaptationKey)
        sessionTaste.reset(); recentTracks.removeAll(); likedAudioKeys.removeAll()
        rankArtists.removeAll(); rankGenres.removeAll()
        familiarArtistKeys.removeAll(); adjacentGenreKeys.removeAll(); adjacentArtistKeys.removeAll()
        cataloguePages.removeAll()
        analyzedMusicTrackCount = prefs.libraryAnalysis?.trackCount
        retainedEmptyStatus = nil
        setStatus(nil)
        self.game = game
        if resumeRadio { onEnter() } else { refreshPalette() }
    }

#if SPECTRUM_VISUAL_CAPTURE
    private var fixtureWaveform: URL?
    private var fixtureEmpty = false
    func loadDiscoveryVisualFixture(showSearch: Bool) {
        onExit()
        fixtureEmpty = true
        mood = .any
        let text = L10n.text("No new playable tracks")
        retainedEmptyStatus = text
        setStatus(text)
        let work = WaveSearchWork(sourceCount: 1)
        searchProgress = showSearch ? work.fraction(completedSources: 1) : nil
        onPlaybackChanged?()
    }
    func loadVisualFixture(_ track: WaveCandidate, mood: WaveMood, showLoading: Bool = false) {
        onExit()
        fixtureWaveform = Bundle.main.url(forResource: "fixture-0", withExtension: "wav")
        self.mood = mood
        current = track
        duration = track.duration
        elapsed = track.duration * 0.22
        if showLoading {
            upcoming = ["Orbit", "Afterglow"].enumerated().map { index, title in
                WaveCandidate(id: "fixture-ready-" + String(index), title: title, artist: track.artist,
                              mood: mood, artwork: track.artwork, duration: 45, backend: track.backend, canSave: false)
            }
            preparation = WaveTrackProgress(trackID: "fixture-next", title: "Daybreak", stage: .download,
                                            fraction: WaveTrackProgress.byteFraction(received: 384, total: 1024))
        }
        onPlaybackChanged?()
    }
#endif

    /// Dedicated, demand-driven discovery for OfflinePlayback. It is the only
    /// transport in this mode. Our profile snapshot is read-only so an older
    /// discovery session cannot overwrite a like or dislike from Wave.
    func startSmartBuffer(game: Game, receive: @escaping (SmartWaveItem) -> Bool) {
        guard !entered else { return }
        configure(game: game)
        prefs = WaveHistory.load(storageKey: profileKey)
        smartReceiver = receive
        smartDemand = UUID()
        onEnter()
    }

    func requestSmartItem() {
        guard entered, smartReceiver != nil else { return }
        if smartDemand == nil { smartDemand = UUID() }
        requestFill()
    }

    private var discoveryAllowed: Bool {
        guard smartReceiver != nil else { return true }
        guard let game else { return false }
        return smartDemand != nil && profileKey == WaveHistory.storageKey(owner: game.accountOwner)
    }

    private func offerSmartItem(_ item: Prepared, to receive: (SmartWaveItem) -> Bool) {
        guard let file = item.file, let digest = item.digest else { return }
        let song = item.song
        var track = SavedTrack(id: UUID(), title: song.title, filename: file.url.lastPathComponent,
                               fingerprint: digest, duration: item.measuredDuration)
        track.metadata = TrackMetadata(title: song.title, artist: song.artist, album: song.album,
                                       artwork: item.cover != nil)
        track.sourceName = "Telegram"
        track.smartWaveCover = item.cover?.url
        smartDemand = nil
        guard receive(SmartWaveItem(track: track, file: file, artwork: item.cover)) else { return }
        Self.smartFiles.add(file)
        if let cover = item.cover { Self.smartFiles.add(cover) }
        handled.formUnion(identities(song))
        handled.insert("digest:" + digest)
    }

    func onEnter() {
        guard !entered else { return }
        entered = true
        radio.load(profileKey)
        radio.gaming = gameMix
        analyzedMusicTrackCount = prefs.libraryAnalysis?.trackCount
        sessionTaste.reset()
        recentTracks.removeAll()
        refreshPalette()
        foreground = true
        needsItem = smartReceiver == nil
        loading = needsItem
        if needsItem { setStatus(retainedEmptyStatus ?? L10n.text("Looking for new tracks")) }
        let network = NWPathMonitor()
        monitor = network
        network.pathUpdateHandler = { [weak self, weak network] path in
            let online = path.status == .satisfied
            let bulk = WaveCatalog.permitsNetwork(online: online, constrained: path.isConstrained,
                                                  expensive: path.isExpensive, cellular: path.usesInterfaceType(.cellular))
            Task { @MainActor in
                guard let self, let network, self.entered, self.monitor === network else { return }
                let recovered = (online && !self.reachable) || (bulk && !self.allowBulk)
                let reduced = !online || (!bulk && self.allowBulk)
                self.reachable = online
                self.allowBulk = bulk
                if reduced { self.invalidateFill(clearBuffer: false) }
                if recovered { self.lastSearch = nil }
                self.requestFill()
            }
        }
        network.start(queue: DispatchQueue(label: "MagicTiles.wave.network"))
        guard smartReceiver == nil else { return }
        interruptions = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] notice in
                guard notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                        == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.pause() }
            }
        startClock()
    }

    func onExit() {
        guard entered else {
#if SPECTRUM_VISUAL_CAPTURE
            fixtureWaveform = nil
            fixtureEmpty = false
            searchProgress = nil
            preparation = nil
            upcoming = []
            current = nil
            duration = 0
            elapsed = 0
#endif
            return
        }
        entered = false
        if smartReceiver == nil { radio.save(profileKey) }
        cancelTasteAnalysis()
        invalidateFill(clearBuffer: true)
        monitor?.cancel()
        monitor = nil
        interruptions = nil
        clock = nil
        reachable = false
        allowBulk = false
        wantPlayback = false
        needsItem = false
        if smartReceiver == nil { releaseActive(keepAsPrevious: false, reason: .contextChange) }
        smartReceiver = nil
        smartDemand = nil
        sessionTaste.reset()
        shortTaste = nil
        recentTracks.removeAll()
        prior = nil
        handled.removeAll()
        settledExploration.removeAll()
        explorationBudget = .init()
        lastSearch = nil
        loading = false
        setStatus(retainedEmptyStatus)
        if ownsAudioSession {
            ownsAudioSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        onPlaybackChanged?()
    }

    func setForeground(_ value: Bool) {
        listening.checkpoint()
        foreground = value
        if value {
            startClock()
            requestFill()
        } else {
            samplePlayback()
            clock = nil
            invalidateFill(clearBuffer: false)
        }
    }

    func setMood(_ value: WaveMood) {
        guard value != mood else { return }
        if !wantPlayback, elapsed == 0 {
            releaseActive(keepAsPrevious: false, reason: .contextChange)
        } else if active != nil {
            finishBehavior(.contextChange)
            settleExploration()
        }
        mood = value
        radio.resetSession()
        sessionTaste.reset()
        recentTracks.removeAll()
        refreshPalette()
        if let item = active { beginBehavior(item.song) }
        invalidateFill(clearBuffer: true)
        prior = nil
        lastSearch = nil
        needsItem = active == nil
        if active != nil { setStatus(nil) }
        requestFill()
    }

    func togglePlayback() {
        guard entered else { return }
        if wantPlayback { pause() } else { play() }
    }

    func play() {
        guard entered, !wantPlayback else { return }
        wantPlayback = true
        if active != nil {
            if audio.hasFailed { advance(reason: .unavailable) }
            else { resumeIfReady() }
        } else {
            needsItem = true
            lastSearch = nil
            takeNext()
        }
        requestFill()
    }

    func pause() {
        listening.pause()
        samplePlayback()
        wantPlayback = false
        playing = false
        audio.pause()
        evidence.breakContinuity()
        if !foreground { invalidateFill(clearBuffer: false) }
        onPlaybackChanged?()
    }

    func setVolume(_ value: Double) {
        audio.setVolume(Float(max(0, min(1, value))))
    }

    func next() { advance(reason: .userSkip) }

    private func advance(reason: WavePlaybackEvidence.End, action: SpectrumAction? = nil) {
        guard entered else { return }
        releaseActive(keepAsPrevious: reason != .unavailable, reason: reason, action: action)
        needsItem = true
        takeNext()
        requestFill()
    }

    /// Play a selected ready item next without losing any of the other suggestions.
    func selectUpcoming(_ id: String) {
        guard entered, let index = buffer.firstIndex(where: { $0.song.id == id }),
              !isBlocked(buffer[index].song), reachable || buffer[index].file != nil else { return }
        let item = buffer.remove(at: index)
        releaseActive(keepAsPrevious: true, reason: .userSkip, action: .selection)
        publishBuffer()
        // Selecting a concrete queue row or cover is an explicit Play action.
        wantPlayback = true
        open(item)
        radio.manual = true
        requestFill()
    }

    func previous() {
        guard entered else { return }
        if elapsed > 3, let item = active {
            finishBehavior(.userChange)
            settleExploration()
            beginBehavior(item.song)
            seek(0)
            return
        }
        if let prior, !isBlocked(prior.song), reachable || prior.file != nil {
            self.prior = nil
            if let old = active, !isBlocked(old.song) { buffer.insert(old, at: 0) }
            releaseActive(keepAsPrevious: false, reason: .userChange)
            if buffer.count > Self.readyTarget { buffer.removeLast(buffer.count - Self.readyTarget) }
            publishBuffer()
            open(prior)
            radio.manual = true
        } else { seek(0) }
        requestFill()
    }

    func seek(_ seconds: Double) {
        guard active != nil, seconds.isFinite, duration > 0 else { return }
        listening.seek(to: max(0, min(seconds, duration)))
        if elapsed - seconds >= 5 { radio.rewound = true }
        evidence.markSeek()
        settleAfterSeek = ProcessInfo.processInfo.systemUptime + 0.6
        elapsed = max(0, min(seconds, duration))
        audio.seek(elapsed)
        onPlaybackChanged?()
    }

    private func startClock() {
        guard entered, foreground, smartReceiver == nil, clock == nil else { return }
        clock = Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.entered, self.foreground, self.playing else { return }
                    self.samplePlayback()
                    self.elapsed = self.audio.time
                }
            }
    }

    private func resumeIfReady() {
        guard entered, active != nil, wantPlayback, !loading else { return }
        do {
            if !ownsAudioSession {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try AVAudioSession.sharedInstance().setActive(true)
                ownsAudioSession = true
            }
            audio.play(volume: Float(min(1, max(0, GamePreferences.volume))))
            playing = true
            if let item = active {
                let song = item.song
                let media = SpectrumMedia(trackID: savedID(song) ?? playbackRevision,
                    fingerprint: item.digest ?? "wave:" + key(song), title: song.title,
                    artist: song.artist, album: song.album ?? "", duration: duration,
                    year: song.releaseYear.map { String($0) } ?? "", genre: song.genre ?? "",
                    origin: "Wave", hasArtwork: item.cover != nil || song.artwork != nil)
                if let cover = item.cover { WeeklyArtwork.retain(cover.url, for: media.trackID) }
                listening.play(media, source: "wave") { [weak self] in self?.audio.time ?? 0 }
            }
            samplePlayback()
            onPlaybackChanged?()
        } catch {
            wantPlayback = false
            playing = false
            status = L10n.text("Unable to start audio")
            onPlaybackChanged?()
        }
    }

    private func open(_ item: Prepared) {
        active = item
        explanation = item.reason
        activeExposure = settledExploration.contains(key(item.song)) ? nil : item.exploration
        needsItem = false
        current = item.song
        liked = identities(item.song).contains { prefs.liked.contains($0) }
        retainedEmptyStatus = nil
        setStatus(nil)
        loading = true
        elapsed = 0
        duration = item.song.duration.isFinite ? max(0, item.song.duration) : 0
        beginBehavior(item.song)
        handled.formUnion(identities(item.song))
        let revision = UUID()
        playbackRevision = revision
        loadAudioFeatures(for: item)
        audio.open(item.asset) { [weak self] event in
            guard let self, self.entered, self.playbackRevision == revision else { return }
            switch event {
            case .ready(let duration):
                if let duration { self.duration = duration }
                self.loading = false
                self.resumeIfReady()
                self.onPlaybackChanged?()
            case .ended:
                self.advance(reason: .natural)
            case .failed:
                self.releaseActive(keepAsPrevious: false, reason: .unavailable)
                self.status = L10n.text("Track unavailable")
                self.needsItem = true
                self.takeNext()
                self.requestFill()
            }
        }
        onPlaybackChanged?()
    }

    private func releaseActive(keepAsPrevious: Bool, reason: WavePlaybackEvidence.End,
                               action: SpectrumAction? = nil) {
        switch reason {
        case .natural: listening.finish(.natural)
        case .userSkip: listening.finish(action ?? .next)
        case .userChange: listening.finish(action ?? (keepAsPrevious ? .selection : .previous))
        case .contextChange: listening.finish(.stop)
        case .unavailable: listening.finish(.failure)
        }
        finishBehavior(reason)
        settleExploration(allowQualifiedPlayback: reason != .unavailable)
        audioFeatureTask?.cancel()
        audioFeatureTask = nil
        playbackRevision = UUID()
        audio.close()
        if keepAsPrevious, let active, !isBlocked(active.song) { prior = active }
        active = nil
        current = nil
        liked = false
        elapsed = 0
        duration = 0
        playing = false
        loading = false
    }

    private func settleExploration(allowQualifiedPlayback: Bool = true) {
        defer { activeExposure = nil }
        guard var exposure = activeExposure, let song = active?.song,
              exposure.settle(into: &prefs.exploration, allowQualifiedPlayback: allowQualifiedPlayback) else { return }
        settledExploration.insert(key(song))
        prefs.write(storageKey: profileKey)
    }

    private func explorationArm(_ song: WaveCandidate) -> WaveExploration.Arm {
        let nearArtist = WaveTasteFeatureKey.artist(song.artist).map { familiarArtistKeys.contains($0) } ?? false
        let nearGenre = song.genre.flatMap(WaveTasteFeatureKey.genre).map { adjacentGenreKeys.contains($0) } ?? false
        let adjacentArtist = WaveTasteFeatureKey.artist(song.artist).map { adjacentArtistKeys.contains($0) } ?? false
        return .classify(preferredArtist: nearArtist, preferredGenre: nearGenre || adjacentArtist)
    }

    private func key(_ song: WaveCandidate) -> String {
        let identity = WaveRanking.identity(title: song.title, artist: song.artist)
        return identity.isEmpty ? (WaveRanking.sourceIdentity(song) ?? song.id) : identity
    }

    private func identities(_ song: WaveCandidate) -> [String] {
        [key(song), WaveRanking.legacyIdentity(title: song.title, artist: song.artist),
         song.id, WaveRanking.sourceIdentity(song) ?? "", WaveRanking.catalogueIdentity(song) ?? ""]
            .filter { !$0.isEmpty }
    }

    private func savedID(_ song: WaveCandidate) -> UUID? {
        identities(song).lazy.compactMap { self.prefs.saved[$0] }.first
    }

    private func isBlocked(_ song: WaveCandidate) -> Bool {
        identities(song).contains { prefs.blocked.contains($0) }
    }

    private func beginBehavior(_ song: WaveCandidate) {
        behaviorID = UUID()
        radio.manual = false
        radio.rewound = false
        explicitFeedback = false
        recordedExposure = false
        evidence.reset()
        settleAfterSeek = 0
        rankFactors = WaveRanking.factors(for: song, preferredArtists: rankArtists,
                                          preferredGenres: rankGenres, taste: longTaste,
                                          context: rankingContext(for: [song], includeQueue: false))
        recentTracks = Array((recentTracks + [.init(artist: song.artist, genre: song.genre,
                                                    mood: song.mood, title: song.title, album: song.album,
                                                    musicBrainzArtistID: song.musicBrainzArtistID)]).suffix(8))
    }

    private func samplePlayback() {
        guard playing, let item = active else { return }
        let time = ProcessInfo.processInfo.systemUptime
        guard time >= settleAfterSeek else { return }
        evidence.observe(position: audio.time, wallTime: time)
        if !recordedExposure && evidence.seconds >= 5 {
            recordedExposure = true
            for alias in Set(identities(item.song)) { prefs.markPlayed(alias) }
            prefs.write(storageKey: profileKey)
        }
    }

    private func finishBehavior(_ reason: WavePlaybackEvidence.End) {
        guard let item = active else { return }
        if reason != .unavailable { samplePlayback() }
        guard !explicitFeedback else { return }
        let id = key(item.song)
        let replay = prefs.hasPositivePlay(id)
        guard let signal = evidence.signal(reason: reason, duration: duration, replay: replay) else { return }
        if signal == .earlySkip { activeExposure?.note(.quickSkip) }
        else { activeExposure?.note(.qualifiedPlayback) }
        if signal != .earlySkip && !item.song.artist.isEmpty && item.song.artist != "Unknown artist" {
            prefs.listenedArtists.removeAll { $0.caseInsensitiveCompare(item.song.artist) == .orderedSame }
            prefs.listenedArtists = Array((prefs.listenedArtists + [item.song.artist]).suffix(12))
        }
        learn(signal, from: item.song)
    }

    private func learn(_ signal: WaveTasteVector.Seed.Signal, from song: WaveCandidate) {
        let id = key(song)
        guard prefs.recordBehavior(song.tasteFeatures, key: id, exposure: behaviorID,
                                   signal: signal, session: &sessionTaste) else { return }
        let reward: Double
        switch signal {
        case .like: reward = 1
        case .dislike: reward = -1
        case .replay: reward = 0.8
        case .completed: reward = 0.6
        case .halfListened: reward = 0.2
        case .earlySkip: reward = -0.4
        default: reward = 0
        }
        if let item = active, reward != 0 {
            radio.record(song, exposure: behaviorID, source: item.source, reward: reward, audio: audioFeatures[id],
                         discovered: explorationArm(song) != .familiar)
            radio.save(profileKey)
        }
        if let rankFactors, reward != 0 {
            rankingAdaptation.observe(reward, factors: rankFactors)
            if let data = try? JSONEncoder().encode(rankingAdaptation) {
                UserDefaults.standard.set(data, forKey: adaptationKey)
            }
        }
        if reward > 0.2 {
            likedAudioKeys = Array((likedAudioKeys.filter { $0 != id } + [id]).suffix(8))
        } else if signal == .dislike {
            likedAudioKeys.removeAll { $0 == id }
        }
        prefs.write(storageKey: profileKey)
        refreshPalette()
        if radio.streak == 5 && !buffer.isEmpty {
            // Drop stale queries, retain playable audio and the existing network throttle.
            pool.removeAll()
        }
        rerankPool()
        reorderReady()
    }

    private func rankingContext(for candidates: [WaveCandidate], includeQueue: Bool = true) -> WaveRanking.Context {
        let preceding = includeQueue ? buffer.suffix(2).map {
            WaveRanking.RecentTrack(artist: $0.song.artist, genre: $0.song.genre,
                                    mood: $0.song.mood, title: $0.song.title, album: $0.song.album,
                                    musicBrainzArtistID: $0.song.musicBrainzArtistID)
        } : []
        var acoustic: [String: Double] = [:]
        if !likedAudioKeys.isEmpty {
            for song in candidates {
                let id = key(song)
                guard let features = audioFeatures[id] else { continue }
                let values = likedAudioKeys.filter { $0 != id }.compactMap { audioFeatures[$0] }
                    .compactMap { features.similarity(to: $0) }
                if !values.isEmpty { acoustic[song.id] = values.reduce(0, +) / Double(values.count) }
            }
        }
        let details = includeQueue ? radio.evaluate(candidates, sources: sources) : [:]
        if includeQueue { reasons = details.mapValues(\.reason) }
        return .init(sessionTaste: shortTaste, recent: Array((recentTracks + preceding).suffix(8)),
                     adaptive: rankingAdaptation, acousticSimilarity: acoustic, adjustments: details.mapValues(\.score))
    }

    private func rememberAudio(_ features: WaveAudioFeatures, key: String) {
        audioFeatures[key] = features
        audioFeatureKeys = audioFeatureKeys.filter { $0 != key } + [key]
        if audioFeatureKeys.count > 64 {
            let oldest = audioFeatureKeys.removeFirst()
            audioFeatures.removeValue(forKey: oldest)
        }
    }

    private func loadAudioFeatures(for item: Prepared) {
        audioFeatureTask?.cancel()
        let id = key(item.song)
        guard audioFeatures[id] == nil, pendingAudioFeatures[id] == nil, let digest = item.digest else { return }
        let revision = playbackRevision
        audioFeatureTask = Task { [weak self] in
            guard let features = await WaveAudioFeatureCache.shared.features(fingerprint: digest),
                  !Task.isCancelled, let self, self.playbackRevision == revision else { return }
            self.rememberAudio(features, key: id)
        }
    }

    private func warmAudioFeatures(for song: WaveCandidate, digest: String, file: URL, revision: UUID) {
        let id = key(song)
        guard audioFeatures[id] == nil, pendingAudioFeatures[id] == nil,
              pendingAudioFeatures.count < Self.readyTarget else { return }
        pendingAudioFeatures[id] = Task { [weak self] in
            let features = await WaveAudioFeatureCache.shared.probe(file: file, fingerprint: digest)
            guard !Task.isCancelled, let self, self.fillRevision == revision else { return }
            self.pendingAudioFeatures[id] = nil
            if let features {
                self.rememberAudio(features, key: id)
                self.reorderReady()
            }
        }
    }

    private func publishBuffer() {
        upcoming = buffer.map(\.song)
    }

    private func takeNext() {
        guard entered, needsItem else { return }
        while !buffer.isEmpty {
            let item = buffer.removeFirst()
            publishBuffer()
            guard !isBlocked(item.song), reachable || item.file != nil else { continue }
            open(item)
            return
        }
        loading = reachable
        if !reachable { setStatus(L10n.text("No internet connection")) }
        onPlaybackChanged?()
    }

    private func invalidateFill(clearBuffer: Bool) {
        fillRevision = UUID()
        pendingAudioFeatures.values.forEach { $0.cancel() }
        pendingAudioFeatures.removeAll()
        searchProgress = nil
        preparation = nil
        fillTask?.cancel()
        if clearBuffer {
            pool.removeAll()
            sources.removeAll()
            reasons.removeAll()
            attempted.removeAll()
            buffer.removeAll()
            publishBuffer()
        }
        if entered && !reachable {
            buffer.removeAll { $0.file == nil }
            publishBuffer()
            if active == nil { loading = false; setStatus(L10n.text("No internet connection")) }
        }
        // Keep the task until it actually unwinds: a second Telegram download
        // must never start while its canceled predecessor is releasing TDLib.
    }

    private func requestFill() {
        guard entered, discoveryAllowed else { return }
        if smartReceiver == nil { takeNext() }
        // Existing staged audio may keep playing on the lock screen, but do
        // not begin or continue unattended bot messages while backgrounded.
        guard foreground, fillTask == nil, buffer.count < Self.readyTarget else { return }
        if !WaveTelegram.isAutomaticEnabled {
            showEmptyStatus("Wave Telegram permission needed")
            return
        }
        guard reachable else { return }
        guard allowBulk else { showEmptyStatus("Wave Telegram network limited"); return }
        let revision = fillRevision
        let searchMood = mood
        let demand = smartDemand
        fillTask = Task { [weak self] in
            guard let self else { return }
            await self.fill(revision: revision, mood: searchMood)
            self.fillTask = nil
            self.searchProgress = nil
            // receive may have synchronously requested the next slot.
            if self.fillRevision != revision || (self.smartDemand != nil && self.smartDemand != demand) {
                self.requestFill()
            }
        }
    }

    private func showEmptyStatus(_ key: String) {
        guard needsItem, active == nil, buffer.isEmpty else { return }
        loading = false
        wantPlayback = false
        retainedEmptyStatus = L10n.text(key)
        setStatus(retainedEmptyStatus)
        onPlaybackChanged?()
    }

    private func gameArtists(in library: [SavedTrack]) -> [String] {
        if profileKey == WaveHistory.key {
            return library.filter { $0.completions > 0 || $0.lastPlayed != nil }
                .sorted { $0.completions > $1.completions }.prefix(24).map(\.artist)
        }
        let played = UserDefaults.standard.stringArray(forKey: profileKey + ".gameIDs") ?? []
        let artists = Dictionary(library.map { ($0.id.uuidString, $0.artist) }, uniquingKeysWith: { first, _ in first })
        return played.reversed().compactMap { artists[$0] }
    }

    private func fill(revision: UUID, mood searchMood: WaveMood) async {
        func valid() -> Bool {
            entered && foreground && discoveryAllowed && allowBulk && WaveTelegram.isAutomaticEnabled
                && fillRevision == revision && !Task.isCancelled
        }
        let library = game?.library ?? []
        let ownFavorites = Set(prefs.saved.values)
        let favorites = library.filter {
            $0.favorite == true && (profileKey == WaveHistory.key || ownFavorites.contains($0.id))
        }.map(\.artist)
        let recentArtists = prefs.discoveryArtists()
        let ownLibrary = profileKey == WaveHistory.key ? library : library.filter { ownFavorites.contains($0.id) }
        // Signed-in profiles use only their own saved rows, never device-wide play counts.
        let gameSeeds = gameMix ? gameArtists(in: ownLibrary) : []
        radio.setGameArtists(gameSeeds)
        var artists = gameSeeds + recentArtists
        artists += favorites.prefix(24)
        artists += ownLibrary.prefix(48).map(\.artist)
        var searched = false, lookupFailed = false, playabilityFailed = false, deferred = false
        var sendAttempts = 0
        while valid(), buffer.count < Self.readyTarget, sendAttempts < WaveCatalog.maximumRequestsPerFill {
            let activeArtist = active?.song.artist ?? prior?.song.artist
            let queuedArtists = buffer.map(\.song.artist)
            let eligible = pool.indices.filter {
                WaveCatalog.permitsArtist(pool[$0].artist, active: activeArtist, upcoming: queuedArtists)
            }
            let bias = radio.explorationBias
            var rng = SystemRandomNumberGenerator()
            let pick = prefs.exploration.choose(in: eligible.map { explorationArm(pool[$0]) }, mood: searchMood,
                                                budget: explorationBudget) { arm, posterior in
                let shift = arm == .familiar ? -bias : arm == .discovery ? bias : 0
                return min(1, max(0, posterior.draw(using: &rng) + shift))
            }
            if let selection = pick {
                // Sample source reliability only among close alternatives from the chosen arm.
                // Keep the first pool row as a strong prior and never override the arm ceiling.
                let first = eligible[selection.index]
                let nearby = eligible.filter { explorationArm(pool[$0]) == selection.arm }.prefix(5)
                var originDraw: [WavePersonalization.Source: Double] = [:]
                var winner = first, best = -Double.infinity
                for (offset, index) in nearby.enumerated() {
                    let source = sources[pool[index].id] ?? .telegram
                    if originDraw[source] == nil {
                        let observations = radio.ledger.events.suffix(96).filter {
                            !$0.chosen && $0.source == source && $0.game == gameMix
                        }
                        let positive = observations.filter { $0.reward > 0 }.count
                        let posterior = WaveExploration.Posterior(positive: positive + 3,
                                                                  negative: observations.count - positive + 3)
                        originDraw[source] = observations.count < 4 ? 0.5 : posterior.draw(using: &rng)
                    }
                    let score = (originDraw[source] ?? 0.5) - 0.13 * Double(offset)
                    if score > best { best = score; winner = index }
                }
                let next = pool.remove(at: winner)
                let id = key(next)
                guard !handled.contains(id), !isBlocked(next), attempted.insert(id).inserted else { continue }
                let origin = sources[next.id] ?? .telegram
                let reason = reasons[next.id] ?? "Wave discovery reason"
                radio.count(origin, at: \.attempts)
                sendAttempts += 1
                do {
                    let suggestion = WaveTelegramSuggestion(artist: next.artist, title: next.title,
                                                            duration: next.duration > 0 ? next.duration : nil)
                    let resolved = try await WaveTelegram.resolve(suggestion)
                    guard valid(), !isBlocked(resolved),
                          let result = WaveMusicBrainzMetadata.attach(to: resolved, query: next),
                          !isBlocked(result) else { continue }
                    var prepared = try await prepare(result, revision: revision, expectedDuration: next.duration)
                    guard valid(), !isBlocked(result) else { continue }
                    prepared.source = origin
                    prepared.reason = reason
                    radio.count(origin, at: \.ready)
                    prepared.exploration = .init(mood: searchMood, arm: selection.arm)
                    explorationBudget.commit(selection)
                    if let receive = smartReceiver {
                        offerSmartItem(prepared, to: receive)
                        return
                    }
                    buffer.append(prepared)
                    reorderReady()
                    publishBuffer()
                    takeNext()
                } catch {
                    guard valid() else { return }
                    // Authentication and rate-limit failures are not song misses.
                    if let telegram = error as? TelegramMusicError {
                        switch telegram {
                        case .waveRequestDeferred:
                            deferred = true
                            continue
                        case .notReady:
                            showEmptyStatus("Telegram sign-in required")
                            return
                        case .channelVerification:
                            showEmptyStatus("Telegram channel verification failed.")
                            return
                        case .server(_, _), .timeout, .invalidBot, .unavailable:
                            showEmptyStatus("Telegram provider response unavailable")
                            return
                        default: break
                        }
                    }
                    playabilityFailed = true
                }
                continue
            }
            guard !searched, lastSearch.map({ Date().timeIntervalSince($0) >= 20 }) ?? true else { break }
            let includeMusicBrainz = musicBrainzEnabled
            let discoveryOffset = prefs.discoveryOffset(for: searchMood)
            var related: [String] = []
            let useRadio = includeMusicBrainz && searchMood == .any &&
                UserDefaults.standard.bool(forKey: ListenBrainzClient.enabledKey)
            // Share the existing single artist lookup slot with genre discovery.
            let unresolved = useRadio ? radio.unresolved : []
            let batchIndex = discoveryOffset / WaveCatalog.maximumArtistLookups
            if useRadio, radio.anchors.count < 3, !unresolved.isEmpty,
               case let name = unresolved[batchIndex % unresolved.count],
               !WaveCatalog.artistSeeds([name]).isEmpty {
                let matches = try? await MusicBrainzClient.shared.artists(named: name)
                guard valid() else { return }
                let exact = (matches ?? []).filter {
                    WaveTasteFeatureKey.normalized($0.name) == WaveTasteFeatureKey.normalized(name)
                }
                if exact.count == 1, let row = exact.first, let id = UUID(uuidString: row.id) {
                    radio.resolve(name, id: id)
                }
            } else if includeMusicBrainz, searchMood == .any,
               let tag = WaveMusicBrainzMetadata.discoveryTag(for: Array(prefs.genres.reversed())) {
                // One cached public genre lookup. Telegram is still available
                // if MusicBrainz has no matching artists or is unreachable.
                let matches = try? await MusicBrainzClient.shared.artists(tagged: tag)
                guard valid() else { return }
                related = WaveMusicBrainzMetadata.relatedNames(matches ?? [], tagged: tag)
            }
            if useRadio {
                let seeds = radio.anchors
                if !seeds.isEmpty {
                    let anchor = seeds[discoveryOffset / WaveCatalog.maximumArtistLookups % seeds.count]
                    let names = await ListenBrainzClient.shared.neighbors(anchor)
                    guard valid() else { return }
                    radio.connect(anchor, names: names)
                    related = radio.neighbors + related
                }
            }
            let neighborKeys = Set(radio.neighbors.compactMap(WaveTasteFeatureKey.artist))
            let seeds = WaveCatalog.discoverySeeds(artists, related: related,
                                                   fallback: WaveMusicBrainzMetadata.starterArtists,
                                                   startAt: discoveryOffset)
            guard searchMood != .any || !seeds.isEmpty else { showEmptyStatus("Wave Telegram artist needed"); return }
            searched = true
            lastSearch = Date()
            let anyMood = searchMood == .any
            let work = WaveSearchWork(sourceCount: seeds.count * ((anyMood ? 1 : 0) + (includeMusicBrainz ? 1 : 0)))
            searchProgress = work.fraction(completedSources: 0)
            sources.removeAll(keepingCapacity: true)
            var found: [WaveCandidate] = []
            var completed = 0
            var readSource = false
            for seed in seeds where anyMood || includeMusicBrainz {
                guard valid() else { return }
                // A public lookup carries one literal artist name, not the
                // profile or listening history. Audio stays Telegram-only.
                let pageKey = searchMood.rawValue + ":" + (WaveTasteFeatureKey.artist(seed) ?? seed)
                let offset = anyMood ? (cataloguePages[pageKey] ?? 0) : 0
                async let recordingLookup: [MusicBrainzRecording]? = includeMusicBrainz
                    ? (try? await MusicBrainzClient.shared.recordings(artist: seed,
                                                                         moodTags: WaveMusicBrainzMetadata.searchTags(for: searchMood),
                                                                         limit: anyMood ? 16 : 24, offset: offset)) : nil
                var telegram: [WaveTelegramSuggestion] = []
                if anyMood {
                    do {
                        telegram = try await WaveTelegram.suggest(query: seed)
                        readSource = true
                    } catch {
                        guard valid() else { return }
                        // A Telegram failure means we must not start more
                        // bot requests in this fill even if MB answered.
                        lookupFailed = true
                        break
                    }
                    guard valid() else { return }
                    completed += 1
                    receiveSearchProgress(work.fraction(completedSources: completed), revision: revision)
                }
                let recordings = await recordingLookup
                guard valid() else { return }
                // A failed metadata request must not serially delay a named
                // mode: the local recording list still works with Telegram.
                if !anyMood && includeMusicBrainz && recordings == nil { break }
                if let recordings {
                    readSource = true
                    if anyMood {
                        if cataloguePages.count >= 128 && cataloguePages[pageKey] == nil { cataloguePages.removeAll(keepingCapacity: true) }
                        cataloguePages[pageKey] = recordings.count >= 16 && offset < 48 ? offset + 16 : 0
                    }
                }
                let batch = WaveMusicBrainzMetadata.shortlisted(telegram: telegram, recordings: recordings ?? [],
                                                                  preferredArtist: seed, mood: searchMood)
                for song in batch {
                    let artist = WaveTasteFeatureKey.artist(song.artist) ?? ""
                    if neighborKeys.contains(artist) { sources[song.id] = .listenBrainz }
                    else if gameMix && radio.gameArtists.contains(artist) { sources[song.id] = .game }
                    else { sources[song.id] = song.musicBrainzRecordingID == nil ? .telegram : .musicBrainz }
                }
                found += batch
                if includeMusicBrainz {
                    completed += 1
                    receiveSearchProgress(work.fraction(completedSources: completed), revision: revision)
                }
            }
            if !anyMood {
                // Named modes do not require permission for MusicBrainz or
                // depend on its sparse mood tags. Prefer provider metadata
                // for identical recordings, then blend in editorial seeds.
                // Keep room for the locally curated alternatives in the
                // bounded rank pool even when the public result is large.
                found = Array(found.prefix(20))
                var candidateIDs = Set(found.map(\.id))
                found += WaveMusicBrainzMetadata.curatedMoodCandidates(
                    for: searchMood, startAt: prefs.discoveryOffset(for: searchMood)
                ).filter { candidateIDs.insert($0.id).inserted }
                readSource = true
            }
            if anyMood && !lookupFailed {
                var ids = Set(found.map(\.id))
                for song in radio.rediscover() where ids.insert(song.id).inserted {
                    sources[song.id] = .rediscovery
                    found.append(song)
                }
            }
            for song in found {
                if sources[song.id] == nil { sources[song.id] = .editorial }
                radio.count(sources[song.id] ?? .editorial, at: \.offered)
            }
            if readSource {
                prefs.advanceDiscovery(for: searchMood, by: anyMood ? seeds.count : 5)
                if smartReceiver == nil { prefs.write(storageKey: profileKey) }
            } else {
                lookupFailed = true
            }
            let libraryLabels = library.map { WaveRanking.LibraryLabel(title: $0.displayTitle, artist: $0.artist) }
            guard let libraryKeys = await WaveRanking.libraryKeys(libraryLabels), valid() else { return }
            let known = libraryKeys.union(prefs.cooldownKeys()).union(prefs.saved.keys).union(handled).union(attempted)
                .union(buffer.flatMap { identities($0.song) })
                .union([active, prior].compactMap { $0 }.flatMap { identities($0.song) })
            familiarArtistKeys = Set(artists.compactMap(WaveTasteFeatureKey.artist))
            adjacentGenreKeys = Set(prefs.genres.compactMap(WaveTasteFeatureKey.genre))
            adjacentArtistKeys = Set((related + WaveCatalog.adjacentArtists(to: artists)).compactMap(WaveTasteFeatureKey.artist))
            rankArtists = Array(artists.prefix(12))
            rankGenres = Array(prefs.genres.reversed())
            pool = WaveRanking.rank(found, mood: searchMood, known: known,
                                    blocked: prefs.blocked, preferredArtists: rankArtists,
                                    preferredGenres: rankGenres, limit: 28, taste: longTaste,
                                    context: rankingContext(for: found))
            if !lookupFailed {
                receiveSearchProgress(work.fraction(completedSources: work.sourceCount, ranked: true), revision: revision)
            }
        }
        guard valid() else { return }
        if needsItem && active == nil && buffer.isEmpty {
            loading = false
            wantPlayback = false
            if playabilityFailed { showEmptyStatus("Track unavailable") }
            else if lookupFailed {
                showEmptyStatus("Telegram provider response unavailable")
            }
            else if deferred { showEmptyStatus("Wave Telegram searches limited") }
            else if searched { showEmptyStatus(searchMood == .any ? "No new playable tracks" : "No new tracks for this mood") }
            else { showEmptyStatus(searchMood == .any ? "No new playable tracks" : "No new tracks for this mood") }
        }
    }

    private func receiveSearchProgress(_ value: Double, revision: UUID) {
        guard entered, fillRevision == revision, value > (searchProgress ?? -1) else { return }
        searchProgress = value
    }

    private func prepare(_ song: WaveCandidate, revision: UUID, expectedDuration: Double) async throws -> Prepared {
        let trackID = song.id
        defer {
            if fillRevision == revision, preparation?.trackID == trackID { preparation = nil }
        }
        guard case .telegram(let track) = song.backend,
              allowBulk, foreground, WaveTelegram.isAutomaticEnabled,
              song.duration == 0 || WaveCatalog.fitsDuration(song.duration) else { throw Failure.unavailable }
        let available = (try? FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? 0
        let remaining = Self.bufferLimit - retainedBytes()
        // TDLib may write a managed file and the adapter stages a second copy.
        // Unknown sizes remain eligible, but the transfer has a hard byte ceiling.
        let budget = min(Int64(100 * 1024 * 1024), remaining, max(0, available - Self.spareSpace) / 2)
        guard budget > 0, track.size <= budget else { throw Failure.storage }
        preparation = WaveTrackProgress(trackID: trackID, title: song.title, stage: .verify)
        let transfer = try await WaveTelegram.download(track, maximumBytes: budget) { [weak self] stage, fraction in
            guard let self, self.fillRevision == revision, let previous = self.preparation,
                  previous.trackID == trackID else { return }
            let next = WaveTrackProgress(trackID: trackID, title: song.title, stage: stage, fraction: fraction)
            if next.shouldReplace(previous) { self.preparation = next }
        }
        let staged = transfer.audio
        let file = WaveTemporaryFile(staged)
        let bytes = Int64((try? staged.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard bytes > 0, bytes <= remaining, bytes <= Self.bufferLimit - retainedBytes(),
              allowBulk, foreground, WaveTelegram.isAutomaticEnabled else { throw Failure.storage }
        file.bytes = bytes
        let cancellation = PhononCancellation()
        let hash = try await withTaskCancellationHandler(operation: {
            try await Task.detached(priority: .utility) {
                try SongLibrary.fingerprint(staged, token: cancellation)
            }.value
        }, onCancel: { cancellation.cancel() })
        try Task.checkCancellation()
        guard !isKnownAudio(hash, bytes: bytes) else { throw Failure.unavailable }
        let asset = AVURLAsset(url: staged)
        let measuredDuration = try await asset.load(.duration).seconds
        guard try await asset.load(.isPlayable),
              WaveCatalog.fitsDuration(measuredDuration),
              WaveMusicBrainzMetadata.compatibleDuration(expectedDuration, measuredDuration),
              foreground, WaveTelegram.isAutomaticEnabled else { throw Failure.unavailable }
        try Task.checkCancellation()
        if smartReceiver == nil { warmAudioFeatures(for: song, digest: hash, file: staged, revision: revision) }
        let artwork = await Self.coverJPEG(audio: staged, thumbnail: transfer.cover)
        try Task.checkCancellation()
        var cover: WaveTemporaryFile?
        if let artwork, artwork.count <= min(remaining - bytes, Self.bufferLimit - retainedBytes() - bytes) {
            let image = WaveTemporaryFile(FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg"))
            if (try? artwork.write(to: image.url, options: .atomic)) != nil {
                image.bytes = Int64(artwork.count)
                cover = image
            }
        }
        let kbps = Double(bytes) * 8 / measuredDuration / 1000
        let confidence = expectedDuration > 0 && abs(expectedDuration - measuredDuration) < 2 ? 0.012 : 0
        let quality = confidence + min(0.018, max(-0.035, (kbps - 112) / 3000))
        return Prepared(song: cover.map { song.withArtwork($0.url) } ?? song,
                        asset: asset, file: file, digest: hash, measuredDuration: measuredDuration,
                        quality: quality, cover: cover)
    }

    private nonisolated static func coverJPEG(audio: URL, thumbnail: Data?) async -> Data? {
        let task = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil as Data? }
            let asset = AVURLAsset(url: audio)
            if let metadata = try? await asset.load(.commonMetadata),
               let item = metadata.first(where: { $0.identifier == .commonIdentifierArtwork }),
               let data = try? await item.load(.dataValue),
               data.count <= 4 * 1024 * 1024, let jpeg = CoverCache.jpeg(data) { return jpeg }
            guard !Task.isCancelled, let thumbnail else { return nil }
            return CoverCache.jpeg(thumbnail)
        }
        return await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
    }

    private func isKnownAudio(_ digest: String, bytes: Int64) -> Bool {
        if handled.contains("digest:" + digest) { return true }
        let matchesLibrary = game?.library.contains { track in
            if let cloud = track.cloud {
                return cloud.file.bytes == bytes && (cloud.digest ?? cloud.file.sha256) == digest
            }
            // The local fingerprint hashes the entire original file. Cloud
            // cache keys are versioned identifiers instead, not audio digests.
            return track.fingerprint == digest
        } ?? false
        return matchesLibrary || (buffer + [active, prior].compactMap { $0 })
            .contains { $0.digest == digest && $0.file?.bytes == bytes }
    }

    private func retainedBytes() -> Int64 {
        let files = (buffer + [active, prior].compactMap { $0 } + Array(savePins.values)).flatMap { [$0.file, $0.cover].compactMap { $0 } }
        var used = Set<URL>()
        return (files + Self.smartFiles.allObjects).filter { used.insert($0.url).inserted }.reduce(0) { $0 + $1.bytes }
    }

    func like() {
        guard let item = active, let game else { return }
        let id = key(item.song)
        let firstLike = !identities(item.song).contains { prefs.liked.contains($0) }
        prefs.liked.insert(id)
        prefs.liked.insert(item.song.id)
        if firstLike {
            explicitFeedback = true
            activeExposure?.note(.like)
            learn(.like, from: item.song)
        }
        liked = true
        if !item.song.artist.isEmpty && item.song.artist != "Unknown artist" {
            prefs.artists.removeAll { $0.caseInsensitiveCompare(item.song.artist) == .orderedSame }
            prefs.artists.append(item.song.artist)
            prefs.artists = Array(prefs.artists.suffix(24))
        }
        if let genre = item.song.genre, !genre.isEmpty {
            prefs.genres.removeAll { $0.caseInsensitiveCompare(genre) == .orderedSame }
            prefs.genres = Array((prefs.genres + [genre]).suffix(12))
        }
        prefs.write(storageKey: profileKey)
        refreshPalette()
        guard item.song.canSave else { status = L10n.text("Liked · online only"); return }
        if let saved = savedID(item.song), game.library.contains(where: { $0.id == saved && $0.unavailable != true }) {
            game.setFavorite(saved, value: true)
            status = L10n.text("Saved for offline")
            return
        }
        guard saveJobs[id] == nil else { return }
        guard saveJobs.count < 2 else { status = L10n.text("Like saved. Try downloading again shortly"); return }
        status = L10n.text("Saving for offline…")
        savePins[id] = item
        let epoch = profileEpoch
        saveJobs[id] = Task { [weak self, weak game] in
            guard let self else { return }
            defer {
                if self.profileEpoch == epoch {
                    self.saving[item.song.id] = nil
                    self.saveJobs[id] = nil
                    self.savePins[id] = nil
                    self.importing.remove(id)
                }
            }
            guard let game, self.profileEpoch == epoch, !Task.isCancelled else { return }
            do {
                let saved = try await self.save(item, game: game, identity: id)
                guard self.profileEpoch == epoch, !Task.isCancelled else { return }
                self.prefs.saved[id] = saved
                self.prefs.saved[item.song.id] = saved
                self.prefs.write(storageKey: self.profileKey)
                if !self.isBlocked(item.song) { game.setFavorite(saved, value: true) }
                if self.current?.id == item.song.id { self.status = L10n.text("Saved for offline") }
            } catch {
                if self.profileEpoch == epoch, !Task.isCancelled, self.current?.id == item.song.id {
                    self.status = L10n.text("Like saved. Tap again to retry download")
                }
            }
        }
    }

    private func save(_ item: Prepared, game: Game, identity: String) async throws -> UUID {
        guard case .telegram = item.song.backend, let file = item.file else { throw Failure.unavailable }
        try Task.checkCancellation()
        guard !isBlocked(item.song) else { throw CancellationError() }
        importing.insert(identity)
        saving[item.song.id] = WaveTrackProgress(trackID: item.song.id, title: item.song.title, stage: .importing)
        defer { withExtendedLifetime(file) {} }
        let coverURL = item.cover?.url
        let image = await Task.detached(priority: .utility) { coverURL.flatMap { try? Data(contentsOf: $0) } }.value
        try Task.checkCancellation()
        return try await game.importExternalAudio(file.url, title: item.song.title, artist: item.song.artist,
                                                  fallbackCover: image, sourceName: "Telegram")
    }

    func dislike() {
        guard let item = active else { return }
        let id = key(item.song)
        explicitFeedback = true
        activeExposure?.note(.dislike)
        let keys = identities(item.song)
        prefs.blocked.formUnion(keys)
        for entry in keys { prefs.liked.remove(entry) }
        learn(.dislike, from: item.song)
        prefs.write(storageKey: profileKey)
        if !importing.contains(id) { saveJobs[id]?.cancel() }
        buffer.removeAll { isBlocked($0.song) }
        pool.removeAll { isBlocked($0) }
        if let prior, isBlocked(prior.song) { self.prior = nil }
        publishBuffer()
        advance(reason: .userSkip, action: .dislike)
    }
}

/// Only created for owned staging files returned by download adapters. It is
/// retained by playback, future buffer or an active save, never by the library.
fileprivate final class WaveTemporaryFile {
    let url: URL
    var bytes: Int64 = 0
    init(_ url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url) }
}
