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
    @State private var pendingArchive: ArchiveRecording?
    @State private var lastArchive: ArchiveRecording?
    @State private var lastPlacement: OnlineImportPlacement = .library
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            archiveTransferStatus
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
            .onDisappear { model.close() }
            .onChange(of: scenePhase) { phase in if phase != .active { model.stopAudio() } }
            .confirmationDialog(L10n.text("Online import"), isPresented: Binding(get: { pendingArchive != nil }, set: { if !$0 { pendingArchive = nil } }), titleVisibility: .visible, presenting: pendingArchive) { track in
                Button(L10n.text("Online confirm import")) { startArchive(track, placement: .library) }
                Button(L10n.text("Online imported add to queue")) { startArchive(track, placement: .queue) }
                Button(L10n.text("Online imported play next")) { startArchive(track, placement: .next) }
                Button(L10n.text("Cancel"), role: .cancel) { pendingArchive = nil }
            } message: { _ in Text(L10n.text("Online import permission")) }
    }

    private var archiveTransferStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.archiveDownloading {
                HStack {
                    if let progress = model.archiveProgress { ProgressView(value: progress).tint(accent) }
                    else { ProgressView().tint(accent) }
                    Text(L10n.text("Online downloading")).font(.caption)
                    Spacer(minLength: 2)
                    Button(L10n.text("Cancel"), action: model.cancelArchiveDownload).frame(minHeight: 44)
                }
            } else if let track = lastArchive, model.archiveFailedDownload == track.id {
                Button(L10n.text("Archive retry"), action: { startArchive(track, placement: lastPlacement) })
                    .frame(minHeight: 44).foregroundStyle(accent)
            }
        }
    }

    private func startArchive(_ track: ArchiveRecording, placement: OnlineImportPlacement) {
        pendingArchive = nil
        lastArchive = track
        lastPlacement = placement
        model.downloadArchive(track) { url, lrc, cover in try await archiveImport(track, url, lrc, cover, placement) }
    }


}

enum OnlineImportPlacement: Equatable { case library, queue, next }
