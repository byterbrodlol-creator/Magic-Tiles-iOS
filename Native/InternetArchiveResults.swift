import SwiftUI

@MainActor struct InternetArchiveResults: View {
    @ObservedObject var model: OnlineMusicModel
    let accent: Color
    var playback: (ArchiveRecording) -> Void
    var download: (ArchiveRecording) -> Void

    var body: some View {
        if model.archiveSearching { ProgressView().tint(accent).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
        if model.archiveFailed {
            HStack {
                Text("Internet Archive · " + L10n.text("Online source unavailable")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("Archive retry"), action: model.retryArchivePage).frame(minHeight: 44).foregroundStyle(accent)
            }
        }
        if model.archiveCompleted && !model.archiveSearching && model.archiveReleases.isEmpty && !model.archiveFailed {
            Text("Internet Archive · " + L10n.text("Online no results")).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(model.archiveReleases) { release in
            Button {
                model.toggleArchive(release)
            } label: {
                HStack(spacing: 8) {
                    ArchiveRemoteArtwork(url: release.artwork, size: 37)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(release.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                        Text(release.artist.isEmpty ? "Internet Archive" : release.artist + " · Internet Archive")
                            .font(.system(size: 11)).lineLimit(1).foregroundStyle(OfflinePlayerPalette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    OfflineGlyph("chevron.down", size: 20).frame(width: 44, height: 44)
                        .rotationEffect(.degrees(model.archiveOpen == release.id ? 180 : 0))
                }.frame(minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(OfflineArtworkPressStyle()).overlay(alignment: .bottom) {
                Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
            }
            if model.archiveOpen == release.id {
                if model.archiveLoadingItem == release.id {
                    ProgressView().tint(accent).padding(10)
                } else if model.archiveErrorItem == release.id {
                    Button(L10n.text("Archive retry")) { model.retryArchiveItem(release) }
                        .frame(minHeight: 44).foregroundStyle(accent)
                } else if let rows = model.archiveResults[release.id] {
                    if rows.isEmpty { Text(L10n.text("Archive no compatible files")).font(.caption).foregroundStyle(.secondary).padding(10) }
                    ForEach(rows) { track in row(track) }
                    HStack {
                        Link(L10n.text("Online open source"), destination: release.page)
                        if let license = rows.first(where: { $0.license != nil })?.license {
                            Spacer()
                            Link(L10n.text("Archive license"), destination: license)
                        }
                    }.font(.caption.weight(.semibold)).foregroundStyle(accent).frame(minHeight: 44)
                }
            }
        }
        if model.archiveNextPage != nil && !model.archiveSearching && !model.archiveFailed {
            Button(L10n.text("Archive more results"), action: model.moreArchive)
                .frame(minHeight: 44).foregroundStyle(accent)
        }
    }

    private func row(_ track: ArchiveRecording) -> some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text([track.artist, track.format.uppercased(), track.duration.map(OfflinePlayerSeek.format) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(OfflinePlayerPalette.muted).lineLimit(1)
                if track.canStream && !track.canImport { Text(L10n.text("Archive streaming only")).font(.caption2).foregroundStyle(.secondary) }
                if !track.canStream { Text(L10n.text("Archive permission unverified")).font(.caption2).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if track.canStream {
                Button { playback(track) } label: {
                    OfflineGlyph("play.fill", size: 20).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel(L10n.text("Play")).disabled(model.archiveDownloading || model.downloading)
            }
            if track.canImport {
                Button { download(track) } label: {
                    OfflineGlyph("plus", size: 18).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                 .accessibilityLabel(L10n.text("Online import")).disabled(model.archiveDownloading || model.downloading)
            }
        }.padding(.leading, 14).frame(minHeight: 52)
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
    }
}
