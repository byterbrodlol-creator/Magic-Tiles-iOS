import AVFoundation
import Combine
import Foundation
import Network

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
        guard let song = current, let id = prefs.saved[key(song)] else { return nil }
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
    private var lastAnsweredPage: [WaveMood: Int] = [:]
    private var manualPage: Int?

    var canForceSearch: Bool {
#if SPECTRUM_VISUAL_CAPTURE
        if fixtureEmpty { return searchProgress == nil }
#endif
        return entered && foreground && reachable && current == nil && buffer.isEmpty && fillTask == nil
    }

    /// The empty-state button owns a single real discovery. Don't evict active
    /// audio, bypass source opt-in, or race a canceled Telegram operation.
    func forceSearch() {
        guard canForceSearch, entered else { return }
        manualPage = WaveCatalog.nextPage(after: lastAnsweredPage[mood])
        attempted.removeAll() // allow retrying a transient failed transfer
        lastSearch = nil
        needsItem = true
        requestFill()
    }

    private func setStatus(_ text: String?) {
        guard text != status else { return }
        status = text
    }

    private func refreshPalette() {
        let next = prefs.taste().paletteMoods
        if next != paletteMoods { paletteMoods = next }
    }
    @Published private(set) var liked = false
    var onPlaybackChanged: (() -> Void)?

    private struct Prepared {
        let song: WaveCandidate
        let asset: AVURLAsset
        let file: WaveTemporaryFile?
        let digest: String?
        var exploration: WaveExploration.Exposure? = nil
    }

    private enum Failure: Error { case unavailable, storage }
    private static let bufferLimit: Int64 = 100 * 1024 * 1024
    private static let spareSpace: Int64 = 32 * 1024 * 1024
    private let audio = InternetArchivePlayback()
    private var prefs = WaveHistory.load()
    private weak var game: Game?
    private var buffer: [Prepared] = []
    private var active: Prepared?
    private var prior: Prepared?
    private var pool: [WaveCandidate] = []
    private var handled = Set<String>()
    private var attempted = Set<String>()
    private var fillTask: Task<Void, Never>?
    private var fillRevision = UUID()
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
    private var lastObservedTime: Double?
    private var heardSeconds: Double = 0
    private var recordedExposure = false
    private var recordedAffinity = false
    private var explorationBudget = WaveExploration.Budget()
    private var activeExposure: WaveExploration.Exposure?
    private var settledExploration = Set<String>()
    private var familiarArtistKeys = Set<String>()
    private var adjacentGenreKeys = Set<String>()

    func configure(game: Game) { self.game = game }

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

    func onEnter() {
        guard !entered else { return }
        entered = true
        refreshPalette()
        foreground = true
        needsItem = true
        loading = true
        setStatus(retainedEmptyStatus ?? L10n.text("Looking for new tracks"))
        let network = NWPathMonitor()
        monitor = network
        network.pathUpdateHandler = { [weak self, weak network] path in
            let online = path.status == .satisfied
            let bulk = online && !path.isExpensive && !path.isConstrained
            Task { @MainActor in
                guard let self, let network, self.entered, self.monitor === network else { return }
                let recovered = online && !self.reachable
                let reduced = !online || (!bulk && self.allowBulk)
                self.reachable = online
                self.allowBulk = bulk
                if reduced { self.invalidateFill(clearBuffer: false) }
                if recovered { self.lastSearch = nil }
                self.requestFill()
            }
        }
        network.start(queue: DispatchQueue(label: "MagicTiles.wave.network"))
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
        invalidateFill(clearBuffer: true)
        monitor?.cancel()
        monitor = nil
        interruptions = nil
        clock = nil
        reachable = false
        allowBulk = false
        wantPlayback = false
        needsItem = false
        releaseActive(keepAsPrevious: false)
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
        foreground = value
        if value {
            startClock()
            requestFill()
        } else {
            clock = nil
            lastObservedTime = nil
            if !wantPlayback { invalidateFill(clearBuffer: false) }
        }
    }

    func setMood(_ value: WaveMood) {
        guard value != mood else { return }
        mood = value
        if !wantPlayback, elapsed == 0 { releaseActive(keepAsPrevious: false) }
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
            if audio.hasFailed { next() }
            else { resumeIfReady() }
        } else {
            needsItem = true
            lastSearch = nil
            takeNext()
        }
        requestFill()
    }

    func pause() {
        wantPlayback = false
        playing = false
        audio.pause()
        lastObservedTime = nil
        if !foreground { invalidateFill(clearBuffer: false) }
        onPlaybackChanged?()
    }

    func setVolume(_ value: Double) {
        audio.setVolume(Float(max(0, min(1, value))))
    }

    func next() {
        guard entered else { return }
        releaseActive(keepAsPrevious: true)
        needsItem = true
        takeNext()
        requestFill()
    }

    /// Play a selected ready item next without losing any of the other suggestions.
    func selectUpcoming(_ id: String) {
        guard entered, let index = buffer.firstIndex(where: { $0.song.id == id }),
              !isBlocked(buffer[index].song), reachable || buffer[index].file != nil else { return }
        let item = buffer.remove(at: index)
        releaseActive(keepAsPrevious: true)
        publishBuffer()
        // Selecting a concrete queue row or cover is an explicit Play action.
        wantPlayback = true
        open(item)
        requestFill()
    }

    func previous() {
        guard entered else { return }
        if elapsed > 3 { seek(0); return }
        if let prior, !isBlocked(prior.song), reachable || prior.file != nil {
            self.prior = nil
            if let old = active, !isBlocked(old.song) { buffer.insert(old, at: 0) }
            releaseActive(keepAsPrevious: false)
            if buffer.count > Self.readyTarget { buffer.removeLast(buffer.count - Self.readyTarget) }
            publishBuffer()
            open(prior)
        } else { seek(0) }
        requestFill()
    }

    func seek(_ seconds: Double) {
        guard active != nil, seconds.isFinite, duration > 0 else { return }
        lastObservedTime = nil
        elapsed = max(0, min(seconds, duration))
        audio.seek(elapsed)
        onPlaybackChanged?()
    }

    private func startClock() {
        guard entered, foreground, clock == nil else { return }
        clock = Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, let active = self.active, self.playing else { return }
                    let position = self.audio.time
                    if let before = self.lastObservedTime, position > before, position - before <= 1 {
                        self.heardSeconds += position - before
                    }
                    self.elapsed = position
                    self.lastObservedTime = position
                    self.recordListening(active.song)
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
        activeExposure = settledExploration.contains(key(item.song)) ? nil : item.exploration
        needsItem = false
        current = item.song
        liked = prefs.liked.contains(key(item.song))
        retainedEmptyStatus = nil
        setStatus(nil)
        loading = true
        elapsed = 0
        duration = item.song.duration.isFinite ? max(0, item.song.duration) : 0
        lastObservedTime = nil
        heardSeconds = 0
        recordedExposure = false
        recordedAffinity = false
        handled.insert(key(item.song))
        let revision = UUID()
        playbackRevision = revision
        audio.open(item.asset) { [weak self] event in
            guard let self, self.entered, self.playbackRevision == revision else { return }
            switch event {
            case .ready(let duration):
                if let duration { self.duration = duration }
                self.loading = false
                self.resumeIfReady()
                self.onPlaybackChanged?()
            case .ended:
                self.recordListening(item.song)
                self.next()
            case .failed:
                // A failed load is not an implicit dislike or completed listen.
                self.settleExploration(allowQualifiedPlayback: false)
                self.releaseActive(keepAsPrevious: false)
                self.status = L10n.text("Track unavailable")
                self.needsItem = true
                self.takeNext()
                self.requestFill()
            }
        }
        onPlaybackChanged?()
    }

    private func releaseActive(keepAsPrevious: Bool) {
        settleExploration()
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
        prefs.write()
    }

    private func explorationArm(_ song: WaveCandidate) -> WaveExploration.Arm {
        let nearArtist = WaveTasteFeatureKey.artist(song.artist).map { familiarArtistKeys.contains($0) } ?? false
        let nearGenre = song.genre.flatMap(WaveTasteFeatureKey.genre).map { adjacentGenreKeys.contains($0) } ?? false
        return .classify(preferredArtist: nearArtist, preferredGenre: nearGenre)
    }

    private func key(_ song: WaveCandidate) -> String {
        let identity = WaveRanking.identity(title: song.title, artist: song.artist)
        return identity.isEmpty ? song.id : identity
    }

    private func isBlocked(_ song: WaveCandidate) -> Bool {
        prefs.blocked.contains(key(song)) || prefs.blocked.contains(song.id)
    }

    private func recordListening(_ song: WaveCandidate) {
        var changed = false
        if !recordedExposure, heardSeconds >= 5 {
            recordedExposure = true
            let id = key(song)
            prefs.recent.removeAll { $0 == id }
            prefs.recent = Array((prefs.recent + [id]).suffix(160))
            changed = true
        }
        let affinityThreshold = duration > 0 ? min(30, max(10, duration * 0.5)) : 30
        if !recordedAffinity, heardSeconds >= affinityThreshold,
           !song.artist.isEmpty && song.artist != "Unknown artist" {
            recordedAffinity = true
            activeExposure?.note(.qualifiedPlayback)
            prefs.recordTaste(song, key: key(song), signal: .qualifiedListen)
            prefs.listenedArtists.removeAll { $0.caseInsensitiveCompare(song.artist) == .orderedSame }
            prefs.listenedArtists = Array((prefs.listenedArtists + [song.artist]).suffix(12))
            changed = true
        }
        if changed { prefs.write(); refreshPalette() }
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
        manualPage = nil
        searchProgress = nil
        preparation = nil
        fillTask?.cancel()
        if clearBuffer {
            pool.removeAll()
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
        guard entered, foreground || wantPlayback else { return }
        takeNext()
        guard reachable, buffer.count < Self.readyTarget, fillTask == nil else { return }
        let revision = fillRevision
        let searchMood = mood
        fillTask = Task { [weak self] in
            guard let self else { return }
            await self.fill(revision: revision, mood: searchMood)
            self.fillTask = nil
            self.searchProgress = nil
            if self.fillRevision != revision { self.requestFill() }
        }
    }

    private func fill(revision: UUID, mood searchMood: WaveMood) async {
        func valid() -> Bool { entered && reachable && fillRevision == revision && !Task.isCancelled }
        var searched = false, lookupFailed = false, playabilityFailed = false
        while valid(), buffer.count < Self.readyTarget {
            if let selection = prefs.exploration.choose(in: pool.map(explorationArm), mood: searchMood,
                                                       budget: explorationBudget) {
                let next = pool.remove(at: selection.index)
                let id = key(next)
                guard !handled.contains(id), !isBlocked(next), attempted.insert(id).inserted else { continue }
                if var prepared = try? await prepare(next, revision: revision), valid(), !isBlocked(next) {
                    prepared.exploration = .init(mood: searchMood, arm: selection.arm)
                    explorationBudget.commit(selection)
                    buffer.append(prepared)
                    publishBuffer()
                    takeNext()
                } else if valid() { playabilityFailed = true }
                continue
            }
            guard !searched, lastSearch.map({ Date().timeIntervalSince($0) >= 20 }) ?? true else { break }
            searched = true
            lastSearch = Date()
            let library = game?.library ?? []
            let favoriteArtists = library.filter { $0.favorite == true }.map(\.artist)
            let artists = (Array(prefs.artists.suffix(5).reversed()) + Array(favoriteArtists.prefix(5))
                           + Array(prefs.listenedArtists.suffix(2).reversed()))
                .filter { !$0.isEmpty && $0 != "Unknown artist" }
            let seeds = WaveCatalog.publicSeeds(Array(prefs.catalogueArtists.suffix(2)))
            let publicCount = seeds.count + 1
            let includeTelegram = allowBulk && searchMood == .any && WaveTelegram.isEnabled
            let work = WaveSearchWork(sourceCount: publicCount + (includeTelegram ? 1 : 0))
            let forced = manualPage != nil
            let page = manualPage ?? 0
            manualPage = nil
            searchProgress = work.fraction(completedSources: 0)
            let catalog = await WaveCatalog.search(seeds: seeds, mood: searchMood, page: page, refresh: forced) { [weak self] done in
                await self?.receiveSearchProgress(work.fraction(completedSources: done), revision: revision)
            }
            guard valid() else { return }
            if catalog.answered { lastAnsweredPage[searchMood] = page }
            let known = Set(library.map { WaveRanking.identity(title: $0.displayTitle, artist: $0.artist) })
                .union(prefs.recent).union(prefs.saved.keys).union(handled).union(attempted)
                .union(buffer.map { key($0.song) })
            let telegram: [WaveCandidate]?
            if includeTelegram {
                telegram = await WaveTelegram.searchResult(query: artists.first ?? "", mood: searchMood,
                                                          excluding: known.union(prefs.blocked))
                guard valid() else { return }
                receiveSearchProgress(work.fraction(completedSources: publicCount + 1), revision: revision)
            } else { telegram = nil }
            lookupFailed = !catalog.answered || (includeTelegram && telegram == nil)
            familiarArtistKeys = Set(artists.compactMap(WaveTasteFeatureKey.artist))
            adjacentGenreKeys = Set(prefs.genres.compactMap(WaveTasteFeatureKey.genre))
            pool = WaveRanking.rank(catalog.tracks + (telegram ?? []), mood: searchMood, known: known,
                                    blocked: prefs.blocked, preferredArtists: Array(artists.prefix(12)),
                                    preferredGenres: Array(prefs.genres.reversed()), limit: 28, taste: prefs.taste())
            receiveSearchProgress(work.fraction(completedSources: work.sourceCount, ranked: true), revision: revision)
        }
        guard valid() else { return }
        if needsItem && active == nil && buffer.isEmpty {
            loading = false
            wantPlayback = false
            if searched || playabilityFailed {
                let key: String
                if playabilityFailed { key = "Track unavailable" }
                else if lookupFailed { key = "Online source unavailable" }
                else { key = searchMood == .any ? "No new playable tracks" : "No new tracks for this mood" }
                retainedEmptyStatus = L10n.text(key)
                setStatus(retainedEmptyStatus)
            }
            onPlaybackChanged?()
        }
    }

    private func receiveSearchProgress(_ value: Double, revision: UUID) {
        guard entered, fillRevision == revision, value > (searchProgress ?? -1) else { return }
        searchProgress = value
    }

    private func prepare(_ song: WaveCandidate, revision: UUID) async throws -> Prepared {
        let trackID = song.id
        defer {
            if fillRevision == revision, preparation?.trackID == trackID { preparation = nil }
        }
        let asset: AVURLAsset
        var lease: WaveTemporaryFile?
        var digest: String?
        switch song.backend {
        case .audius(let track):
            guard let url = OnlineMusicCatalog.audioURL(track, download: false) else { throw Failure.unavailable }
            preparation = WaveTrackProgress(trackID: trackID, title: song.title, stage: .stream)
            asset = AVURLAsset(url: url)
        case .telegram(let track):
            guard allowBulk, WaveTelegram.isEnabled else { throw Failure.unavailable }
            let available = (try? FileManager.default.temporaryDirectory
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage) ?? 0
            let remaining = Self.bufferLimit - retainedBytes()
            // TDLib may write a managed file and the adapter stages a second copy.
            // Unknown sizes remain eligible, but the transfer has a hard byte ceiling.
            let budget = min(Int64(100 * 1024 * 1024), remaining, max(0, available - Self.spareSpace) / 2)
            guard budget > 0, track.size <= budget else { throw Failure.storage }
            preparation = WaveTrackProgress(trackID: trackID, title: song.title, stage: .verify)
            let staged = try await WaveTelegram.download(track, maximumBytes: budget) { [weak self] stage, fraction in
                guard let self, self.fillRevision == revision, let previous = self.preparation,
                      previous.trackID == trackID else { return }
                let next = WaveTrackProgress(trackID: trackID, title: song.title, stage: stage, fraction: fraction)
                if next.shouldReplace(previous) { self.preparation = next }
            }
            let file = WaveTemporaryFile(staged)
            lease = file
            let bytes = Int64((try? staged.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard bytes > 0, bytes <= remaining, bytes <= Self.bufferLimit - retainedBytes(),
                  allowBulk && WaveTelegram.isEnabled else { throw Failure.storage }
            file.bytes = bytes
            let cancellation = PhononCancellation()
            let hash = try await withTaskCancellationHandler(operation: {
                try await Task.detached(priority: .utility) {
                    try SongLibrary.fingerprint(staged, token: cancellation)
                }.value
            }, onCancel: { cancellation.cancel() })
            try Task.checkCancellation()
            guard !isKnownAudio(hash, bytes: bytes) else { throw Failure.unavailable }
            digest = hash
            asset = AVURLAsset(url: staged)
        }
        guard try await asset.load(.isPlayable) else { throw Failure.unavailable }
        try Task.checkCancellation()
        return Prepared(song: song, asset: asset, file: lease, digest: digest)
    }

    private func isKnownAudio(_ digest: String, bytes: Int64) -> Bool {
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
        let files = (buffer + [active, prior].compactMap { $0 } + Array(savePins.values)).compactMap(\.file)
        var used = Set<URL>()
        return files.filter { used.insert($0.url).inserted }.reduce(0) { $0 + $1.bytes }
    }

    func like() {
        guard let item = active, let game else { return }
        let id = key(item.song)
        let firstLike = prefs.liked.insert(id).inserted
        prefs.liked.insert(item.song.id)
        if firstLike {
            activeExposure?.note(.like)
            prefs.recordTaste(item.song, key: id, signal: .like)
        }
        liked = true
        if !item.song.artist.isEmpty && item.song.artist != "Unknown artist" {
            prefs.artists.removeAll { $0.caseInsensitiveCompare(item.song.artist) == .orderedSame }
            prefs.artists.append(item.song.artist)
            prefs.artists = Array(prefs.artists.suffix(24))
            switch item.song.backend {
            case .audius:
                prefs.catalogueArtists.removeAll { $0.caseInsensitiveCompare(item.song.artist) == .orderedSame }
                prefs.catalogueArtists.append(item.song.artist)
                prefs.catalogueArtists = Array(prefs.catalogueArtists.suffix(12))
            case .telegram:
                break
            }
        }
        if let genre = item.song.genre, !genre.isEmpty {
            prefs.genres.removeAll { $0.caseInsensitiveCompare(genre) == .orderedSame }
            prefs.genres = Array((prefs.genres + [genre]).suffix(12))
        }
        prefs.write()
        refreshPalette()
        guard item.song.canSave else { status = L10n.text("Liked · online only"); return }
        if let saved = prefs.saved[id], game.library.contains(where: { $0.id == saved && $0.unavailable != true }) {
            game.setFavorite(saved, value: true)
            status = L10n.text("Saved for offline")
            return
        }
        guard saveJobs[id] == nil else { return }
        guard saveJobs.count < 2 else { status = L10n.text("Like saved. Try downloading again shortly"); return }
        status = L10n.text("Saving for offline…")
        savePins[id] = item
        saveJobs[id] = Task { [weak self, weak game] in
            guard let self else { return }
            defer {
                self.saving[item.song.id] = nil
                self.saveJobs[id] = nil
                self.savePins[id] = nil
                self.importing.remove(id)
            }
            guard let game else { return }
            do {
                let saved = try await self.save(item, game: game, identity: id)
                self.prefs.saved[id] = saved
                self.prefs.saved[item.song.id] = saved
                self.prefs.write()
                if !self.isBlocked(item.song) { game.setFavorite(saved, value: true) }
                if self.current?.id == item.song.id { self.status = L10n.text("Saved for offline") }
            } catch {
                if !Task.isCancelled, self.current?.id == item.song.id {
                    self.status = L10n.text("Like saved. Tap again to retry download")
                }
            }
        }
    }

    private func save(_ item: Prepared, game: Game, identity: String) async throws -> UUID {
        let file: WaveTemporaryFile
        let source: String
        switch item.song.backend {
        case .telegram:
            guard WaveTelegram.isEnabled, let prepared = item.file else { throw Failure.unavailable }
            file = prepared
            source = "Telegram"
        case .audius(let track):
            guard track.canDownload else { throw Failure.unavailable }
            let trackID = item.song.id
            let title = item.song.title
            saving[trackID] = WaveTrackProgress(trackID: trackID, title: title, stage: .download)
            let url = try await OnlineMusicDownload.fetch(track) { [weak self] fraction in
                await self?.recordSaveProgress(trackID: trackID, title: title, fraction: fraction)
            }
            file = WaveTemporaryFile(url)
            source = "Audius"
        }
        try Task.checkCancellation()
        guard !isBlocked(item.song) else { throw CancellationError() }
        importing.insert(identity)
        saving[item.song.id] = WaveTrackProgress(trackID: item.song.id, title: item.song.title, stage: .importing)
        defer { withExtendedLifetime(file) {} }
        return try await game.importExternalAudio(file.url, title: item.song.title, artist: item.song.artist,
                                                  sourceName: source)
    }

    private func recordSaveProgress(trackID: String, title: String, fraction: Double) {
        // URLSession delegate callbacks may be delivered after cancellation or import.
        guard let previous = saving[trackID], previous.stage == .download,
              fraction.isFinite, (0...1).contains(fraction),
              previous.fraction.map({ fraction > $0 }) ?? true else { return }
        saving[trackID] = WaveTrackProgress(trackID: trackID, title: title, stage: .download, fraction: fraction)
    }

    func dislike() {
        guard let item = active else { return }
        let id = key(item.song)
        activeExposure?.note(.dislike)
        prefs.blocked.insert(id)
        prefs.blocked.insert(item.song.id)
        prefs.liked.remove(id)
        prefs.liked.remove(item.song.id)
        prefs.removeTaste(id)
        prefs.write()
        refreshPalette()
        if !importing.contains(id) { saveJobs[id]?.cancel() }
        buffer.removeAll { isBlocked($0.song) }
        pool.removeAll { isBlocked($0) }
        if let prior, isBlocked(prior.song) { self.prior = nil }
        publishBuffer()
        next()
    }
}

/// Only created for owned staging files returned by download adapters. It is
/// retained by playback, future buffer or an active save, never by the library.
private final class WaveTemporaryFile {
    let url: URL
    var bytes: Int64 = 0
    init(_ url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url) }
}
