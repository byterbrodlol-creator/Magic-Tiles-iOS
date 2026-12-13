import SwiftUI
import UniformTypeIdentifiers

@MainActor struct OfflinePlayerLibrary: View {
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    let artworkNamespace: Namespace.ID
    var addOnly = false
    var close: () -> Void
    @State private var query = ""
    @State private var filter = 0
    @State private var playlist: UUID?
    @State private var dragged: UUID?
    #if SPOTIFY_EDITION
    @State private var spotifyPresented = false
    #endif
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
                Label(L10n.text(addOnly ? "Offline queue" : "Offline back to player"), systemImage: "chevron.left").font(.subheadline.bold()).frame(minHeight: 44)
            }.buttonStyle(.plain).padding(.horizontal, 16)
            HStack {
                Text(L10n.text(addOnly ? "Offline add to queue" : "MUSIC LIBRARY"))
                    .font(.system(size: 30, weight: .heavy)).italic().lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                #if SPOTIFY_EDITION
                if !addOnly {
                    Button { spotifyPresented = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "link")
                            Text("Spotify").font(.caption.bold())
                        }.foregroundStyle(Color(red: 0.114, green: 0.725, blue: 0.329))
                            .padding(.horizontal, 10).frame(minHeight: 44).background(SpectrumStyle.surface)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text("Spotify library"))
                }
                #endif
            }.padding(.horizontal, 16)
            TextField(L10n.text("Search songs or artists"), text: $query)
                .padding(12).background(SpectrumStyle.surface).padding(.horizontal, 16)
            SpectrumSegments(labels: ["All", "Favorites", "Playlists"], icons: [], selected: filter, accent: accent, height: 48) { value in
                filter = value; playlist = nil
            }.padding(.horizontal, 16)
            if filter == 2 {
                Menu {
                    ForEach(game.playlists) { list in Button(list.name) { playlist = list.id } }
                } label: {
                    HStack { Text(game.playlists.first(where: { $0.id == playlist })?.name ?? L10n.text("Playlists")); Spacer(); Image(systemName: "chevron.down") }
                        .padding(12).background(SpectrumStyle.surface)
                }.padding(.horizontal, 16)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tracks) { track in
                        OfflineTrackRow(track: track, current: track.id == player.queue.current, accent: accent,
                            select: {
                                if addOnly { player.enqueue(track.id) }
                                else { player.select(track.id, source: tracks.map(\.id)) }
                            },
                            trailing: { if addOnly { player.enqueue(track.id) } else { game.toggleFavorite(track) } },
                            trailingIcon: addOnly ? "plus.circle" : (track.favorite == true ? "heart.fill" : "heart"),
                            trailingLabel: addOnly ? "Offline add to queue" : (track.favorite == true ? "Remove from favorites" : "Add to favorites"),
                            favorite: track.favorite == true && !addOnly,
                            playNext: addOnly ? nil : { player.playNext(track.id) },
                            addToQueue: addOnly ? nil : { player.enqueue(track.id) })
                        .modifier(SpectrumLibraryScrollMotion())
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
                            Group {
                                if reduced { SongArtwork(track: current, size: 44, cornerRadius: 0, compactScrolling: true) }
                                else {
                                    SongArtwork(track: current, size: 44, cornerRadius: 0, compactScrolling: true)
                                        .overlay { SpectrumCoverBorder(accent: accent, paused: true) }
                                        .matchedGeometryEffect(id: current.id, in: artworkNamespace)
                                        .transition(.identity)
                                }
                            }
                            VStack(alignment: .leading) {
                                Text(current.displayTitle).font(.subheadline.bold()).lineLimit(1)
                                Text(L10n.artist(current)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }.buttonStyle(.plain)
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text(player.playing ? "Pause" : "Play"))
                    Button { player.skip(1) } label: {
                        Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text("Next"))
                }.padding(8).background(SpectrumStyle.surface)
                    .overlay(alignment: .top) { OfflineMiniProgress(clock: player.clock, duration: player.duration, accent: accent) }
                    .padding(.horizontal, 8)
            }
        }.padding(.top, 8).background(SpectrumStyle.base).foregroundStyle(.white)
            #if SPOTIFY_EDITION
            .sheet(isPresented: $spotifyPresented) { SpotifyLibraryView(beforeOpeningSpotify: { player.pause() }) }
            #endif
    }
}

@MainActor struct OfflineQueuePanel: View {
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var close: () -> Void
    var add: () -> Void
    @State private var dragged: UUID?
    @State private var shuffleTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Spacer(); Capsule().fill(.white.opacity(0.35)).frame(width: 34, height: 4); Spacer() }.padding(.top, 12)
            HStack {
                Text(L10n.text("Offline queue")).font(.system(size: 24, weight: .heavy)).italic()
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            if let track = player.track {
                HStack(spacing: 10) {
                    SongArtwork(track: track, size: 54, cornerRadius: 0)
                        .overlay { SpectrumCoverBorder(accent: accent, paused: true) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Playing now")).font(.caption2.bold()).foregroundStyle(accent)
                        Text(track.displayTitle).font(.subheadline.bold()).italic().lineLimit(1)
                        Text(L10n.artist(track) + " · " + track.offlineFormat).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text(player.playing ? "Pause" : "Play"))
                }.padding(12)
                    .background(SpectrumStyle.mix(SpectrumStyle.base, accent, 0.12))
                    .overlay(alignment: .leading) { Rectangle().fill(accent).frame(width: 3) }
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text("Offline upcoming")).font(.subheadline.bold())
                    Text(L10n.format("Offline tracks %lld", Int64(player.queue.upcoming.count))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36)) { player.reshuffleUpcoming() }
                    shuffleTrigger += 1
                } label: {
                    HStack(spacing: 6) {
                        OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent, active: true)
                        Text(L10n.text("Offline shuffle")).font(.caption.bold())
                    }.foregroundStyle(accent).padding(.horizontal, 8).frame(minHeight: 44)
                        .background(SpectrumStyle.base)
                }.buttonStyle(.plain).disabled(player.queue.upcoming.count < 2)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(player.queue.upcoming, id: \.self) { id in
                        if let track = player.track(id) {
                            OfflineTrackRow(track: track, current: false, accent: accent,
                                select: { player.select(id) }, trailing: { player.removeUpcoming(id) },
                                trailingIcon: "xmark", trailingLabel: "Remove", favorite: false)
                                .modifier(SpectrumLibraryScrollMotion())
                                .onDrag { dragged = id; return NSItemProvider(object: id.uuidString as NSString) }
                                .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: id, dragged: $dragged, move: { source, target in
                                    withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { player.moveUpcoming(source, before: target) }
                                }))
                        }
                    }
                }
            }
            Button(action: add) {
                Label(L10n.text("Offline add to queue"), systemImage: "plus").font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 44).background(SpectrumStyle.base)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 16).padding(.bottom, 12)
            .background(SpectrumStyle.surface)
            .overlay(alignment: .top) { Rectangle().fill(accent).frame(height: 2) }
    }
}

private struct OfflineTrackRow: View {
    let track: SavedTrack
    let current: Bool
    let accent: Color
    var select: () -> Void
    var trailing: () -> Void
    let trailingIcon: String
    let trailingLabel: String
    let favorite: Bool
    var playNext: (() -> Void)? = nil
    var addToQueue: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            Button(action: select) {
                HStack(spacing: 10) {
                    SongArtwork(track: track, size: 42, cornerRadius: 0, compactScrolling: true)
                        .padding(3).overlay { if current { SpectrumCoverBorder(accent: accent, paused: true) } }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(current ? accent : .white).lineLimit(1)
                        Text(L10n.artist(track) + " · " + track.offlineFormat + " · " + track.timeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).frame(width: 28, height: 44).accessibilityHidden(true)
            Button(action: trailing) {
                Image(systemName: trailingIcon).font(.system(size: 19)).foregroundStyle(favorite ? accent : .secondary).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text(trailingLabel))
            if let playNext, let addToQueue {
                Menu {
                    Button(action: playNext) { Label(L10n.text("Offline play next"), systemImage: "text.line.first.and.arrowtriangle.forward") }
                    Button(action: addToQueue) { Label(L10n.text("Offline add to queue"), systemImage: "plus") }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel(L10n.text("Offline queue"))
            }
        }.frame(height: 68)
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

private struct OfflineMiniProgress: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let accent: Color
    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(accent).frame(width: geo.size.width * CGFloat(duration > 0 ? min(1, max(0, clock.time / duration)) : 0), height: 2)
        }.frame(height: 2).allowsHitTesting(false).accessibilityHidden(true)
    }
}
