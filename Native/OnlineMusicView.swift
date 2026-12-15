import SwiftUI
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
            do {
                let result = try await OnlineMusicCatalog.search(term)
                guard let self = self, !Task.isCancelled, self.searchGeneration == generation else { return }
                self.tracks = result.tracks; self.failed = result.failed; self.searching = false; self.completed = true
            } catch {
                guard let self = self, !Task.isCancelled, self.searchGeneration == generation else { return }
                self.searching = false; self.notice = "Online search failed"
            }
        }
    }

    func play(_ track: OnlineMusicTrack, pauseLocal: () -> Void) {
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
        searchTask?.cancel(); importTask?.cancel(); stopAudio()
    }
}

@MainActor struct OnlineMusicView: View {
    let accent: Color
    var pauseLocal: () -> Void
    var importTrack: (URL, String, String) async throws -> UUID
    var close: () -> Void
    @StateObject private var model = OnlineMusicModel()
    @State private var filter: OnlineMusicSource?
    @State private var pending: OnlineMusicTrack?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var visible: [OnlineMusicTrack] {
        model.tracks.filter { filter == nil || $0.source == filter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: close) {
                    OfflineGlyph("chevron.left", size: 20).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
                Text(L10n.text("Online music")).font(.system(size: 28, weight: .bold)).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                TextField(L10n.text("Search songs or artists"), text: $model.query)
                    .padding(12).background(SpectrumStyle.surface).submitLabel(.search)
                    .onSubmit { model.search() }
                Button { model.search() } label: {
                    Text(L10n.text("Search")).font(.caption.bold()).padding(.horizontal, 12)
                        .frame(minHeight: 44).foregroundStyle(SpectrumStyle.ink(accent)).background(accent)
                }.buttonStyle(OfflineArtworkPressStyle())
            }
            HStack(spacing: 6) {
                filterButton(nil, title: L10n.text("All"))
                ForEach(OnlineMusicSource.allCases, id: \.self) { source in
                    filterButton(source, title: source.rawValue)
                }
            }
            if model.searching || model.downloading {
                HStack { ProgressView().tint(accent); Text(L10n.text(model.downloading ? "Online downloading" : "Online searching")).font(.caption) }
            }
            if let notice = model.notice { Text(L10n.text(notice)).font(.caption).foregroundStyle(accent) }
            ForEach(model.failed, id: \.self) { source in
                Text(source.rawValue + " · " + L10n.text("Online source unavailable")).font(.caption).foregroundStyle(.secondary)
            }
            if model.completed && visible.isEmpty { Text(L10n.text("Online no results")).font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible) { track in
                        HStack(spacing: 10) {
                            AsyncImage(url: track.artwork) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                OfflineGlyph("play.fill", size: 20).foregroundStyle(.secondary)
                            }.frame(width: 46, height: 46).background(SpectrumStyle.surface).clipped()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title).font(.subheadline.bold()).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(track.source.rawValue).font(.caption2).foregroundStyle(accent)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if track.canStream {
                                Button { model.play(track, pauseLocal: pauseLocal) } label: {
                                    OfflineGlyph(model.playingID == track.id ? "pause.fill" : "play.fill", size: 20).frame(width: 44, height: 44)
                                }.buttonStyle(.plain).accessibilityLabel(L10n.text(model.playingID == track.id ? "Pause" : "Play"))
                            }
                            if track.canDownload {
                                Button { pending = track } label: {
                                    OfflineGlyph("plus.circle", size: 20).frame(width: 44, height: 44)
                                }.buttonStyle(.plain).disabled(model.downloading).accessibilityLabel(L10n.text("Online import"))
                            }
                            if let page = track.page {
                                Button { openURL(page) } label: {
                                    OfflineGlyph("chevron.right", size: 18).frame(width: 44, height: 44)
                                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Online open source"))
                            }
                        }.frame(minHeight: 65).overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
                    }
                    if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.text("Online external search")).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 16)
                        externalButton("YouTube Music", youtube: true)
                        externalButton("SoundCloud", youtube: false)
                    }
                }
            }
        }.padding(16).background(OfflinePlayerPalette.background).foregroundStyle(.white)
            .onDisappear { model.close() }
            .onChange(of: scenePhase) { phase in if phase != .active { model.stopAudio() } }
            .alert(L10n.text("Online import"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { track in
                Button(L10n.text("Cancel"), role: .cancel) { pending = nil }
                Button(L10n.text("Online confirm import")) { model.importSong(track, action: importTrack); pending = nil }
            } message: { _ in Text(L10n.text("Online import permission")) }
    }

    private func filterButton(_ source: OnlineMusicSource?, title: String) -> some View {
        Button { filter = source } label: {
            Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(filter == source ? SpectrumStyle.ink(accent) : .white)
                .frame(maxWidth: .infinity, minHeight: 44).background(filter == source ? accent : OfflinePlayerPalette.surface)
        }.buttonStyle(OfflineArtworkPressStyle())
    }

    private func externalButton(_ title: String, youtube: Bool) -> some View {
        Button {
            if let url = OnlineMusicCatalog.externalSearch(model.query, youtube: youtube) { openURL(url) }
        } label: {
            HStack { Text(title); Spacer(); OfflineGlyph("chevron.right", size: 18) }.frame(minHeight: 44)
        }.buttonStyle(.plain)
    }
}
