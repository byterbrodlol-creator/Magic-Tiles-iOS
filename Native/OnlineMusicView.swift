import SwiftUI

@MainActor struct OnlineMusicView: View {
    let accent: Color
    @ObservedObject var model: OnlineMusicModel
    let searchText: String
    var pauseLocal: () -> Void
    var importTrack: (URL, String, String, OnlineImportPlacement) async throws -> UUID
    var openTelegram: (() -> Void)?
    var archivePlayback: (ArchiveRecording) -> Void
    var archiveImport: (ArchiveRecording, URL, String?, Data?, OnlineImportPlacement) async throws -> Void
    var embedded: Bool = false
    @State private var filter: OnlineMusicSource?
    @State private var pending: OnlineMusicTrack?
    @State private var archiveOnly = false
    @State private var pendingArchive: ArchiveRecording?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var visible: [OnlineMusicTrack] {
        model.tracks.filter { filter == nil || $0.source == filter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                filterButton(nil, title: L10n.text("All"))
                ForEach(OnlineMusicSource.allCases, id: \.self) { source in
                    filterButton(source, title: source.rawValue)
                }
                Button { archiveOnly = true; filter = nil } label: {
                    filterLabel(L10n.text("Archive filter"), selected: archiveOnly)
                }.buttonStyle(OfflineArtworkPressStyle())
            }
            transferStatus
            if let openTelegram {
                Button(action: openTelegram) {
                    HStack(spacing: 8) {
                        TelegramVectorIcon(glyph: .plane, size: 20)
                        Text(L10n.text("Online Telegram optional")).font(.system(size: 13, weight: .bold))
                        Spacer()
                        OfflineGlyph("chevron.right", size: 18)
                    }.padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(accent)
            }
            if model.searching {
                HStack { ProgressView().tint(accent); Text(L10n.text("Online searching")).font(.caption) }
            }
            if let notice = model.notice { Text(L10n.text(notice)).font(.caption).foregroundStyle(accent) }
            ForEach(model.failed, id: \.self) { source in
                Text(source.rawValue + " · " + L10n.text("Online source unavailable")).font(.caption).foregroundStyle(.secondary)
            }
            if !archiveOnly && model.completed && visible.isEmpty && (filter != nil || (!model.archiveSearching && model.archiveReleases.isEmpty)) { Text(L10n.text("Online no results")).font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !archiveOnly { nativeResults }
                    if archiveOnly || filter == nil {
                        InternetArchiveResults(model: model, accent: accent, playback: { track in
                            model.stopAudio()
                            archivePlayback(track)
                        }, download: { pendingArchive = $0 })
                    }
                    if !archiveOnly && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.text("Online external search")).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 16)
                        if model.failed.contains(.saavn), filter != .audius,
                           let url = OnlineMusicCatalog.safeURL("https://www.jiosaavn.com/", host: "jiosaavn.com") {
                            Button {
                                model.stopAudio()
                                openURL(url)
                            } label: {
                                HStack { Text(L10n.text("Online open JioSaavn")); Spacer(); OfflineGlyph("chevron.right", size: 18) }
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        externalButton("YouTube Music", youtube: true)
                        externalButton("SoundCloud", youtube: false)
                    }
                }
            }
        }.foregroundStyle(OfflinePlayerPalette.text)
            .onDisappear { if embedded { model.stopAudio() } else { model.close() } }
            .onChange(of: scenePhase) { phase in if phase != .active { model.stopAudio() } }
            .alert(L10n.text("Online import"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { track in
                Button(L10n.text("Cancel"), role: .cancel) { pending = nil }
                Button(L10n.text("Online confirm import")) { confirm(track, placement: .library) }
                Button(L10n.text("Online imported add to queue")) { confirm(track, placement: .queue) }
                Button(L10n.text("Online imported play next")) { confirm(track, placement: .next) }
            } message: { _ in Text(L10n.text("Online import permission")) }
            .confirmationDialog(L10n.text("Online import"), isPresented: Binding(get: { pendingArchive != nil }, set: { if !$0 { pendingArchive = nil } }), titleVisibility: .visible, presenting: pendingArchive) { track in
                Button(L10n.text("Online confirm import")) { startArchive(track, placement: .library) }
                Button(L10n.text("Online imported add to queue")) { startArchive(track, placement: .queue) }
                Button(L10n.text("Online imported play next")) { startArchive(track, placement: .next) }
                Button(L10n.text("Cancel"), role: .cancel) { pendingArchive = nil }
            } message: { _ in Text(L10n.text("Online import permission")) }
    }

    @ViewBuilder private var transferStatus: some View {
        if let item = model.transfer {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.source.title).font(.subheadline.bold()).lineLimit(1)
                    switch item.phase {
                    case .transferring:
                        Text(L10n.text("Downloading")).font(.caption)
                        if let value = item.progress {
                            ProgressView(value: value).tint(accent)
                        } else {
                            ProgressView().tint(accent)
                        }
                    case .importing:
                        Text(L10n.text("Online downloading")).font(.caption)
                    case .completed: Text(L10n.text("Online track imported")).font(.caption)
                    case .failed: Text(L10n.text("Online import failed")).font(.caption)
                    case .cancelled: Text(L10n.text("Online download cancelled")).font(.caption)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if item.phase == .transferring {
                    Button(L10n.text("Cancel"), action: model.cancelDownload).frame(minHeight: 44)
                } else if item.phase == .failed || item.phase == .cancelled {
                    Button(L10n.text("Archive retry")) {
                        start(item.source, placement: item.placement)
                    }.frame(minHeight: 44)
                }
            }.tint(accent).padding(.horizontal, 8).frame(minHeight: 56)
                .background(OfflinePlayerPalette.surface)
        }
    }

    private var nativeResults: some View {
        ForEach(visible) { track in
            HStack(spacing: 10) {
                AsyncImage(url: track.artwork) { image in image.resizable().scaledToFill() } placeholder: {
                    OfflineGlyph("music.note", size: 20).foregroundStyle(.secondary)
                }.frame(width: 46, height: 46).background(SpectrumStyle.surface).clipped()
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.subheadline.bold()).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(track.source.rawValue).font(.caption2).foregroundStyle(accent)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if track.canStream {
                    Button { model.play(track, pauseLocal: pauseLocal) } label: {
                        OfflineGlyph(model.playingID == track.id ? "pause.fill" : "play.fill", size: 20).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).disabled(model.downloading || model.archiveDownloading)
                        .accessibilityLabel(L10n.text(model.playingID == track.id ? "Pause" : "Play"))
                }
                if track.canDownload {
                    Button { pending = track } label: {
                        OfflineGlyph("plus.circle", size: 20).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).disabled(model.downloading || model.archiveDownloading).accessibilityLabel(L10n.text("Online import"))
                }
                if let page = track.page {
                    Button { openURL(page) } label: {
                        OfflineGlyph("chevron.right", size: 18).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text("Online open source"))
                }
            }.frame(minHeight: 65).overlay(alignment: .bottom) {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            }
        }
    }

    private func startArchive(_ track: ArchiveRecording, placement: OnlineImportPlacement) {
        pendingArchive = nil
        start(.archive(track), placement: placement)
    }

    private func confirm(_ track: OnlineMusicTrack, placement: OnlineImportPlacement) {
        pending = nil
        start(.catalog(track), placement: placement)
    }

    private func start(_ source: OnlineMusicModel.Source, placement: OnlineImportPlacement) {
        model.startDownload(source, placement: placement) { [archiveImport, importTrack] url, lrc, cover in
            switch source {
            case .archive(let song): try await archiveImport(song, url, lrc, cover, placement)
            case .catalog(let song): _ = try await importTrack(url, song.title, song.artist, placement)
            }
        }
    }

    private func filterButton(_ source: OnlineMusicSource?, title: String) -> some View {
        Button { archiveOnly = false; filter = source } label: {
            filterLabel(title, selected: !archiveOnly && filter == source)
        }.buttonStyle(OfflineArtworkPressStyle())
    }

    private func filterLabel(_ title: String, selected: Bool) -> some View {
        Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(selected ? SpectrumStyle.ink(accent) : .white)
            .frame(maxWidth: .infinity, minHeight: 44).background(selected ? accent : OfflinePlayerPalette.surface)
            .contentShape(Rectangle())
    }

    private func externalButton(_ title: String, youtube: Bool) -> some View {
        Button {
            if let url = OnlineMusicCatalog.externalSearch(searchText, youtube: youtube) { model.stopAudio(); openURL(url) }
        } label: {
            HStack { Text(title); Spacer(); OfflineGlyph("chevron.right", size: 18) }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

enum OnlineImportPlacement: Equatable { case library, queue, next }
