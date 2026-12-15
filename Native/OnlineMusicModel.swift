import Foundation
import Combine
import AVFoundation

@MainActor final class OnlineMusicModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var tracks: [OnlineMusicTrack] = []
    @Published private(set) var failed: [OnlineMusicSource] = []
    @Published private(set) var searching = false
    enum Source {
        case archive(ArchiveRecording), catalog(OnlineMusicTrack)
        var title: String {
            switch self {
            case .archive(let song): return song.title
            case .catalog(let song): return song.title
            }
        }
    }
    struct Transfer {
        let source: Source
        let placement: OnlineImportPlacement
        var state = OnlineTransferState()
        var phase: OnlineTransferState.Phase { state.phase }
        var progress: Double? { state.progress }
    }
    @Published private(set) var transfer: Transfer?
    var downloading: Bool { transfer?.phase == .transferring || transfer?.phase == .importing }
    var archiveDownloading: Bool {
        if case .archive? = transfer?.source { return downloading }
        return false
    }
    @Published private(set) var completed = false
    @Published private(set) var notice: String?
    @Published private(set) var playingID: String?
    @Published private(set) var archiveReleases: [ArchiveRelease] = []
    @Published private(set) var archiveResults: [String: [ArchiveRecording]] = [:]
    @Published private(set) var archiveOpen: String?
    @Published private(set) var archiveLoadingItem: String?
    @Published private(set) var archiveErrorItem: String?
    @Published private(set) var archiveSearching = false
    @Published private(set) var archiveFailed = false
    @Published private(set) var archiveCompleted = false
    @Published private(set) var archiveNextPage: Int?
    private var archiveSearchTerm = ""
    private var archivePageTask: Task<Void, Never>?
    private var archiveItemTask: Task<Void, Never>?
    private var archiveQueryToken = UUID()
    private var archiveLoadingPage = 1

    private var searchTask: Task<Void, Never>?
    private var transferToken = UUID()
    private var importTask: Task<Void, Never>?
    private var searchGeneration = UUID()
    private var audio: AVPlayer?
    private var playbackObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    func search() {
        searchTask?.cancel()
        let generation = UUID()
        searchGeneration = generation
        let term = query
        resetArchive(term)
        tracks = []; failed = []; notice = nil; completed = false
        searching = !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard searching else { return }
        searchTask = Task { [weak self] in
            await withTaskGroup(of: (OnlineMusicSource, OnlineMusicBatch?).self) { group in
                for source in OnlineMusicSource.allCases {
                    group.addTask { (source, try? await OnlineMusicCatalog.search(term, sources: [source])) }
                }
                var bySource: [OnlineMusicSource: [OnlineMusicTrack]] = [:]
                for await (source, batch) in group {
                    guard let self, !Task.isCancelled, self.searchGeneration == generation else {
                        group.cancelAll()
                        return
                    }
                    if let batch, batch.failed.isEmpty { bySource[source] = batch.tracks }
                    else { self.failed.append(source) }
                    self.tracks = (0..<25).flatMap { index in
                        OnlineMusicSource.allCases.compactMap { source in
                            let tracks = bySource[source] ?? []
                            return tracks.indices.contains(index) ? tracks[index] : nil
                        }
                    }
                }
            }
            guard let self, !Task.isCancelled, self.searchGeneration == generation else { return }
            self.searching = false
            self.completed = true
        }
    }

    private func resetArchive(_ term: String) {
        archiveQueryToken = UUID()
        archivePageTask?.cancel()
        archiveItemTask?.cancel()
        archiveSearchTerm = term
        archiveReleases = []; archiveResults = [:]; archiveOpen = nil
        archiveLoadingItem = nil; archiveErrorItem = nil
        archiveNextPage = nil; archiveFailed = false; archiveSearching = false; archiveCompleted = false
        if InternetArchiveCatalog.searchURL(term, page: 1) != nil { loadArchivePage(1) }
    }

    private func loadArchivePage(_ page: Int) {
        guard !archiveSearching else { return }
        archiveLoadingPage = page
        archiveSearching = true
        archiveFailed = false
        let term = archiveSearchTerm, token = archiveQueryToken
        archivePageTask = Task { [weak self] in
            do {
                let batch = try await InternetArchiveCatalog.shared.search(term, page: page)
                guard let self, !Task.isCancelled, self.archiveQueryToken == token else { return }
                var existing = Set(self.archiveReleases.map(\.id))
                self.archiveReleases += batch.releases.filter { existing.insert($0.id).inserted }
                self.archiveNextPage = batch.next
                self.archiveCompleted = true
                self.archiveSearching = false
            } catch {
                guard let self, !Task.isCancelled, self.archiveQueryToken == token else { return }
                self.archiveFailed = true
                self.archiveSearching = false
            }
        }
    }

    func moreArchive() { if let page = archiveNextPage { loadArchivePage(page) } }
    func retryArchivePage() { if InternetArchiveCatalog.searchURL(archiveSearchTerm, page: archiveLoadingPage) != nil { loadArchivePage(archiveLoadingPage) } }

    func toggleArchive(_ release: ArchiveRelease) {
        archiveItemTask?.cancel()
        archiveLoadingItem = nil
        archiveErrorItem = nil
        if archiveOpen == release.id { archiveOpen = nil; return }
        archiveOpen = release.id
        if archiveResults[release.id] != nil { return }
        archiveLoadingItem = release.id
        let token = archiveQueryToken
        archiveItemTask = Task { [weak self] in
            do {
                let tracks = try await InternetArchiveCatalog.shared.recordings(in: release)
                guard let self, !Task.isCancelled, self.archiveOpen == release.id, self.archiveQueryToken == token else { return }
                self.archiveResults[release.id] = tracks
                self.archiveLoadingItem = nil
            } catch {
                guard let self, !Task.isCancelled, self.archiveOpen == release.id, self.archiveQueryToken == token else { return }
                self.archiveErrorItem = release.id
                self.archiveLoadingItem = nil
            }
        }
    }

    func retryArchiveItem(_ release: ArchiveRelease) {
        archiveOpen = nil
        toggleArchive(release)
    }

    func startDownload(_ source: Source, placement: OnlineImportPlacement,
                       importFile: @escaping (URL, String?, Data?) async throws -> Void) {
        guard !downloading else { return }
        switch source {
        case .archive(let song): guard song.canImport else { return }
        case .catalog(let song): guard song.canDownload else { return }
        }
        stopAudio()
        notice = nil
        transfer = Transfer(source: source, placement: placement)
        let token = UUID()
        transferToken = token
        let progress: @Sendable (Double) async -> Void = { [weak self] value in
            await self?.updateProgress(value, token: token)
        }
        importTask = Task { [weak self] in
            do {
                let url: URL
                switch source {
                case .archive(let song):
                    url = try await InternetArchiveTransfer.download(song) { value in
                        if let fraction = value { await progress(fraction) }
                    }
                case .catalog(let song):
                    url = try await OnlineMusicDownload.fetch(song, progress: progress)
                }
                defer { try? FileManager.default.removeItem(at: url) }
                try Task.checkCancellation()
                var lyrics: String?
                var artwork: Data?
                if case .archive(let song) = source {
                    let length = try await AVURLAsset(url: url).load(.duration).seconds
                    guard length.isFinite, length > 0 else { throw ArchiveError.invalidMedia }
                    async let cover = InternetArchiveTransfer.cover(song.release)
                    async let lrc = InternetArchiveLyrics.shared.lookup(song, audioDuration: length)
                    (lyrics, artwork) = await (lrc, cover)
                }
                try Task.checkCancellation()
                guard let self, self.transferToken == token else { return }
                // Once the library transaction starts, cancellation could cause a duplicate retry.
                self.transfer?.state.beginImport()
                try await importFile(url, lyrics, artwork)
                self.transfer?.state.succeed()
            } catch {
                guard let self, self.transferToken == token else { return }
                self.transfer?.state.fail()
            }
        }
    }

    private func updateProgress(_ value: Double, token: UUID) {
        guard transferToken == token, var next = transfer else { return }
        next.state.report(value)
        if next.progress != transfer?.progress { transfer = next }
    }

    func cancelDownload() {
        guard transfer?.phase == .transferring else { return }
        transferToken = UUID()
        importTask?.cancel()
        importTask = nil
        transfer?.state.cancel()
    }

    func play(_ track: OnlineMusicTrack, pauseLocal: () -> Void) {
        guard !downloading, !archiveDownloading else { return }
        if playingID == track.id { stopAudio(); return }
        stopAudio()
        guard let url = OnlineMusicCatalog.audioURL(track, download: false) else { return }
        pauseLocal()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { notice = "Online playback failed"; return }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        audio = player; playingID = track.id
        playbackObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self = self, self.audio?.currentItem === item else { return }
                self.stopAudio(); self.notice = "Online playback failed"
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.audio?.currentItem === item else { return }
                self.stopAudio()
            }
        }
        player.play()
    }

    func stopAudio() {
        audio?.pause(); audio = nil; playingID = nil
        playbackObservation = nil
        if let observer = endObserver { NotificationCenter.default.removeObserver(observer) }
        endObserver = nil
    }

    func close() {
        searchTask?.cancel(); searching = false; stopAudio()
        archivePageTask?.cancel(); archiveItemTask?.cancel()
        archiveSearching = false; archiveLoadingItem = nil
        cancelDownload()
    }
}
