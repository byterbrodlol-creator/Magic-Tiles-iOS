#if SPOTIFY_EDITION && SPOTIFY_NATIVE_TEST
import SwiftUI
import AVFoundation

/// Single-track device validation using the same Spectrum controls.
/// The provider's actual playback events determine UI state.
@MainActor private final class SpotifyNativeTestPlayback: ObservableObject {
    @Published private(set) var phase: NativeProbe.Phase = .idle
    @Published private(set) var position: Double = 0
    @Published private(set) var track: SpotifyLibraryAccess.Entry?
    private let engine = NativeProbe()
    private var ownsSession = false
    var available: Bool { [.idle, .ended, .failed, .stopped].contains(phase) }
    var playing: Bool { phase == .playing }
    func start(_ entry: SpotifyLibraryAccess.Entry, access: SpotifyLibraryAccess, stopLocal: () -> Void) {
        guard available else { return }
        stopLocal()
        stop()
        track = entry
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            ownsSession = true
            guard access.startAuthorizedPlayback(entry, using: engine) else {
                stop(); track = entry; phase = .failed; return
            }
            phase = .connecting
        } catch { stop(); track = entry; phase = .failed }
    }
    func refresh() {
        guard track != nil, !available else { return }
        let state = engine.snapshot
        position = state.position
        phase = state.phase
        if available {
            engine.stop()
            releaseSession()
        }
    }
    func toggle() {
        if phase == .playing { _ = engine.pause() }
        else if phase == .paused { _ = engine.resume() }
    }
    func seek(_ seconds: Double) {
        guard phase == .playing || phase == .paused else { return }
        _ = engine.seek(seconds)
    }
    func pause() { if phase == .playing { _ = engine.pause() } }
    func stop() {
        engine.stop()
        track = nil; position = 0; phase = .idle
        releaseSession()
    }
    private func releaseSession() {
        if ownsSession {
            ownsSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

@MainActor struct SpotifyLibraryView: View {
    @StateObject private var access = SpotifyLibraryAccess()
    @StateObject private var playback = SpotifyNativeTestPlayback()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var clientID = ""
    @State private var authorized = false
    @State private var query = ""
    @State private var seekValue: Double = 0
    @State private var seeking = false
    let accent: Color
    let beforeOpeningSpotify: () -> Void
    private let green = Color(red: 0.114, green: 0.725, blue: 0.329)
    private var visible: [SpotifyLibraryAccess.Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? access.entries : access.entries.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
    }
    private var status: String {
        switch playback.phase {
        case .idle: return L10n.text("Spotify native idle")
        case .connecting: return L10n.text("Spotify native connecting")
        case .loading: return L10n.text("Spotify native loading")
        case .playing: return L10n.text("Spotify native playing")
        case .paused: return L10n.text("Pause")
        case .ended, .stopped: return L10n.text("Spotify native ended")
        case .failed: return L10n.text("Spotify native failed")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Label(L10n.text("Offline back to player"), systemImage: "chevron.left").font(.subheadline.bold()).frame(minHeight: 44)
                }.buttonStyle(.plain)
                Spacer()
                Text("Spotify").font(.system(size: 26, weight: .heavy)).italic().foregroundStyle(green)
            }
            Text(L10n.text("Spotify native test")).font(.caption.bold()).foregroundStyle(.secondary)
            if access.connected {
                HStack {
                    Text(L10n.text("Favorites")).font(.title2.bold()).italic()
                    Spacer()
                    Button(L10n.text("Spotify disconnect")) { playback.stop(); access.disconnect() }.font(.caption.bold())
                }
                TextField(L10n.text("Search songs or artists"), text: $query).padding(12).background(SpectrumStyle.surface)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { entry in
                            Button {
                                playback.start(entry, access: access, stopLocal: beforeOpeningSpotify)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "music.note").frame(width: 44, height: 44).background(SpectrumStyle.surface)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.title).font(.subheadline.bold()).lineLimit(1)
                                        Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: playback.track?.id == entry.id && playback.playing ? "waveform" : "play.fill").foregroundStyle(green)
                                }.frame(minHeight: 68).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!playback.available)
                                .modifier(SpectrumLibraryScrollMotion())
                        }
                        if access.hasMore {
                            Button(L10n.text("Spotify more")) { access.loadMore() }.padding(12).disabled(access.busy)
                        }
                    }
                }
                if let track = playback.track { transport(track) }
            } else {
                Text(L10n.text("Spotify native setup")).font(.subheadline).foregroundStyle(.secondary)
                TextField("Client ID", text: $clientID).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(SpectrumStyle.surface)
                Text(SpotifyLibraryAccess.redirect).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                Toggle(L10n.text("Spotify native permission"), isOn: $authorized).tint(green)
                Button {
                    access.connect(testClientID: clientID)
                } label: {
                    Text(L10n.text("Spotify connect")).font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 48).background(green).foregroundStyle(.black)
                }.buttonStyle(.plain).disabled(!authorized || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || access.busy)
                Spacer()
            }
            if access.busy { ProgressView().frame(maxWidth: .infinity) }
            if access.failed { Text(L10n.text("Spotify connection failed")).font(.caption).foregroundStyle(.secondary) }
        }.padding(16).background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
            .preferredColorScheme(.dark)
            .task {
                while !Task.isCancelled {
                    playback.refresh()
                    if !seeking { seekValue = playback.position }
                    do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                }
            }
            .onChange(of: access.connected) { connected in if !connected { playback.stop() } }
            .onChange(of: scenePhase) { phase in if phase != .active { playback.pause() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in playback.pause() }
            .onDisappear { playback.stop(); access.disconnect() }
    }
    private func transport(_ track: SpotifyLibraryAccess.Entry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.system(size: 24, weight: .heavy)).italic().lineLimit(1)
                    Text(track.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "music.note").font(.title2).foregroundStyle(green)
                    .frame(width: 58, height: 58).background(SpectrumStyle.surface)
            }
            if track.duration > 0 {
                Slider(value: Binding(get: { min(track.duration, max(0, seekValue)) }, set: { seekValue = $0 }),
                       in: 0...track.duration, onEditingChanged: { editing in
                    seeking = editing
                    if !editing { playback.seek(seekValue) }
                }).tint(accent).disabled(playback.phase != .playing && playback.phase != .paused)
            }
            HStack {
                Text(format(playback.position)).monospacedDigit()
                Spacer()
                Text(format(track.duration)).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(status).font(.caption).foregroundStyle(playback.phase == .failed ? Color.orange : .secondary)
                Spacer()
                Button {
                    playback.toggle()
                } label: {
                    ZStack {
                        SpectrumSlant(left: 0.15, right: 0.15).fill(accent)
                        if playback.phase == .connecting || playback.phase == .loading {
                            ProgressView().tint(SpectrumStyle.ink(accent))
                        } else {
                            Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 26, weight: .bold)).foregroundStyle(SpectrumStyle.ink(accent))
                        }
                    }.frame(width: 82, height: 54)
                }.buttonStyle(.plain).disabled(playback.phase != .playing && playback.phase != .paused)
                    .accessibilityLabel(L10n.text(playback.playing ? "Pause" : "Play"))
            }
        }.padding(12).background(SpectrumStyle.surface)
    }
    private func format(_ seconds: Double) -> String {
        let whole = Int(max(0, min(seconds.isFinite ? seconds : 0, 360000)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
#endif
