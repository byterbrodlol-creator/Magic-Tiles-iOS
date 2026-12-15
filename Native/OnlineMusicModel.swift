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

    func play(_ track: OnlineMusicTrack, pauseLocal: () -> Void) {
        guard !downloading else { return }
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
        guard !downloading else { return }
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
    }
}
