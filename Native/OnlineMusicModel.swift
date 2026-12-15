import Foundation
import Combine
import AVFoundation

@MainActor final class OnlineMusicModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var tracks: [OnlineMusicTrack] = []
    @Published private(set) var failed: [OnlineMusicSource] = []
    @Published private(set) var searching = false
    @Published private(set) var downloading = false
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
    @Published private(set) var archiveDownloading = false
    @Published private(set) var archiveProgress: Double?
    @Published private(set) var archiveFailedDownload: String?
    private var archiveSearchTerm = ""
    private var archivePageTask: Task<Void, Never>?
    private var archiveItemTask: Task<Void, Never>?
    private var archiveTransferTask: Task<Void, Never>?
    private var archiveTransferToken = UUID()
    private var archiveQueryToken = UUID()
    private var archiveLoadingPage = 1

    private var searchTask: Task<Void, Never>?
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

    func downloadArchive(_ track: ArchiveRecording, action: @escaping (URL, String?, Data?) async throws -> Void) {
        guard !archiveDownloading, !downloading, track.canImport else { return }
        stopAudio()
        archiveDownloading = true
        archiveProgress = nil
        archiveFailedDownload = nil
        notice = nil
        let token = UUID()
        archiveTransferToken = token
        archiveTransferTask = Task { [weak self] in
            do {
                let url = try await InternetArchiveTransfer.download(track) { [weak self] progress in
                    await MainActor.run {
                        guard let self, self.archiveTransferToken == token else { return }
                        self.archiveProgress = progress
                    }
                }
                defer { try? FileManager.default.removeItem(at: url) }
                try Task.checkCancellation()
                let asset = AVURLAsset(url: url)
                let length = try await asset.load(.duration).seconds
                guard length.isFinite, length > 0 else { throw ArchiveError.invalidMedia }
                async let cover = InternetArchiveTransfer.cover(track.release)
                async let lyrics = InternetArchiveLyrics.shared.lookup(track, audioDuration: length)
                let (lrc, image) = await (lyrics, cover)
                try Task.checkCancellation()
                try await action(url, lrc, image)
                guard let self, !Task.isCancelled, self.archiveTransferToken == token else { return }
                self.notice = "Online track imported"
                self.archiveDownloading = false
            } catch {
                guard let self, !Task.isCancelled, self.archiveTransferToken == token else { return }
                self.notice = "Online import failed"
                self.archiveFailedDownload = track.id
                self.archiveDownloading = false
            }
        }
    }

    func cancelArchiveDownload() {
        archiveTransferToken = UUID()
        archiveTransferTask?.cancel()
        archiveTransferTask = nil
        archiveDownloading = false
        archiveProgress = nil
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

    func importSong(_ track: OnlineMusicTrack, action: @escaping (URL, String, String) async throws -> UUID) {
        guard !downloading, !archiveDownloading else { return }
        stopAudio(); downloading = true; notice = nil
        importTask = Task { [weak self] in
            do {
                let url = try await OnlineMusicDownload.fetch(track)
                defer { try? FileManager.default.removeItem(at: url) }
                try Task.checkCancellation()
                _ = try await action(url, track.title, track.artist)
                guard !Task.isCancelled else { return }
                self?.notice = "Online track imported"
            } catch {
                if !Task.isCancelled { self?.notice = "Online import failed" }
            }
            self?.downloading = false
        }
    }

    func close() {
        searchTask?.cancel(); importTask?.cancel(); searching = false; stopAudio()
        archivePageTask?.cancel(); archiveItemTask?.cancel()
        archiveSearching = false; archiveLoadingItem = nil
        cancelArchiveDownload()
    }
}
