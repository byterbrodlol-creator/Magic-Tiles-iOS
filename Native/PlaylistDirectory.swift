import SwiftUI

@MainActor struct PlaylistDirectory: View {
    @ObservedObject var game: Game
    let accent: Color
    var adding: SavedTrack? = nil
    let choose: (UUID) -> Void
    @Environment(\.musicAppearance) private var skin
    @AppStorage private var saved: Data
    @State private var current: UUID?
    @State private var name = ""
    @State private var editing: UUID?
    @State private var folderMode = false
    @State private var naming = false
    @State private var pending: SongPlaylist?

    init(game: Game, accent: Color, adding: SavedTrack? = nil, choose: @escaping (UUID) -> Void) {
        self.game = game
        self.accent = accent
        self.adding = adding
        self.choose = choose
        _saved = AppStorage(wrappedValue: Data(), "MT.playlistFolders." + (game.accountOwner.map { "account." + $0 } ?? "local"))
    }

    private var tree: PlaylistFolders {
        (try? JSONDecoder().decode(PlaylistFolders.self, from: saved)) ?? PlaylistFolders()
    }
    private func update(_ change: (inout PlaylistFolders) -> Void) {
        var value = tree
        change(&value)
        let valid = Set(game.playlists.map(\.id))
        value.locations = value.locations.filter { valid.contains($0.key) }
        if let data = try? JSONEncoder().encode(value) { saved = data }
    }
    private func prompt(folder: Bool, id: UUID? = nil, title: String = "") {
        editing = id
        name = title
        folderMode = folder
        naming = true
    }
    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let id = editing {
            if folderMode {
                update { storage in
                    if let i = storage.folders.firstIndex(where: { $0.id == id }) {
                        storage.folders[i].name = title
                    }
                }
            } else { game.renamePlaylist(id, name: title) }
        } else if folderMode {
            update { $0.folders.append(.init(name: title, parent: current)) }
        } else {
            let id = game.createPlaylist(title)
            update { $0.move(id, into: current) }
            if adding != nil { choose(id) }
        }
    }

    var body: some View {
        let storage = tree
        let parent = storage.folder(current)
        let covers = Dictionary(game.library.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
        LazyVStack(spacing: 0) {
            if let parent {
                Button { current = parent.parent } label: {
                    HStack {
                        Image(systemName: "chevron.left")
                        Text(parent.name).font(.headline)
                        Spacer()
                    }.frame(minHeight: 48).foregroundStyle(accent).contentShape(Rectangle())
                }.accessibilityLabel(L10n.text("Back") + " " + parent.name)
                Divider()
            }
            Button { prompt(folder: false) } label: { action("New playlist", "plus") }
            Button { prompt(folder: true) } label: { action("New folder", "folder.badge.plus") }
            ForEach(storage.folders.filter { $0.parent == parent?.id }) { folder in
                HStack {
                    Button { current = folder.id } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "folder.fill").font(.title).foregroundStyle(accent).frame(width: 56, height: 56)
                            Text(folder.name).lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption.bold())
                        }.contentShape(Rectangle())
                    }
                    options(folder.id, title: folder.name, folder: true, storage: storage)
                }.frame(minHeight: 68)
                Divider()
            }
            ForEach(game.playlists.filter { storage.folder(storage.locations[$0.id])?.id == parent?.id }) { list in
                let added = adding.map { list.fingerprints.contains($0.fingerprint) } ?? false
                HStack(spacing: 8) {
                    Button { choose(list.id) } label: {
                        HStack(spacing: 14) {
                            artwork(list, covers: covers).frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: skin.apple ? 8 : 0))
                            Text(list.name).lineLimit(2)
                            Spacer(minLength: 0)
                            if added { Image(systemName: "checkmark").foregroundStyle(accent) }
                            else { Text(list.fingerprints.count, format: .number).font(.subheadline).foregroundStyle(.secondary) }
                        }.contentShape(Rectangle())
                    }.disabled(added)
                    options(list.id, title: list.name, folder: false, storage: storage)
                }.frame(minHeight: 74)
                Divider()
            }
        }.buttonStyle(.plain).multilineTextAlignment(.leading)
            .alert(L10n.text(editing != nil ? "Rename" : folderMode ? "New folder" : "New playlist"), isPresented: $naming) {
                TextField(L10n.text(folderMode ? "Folder name" : "Playlist name"), text: $name)
                Button(L10n.text("Cancel"), role: .cancel) {}
                Button(L10n.text(editing == nil ? "Create" : "Save")) { save() }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert(L10n.text("Delete playlist"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { list in
                Button(L10n.text("Cancel"), role: .cancel) {}
                Button(L10n.text("Delete"), role: .destructive) { game.removePlaylist(list.id); update { $0.locations[list.id] = nil } }
            } message: { list in
                Text(L10n.format("%@ will be removed. Songs stay in your library.", list.name))
            }
    }
    @ViewBuilder private func artwork(_ list: SongPlaylist, covers: [String: SavedTrack]) -> some View {
        if list.telegramCollectionKey != nil || list.usesAlbumCover {
            PlaylistSleeve(list: list, tracks: list.fingerprints.compactMap { covers[$0] }, size: 58)
        } else if let first = list.fingerprints.lazy.compactMap({ covers[$0] }).first {
            if skin.apple { SongArtwork(track: first, size: 62, cornerRadius: 7) }
            else { OfflineVinylThumbnail(track: first, size: 62, accent: accent, opened: false) }
        } else {
            Rectangle().fill(SpectrumStyle.surface)
        }
    }
    private func action(_ key: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 56).font(.title2)
            Text(L10n.text(key))
            Spacer()
        }.foregroundStyle(accent).frame(minHeight: 52).contentShape(Rectangle())
    }
    private func options(_ id: UUID, title: String, folder: Bool, storage: PlaylistFolders) -> some View {
        Menu {
            Button { prompt(folder: folder, id: id, title: title) } label: { Label(L10n.text("Rename"), systemImage: "pencil") }
            Menu {
                Button(L10n.text("All playlists")) { update { $0.move(id, into: nil) } }
                ForEach(storage.folders.filter { storage.allows(id, in: $0.id) }) { target in
                    Button(storage.ancestors(target.id).map(\.name).joined(separator: " / ")) {
                        update { $0.move(id, into: target.id) }
                    }
                }
            } label: { Label(L10n.text("Move to folder"), systemImage: "folder") }
            Button(role: .destructive) {
                if folder { update { $0.removeFolder(id) } }
                else { pending = game.playlists.first { $0.id == id } }
            } label: { Label(L10n.text(folder ? "Remove folder only" : "Delete playlist"), systemImage: "trash") }
        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .accessibilityLabel(title)
    }
}
