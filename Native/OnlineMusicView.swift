import SwiftUI

@MainActor struct OnlineMusicView: View {
    @Environment(\.musicAppearance) private var skin
    let accent: Color
    @ObservedObject var model: OnlineMusicModel
    let searchText: String
    var pauseLocal: () -> Void
    var importTrack: (URL, String, String, OnlineImportPlacement) async throws -> UUID
    var openTelegram: (() -> Void)?
    var archivePlayback: (ArchiveRecording) -> Void
    var archiveImport: (ArchiveRecording, URL, String?, Data?, OnlineImportPlacement) async throws -> Void
    var embedded: Bool = false
    @State private var pendingArchive: ArchiveRecording?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
            if let notice = model.notice { Text(L10n.text(notice)).font(.caption).foregroundStyle(accent) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    InternetArchiveResults(model: model, accent: accent, playback: { track in
                        model.stopAudio()
                        archivePlayback(track)
                    }, download: { pendingArchive = $0 })
                }
            }
        }.foregroundStyle(OfflinePlayerPalette.text)
            .onDisappear { if embedded { model.stopAudio() } else { model.close() } }
            .onChange(of: scenePhase) { phase in if phase != .active { model.stopAudio() } }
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
                        if case .archive(let recording) = item.source { startArchive(recording, placement: item.placement) }
                    }.frame(minHeight: 44)
                }
            }.tint(accent).padding(.horizontal, 8).frame(minHeight: 56)
                .background(OfflinePlayerPalette.surface).clipShape(RoundedRectangle(cornerRadius: skin.apple ? 14 : 0))
        }
    }

    private func startArchive(_ track: ArchiveRecording, placement: OnlineImportPlacement) {
        pendingArchive = nil
        model.startDownload(.archive(track), placement: placement) { [archiveImport] url, lrc, cover in
            try await archiveImport(track, url, lrc, cover, placement)
        }
    }

}

enum OnlineImportPlacement: Equatable { case library, queue, next }
