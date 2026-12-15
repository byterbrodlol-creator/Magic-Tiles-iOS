import SwiftUI
import UniformTypeIdentifiers

@MainActor struct OfflinePlayerLibrary: View {
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var addOnly = false
    var vinyl = false
    var vinylStyle = false
    var close: () -> Void
    @State private var online = false
    @State private var query = ""
    @State private var filter = 0
    @State private var playlist: UUID?
    @State private var dragged: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var tracks: [SavedTrack] {
        let lookup = Dictionary(uniqueKeysWithValues: game.library.map { ($0.id, $0) })
        let ids = player.queue.order
        let source = ids.compactMap { lookup[$0] }
        let matches = LibrarySelection.tracks(in: source, playlists: game.playlists, query: query,
            filter: filter == 1 ? "Favorites" : "All", sort: "Recent", playlistFilter: filter == 2 ? playlist : nil)
        let valid = Set(matches.map(\.id))
        return source.filter { valid.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: close) {
                HStack(spacing: 6) { OfflineGlyph("chevron.left", size: 18); Text(L10n.text("Offline back to player")).font(.subheadline.bold()) }.frame(minHeight: 44)
            }.buttonStyle(.plain).padding(.horizontal, 16)
            HStack {
                Text(L10n.text(addOnly ? "Offline add to queue" : "MUSIC LIBRARY"))
                    .font(vinylStyle ? .system(size: 30, weight: .bold) : .system(size: 30, weight: .heavy).italic()).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                Button { online = true } label: {
                    Text(L10n.text("Online music")).font(.caption.bold()).foregroundStyle(SpectrumStyle.ink(accent))
                        .padding(.horizontal, 12).frame(minHeight: 44).background(accent)
                }.buttonStyle(OfflineArtworkPressStyle())
            }.padding(.horizontal, 16)
            TextField(L10n.text("Search songs or artists"), text: $query)
                .padding(12).background(SpectrumStyle.surface).padding(.horizontal, 16)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Button { filter = i; playlist = nil } label: {
                        Text(L10n.text(["All", "Favorites", "Playlists"][i])).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(filter == i ? SpectrumStyle.ink(accent) : .white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(filter == i ? accent : OfflinePlayerPalette.surface)
                    }.buttonStyle(OfflineArtworkPressStyle())
                }
            }.padding(.horizontal, 16)
            if filter == 2 {
                Menu {
                    ForEach(game.playlists) { list in Button(list.name) { playlist = list.id } }
                } label: {
                    HStack { Text(game.playlists.first(where: { $0.id == playlist })?.name ?? L10n.text("Playlists")); Spacer(); OfflineGlyph("chevron.down", size: 18) }
                        .padding(12).background(SpectrumStyle.surface)
                }.padding(.horizontal, 16)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tracks) { track in
                        OfflineTrackRow(track: track, current: track.id == player.queue.current, accent: accent, vinylOpen: vinyl && player.artworkPlaying && track.id == player.queue.current,
                            select: {
                                if addOnly { player.enqueue(track.id) }
                                else if track.id == player.queue.current { player.toggle() }
                                else { player.select(track.id, source: tracks.map(\.id)) }
                            },
                            trailing: { if addOnly { player.enqueue(track.id) } else { game.toggleFavorite(track) } },
                            trailingIcon: addOnly ? "plus.circle" : (track.favorite == true ? "heart.fill" : "heart"),
                            trailingLabel: addOnly ? "Offline add to queue" : (track.favorite == true ? "Remove from favorites" : "Add to favorites"),
                            favorite: track.favorite == true && !addOnly)
                        .onDrag {
                            dragged = track.id
                            return NSItemProvider(object: track.id.uuidString as NSString)
                        }
                        .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: track.id, dragged: $dragged, move: { id, target in
                            let visible = OfflineQueue.moving(tracks.map(\.id), id: id, before: target)
                            withAnimation(reduced ? nil : .easeOut(duration: 0.18)) {
                                player.reorder(OfflineQueue.replacingVisible(player.queue.order, with: visible))
                            }
                        }))
                    }
                }.padding(.horizontal, 16)
            }
            if let current = player.track {
                HStack(spacing: 8) {
                    Button(action: close) {
                        HStack(spacing: 8) {
                            OfflineVinylThumbnail(track: current, size: 44, accent: accent, opened: vinyl && player.artworkPlaying)
                            VStack(alignment: .leading) {
                                Text(current.displayTitle).font(.subheadline.bold()).lineLimit(1)
                                Text(L10n.artist(current)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }.buttonStyle(.plain)
                    Button { player.toggle() } label: {
                        OfflineGlyph(player.artworkPlaying ? "pause.fill" : "play.fill", size: 23).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
                    Button { player.skip(1) } label: {
                        OfflineGlyph("forward.end.fill", size: 23).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text("Next"))
                }.padding(8).background(SpectrumStyle.surface).padding(.horizontal, 8)
            }
        }.padding(.top, 8).background(vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base).foregroundStyle(.white)
        .fullScreenCover(isPresented: $online) {
            OnlineMusicView(accent: accent, pauseLocal: { player.pause() }, importTrack: { url, title, artist in
                let id = try await game.importExternalAudio(url, title: title, artist: artist)
                player.reconcile()
                if addOnly { player.enqueue(id) } else { player.select(id) }
                return id
            }, close: { online = false })
        }
    }
}

@MainActor struct OfflineQueuePanel: View {
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var vinyl = false
    var vinylStyle = false
    var close: () -> Void
    var add: () -> Void
    @State private var dragged: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Spacer(); Capsule().fill(.white.opacity(0.35)).frame(width: 34, height: 4); Spacer() }.padding(.top, 12)
            HStack {
                Text(L10n.text("Offline queue")).font(vinylStyle ? .system(size: 26, weight: .bold) : .system(size: 24, weight: .heavy).italic())
                Spacer()
                Button(action: close) { OfflineGlyph("xmark", size: 20).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            if let track = player.track {
                Text(L10n.text("Playing now")).font(.caption2.bold()).foregroundStyle(.secondary)
                HStack {
                    OfflineVinylThumbnail(track: track, size: 44, accent: accent, opened: vinyl && player.artworkPlaying)
                    Text(track.displayTitle).font(.subheadline.bold()).lineLimit(1)
                }
            }
            HStack {
                Text(L10n.text("Next")).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.32)) { player.shuffleUpcoming() }
                } label: {
                    HStack(spacing: 6) { OfflineGlyph("shuffle", size: 19); Text(L10n.text("Offline shuffle queue")).font(.caption.bold()) }.foregroundStyle(accent)
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(player.queue.upcoming.count < 2)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(player.queue.upcoming, id: \.self) { id in
                        if let track = player.track(id) {
                            OfflineTrackRow(track: track, current: false, accent: accent,
                                select: { player.select(id) }, trailing: { player.removeUpcoming(id) },
                                trailingIcon: "xmark", trailingLabel: "Remove", favorite: false)
                                .onDrag { dragged = id; return NSItemProvider(object: id.uuidString as NSString) }
                                .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: id, dragged: $dragged, move: { source, target in
                                    withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { player.moveUpcoming(source, before: target) }
                                }))
                        }
                    }
                }
            }
            Button(action: add) {
                HStack(spacing: 7) { OfflineGlyph("plus", size: 19); Text(L10n.text("Offline add to queue")).font(.subheadline.bold()) }
                    .frame(maxWidth: .infinity, minHeight: 44).background(SpectrumStyle.base)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 16).padding(.bottom, 12)
            .background(vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface)
            .overlay(alignment: .top) { Rectangle().fill(accent).frame(height: 2) }
    }
}

private struct OfflineTrackRow: View {
    let track: SavedTrack
    let current: Bool
    let accent: Color
    var vinylOpen = false
    var select: () -> Void
    var trailing: () -> Void
    let trailingIcon: String
    let trailingLabel: String
    let favorite: Bool
    var body: some View {
        HStack(spacing: 8) {
            Button(action: select) {
                HStack(spacing: 10) {
                    OfflineVinylThumbnail(track: track, size: 42, accent: accent, opened: vinylOpen)
                        .padding(3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(current ? accent : .white).lineLimit(1)
                        Text(L10n.artist(track) + " · " + URL(fileURLWithPath: track.filename).pathExtension.uppercased() + " · " + track.timeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(OfflineArtworkPressStyle())
            OfflineGlyph("line.3.horizontal", size: 18).foregroundStyle(.secondary).frame(width: 28, height: 44).accessibilityHidden(true)
            Button(action: trailing) {
                OfflineGlyph(trailingIcon, size: 19).foregroundStyle(favorite ? accent : .secondary).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text(trailingLabel))
        }.frame(height: 65)
         .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
         .contentShape(Rectangle())
    }
}

private struct OfflineReorderDrop: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    var move: (UUID, UUID) -> Void
    func dropEntered(info: DropInfo) {
        guard let id = dragged, id != target else { return }
        move(id, target)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragged = nil; return true }
}
