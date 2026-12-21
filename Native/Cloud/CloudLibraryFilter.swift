import SwiftUI

enum CloudLibraryFilter: Equatable {
    case all, local, telegram, archive, online, cloud, unavailable, duplicates, recent
    case account(UUID)
    case folder(UUID,UUID)

    func accepts(_ song: SavedTrack) -> Bool {
        switch self {
        case .all, .duplicates, .recent: return true
        case .local: return song.cloud == nil && song.archiveCredit == nil && song.sourceName == nil
        case .telegram: return song.sourceName == "Telegram"
        case .archive: return song.archiveCredit != nil
        case .online: return song.sourceName == "Online"
        case .cloud: return song.cloud != nil
        case .unavailable: return song.cloud?.missing == true || song.unavailable == true
        case .account(let id): return song.cloud?.account == id
        case .folder(let id,let folder): return song.cloud?.account == id && song.cloud?.folder == folder
        }
    }
}

struct CloudSongQuery: Equatable {
    var revision: UInt64
    var scope: CloudLibraryFilter
    var search: String
    var filter: String
    var sort: String
    var playlist: UUID?
    var flac = false
    var order: [UUID]?
    var reverse = false
}

/// Sort and filter a value snapshot. Cancelling a superseded query discards its result.
@MainActor final class CloudLibraryProjection: ObservableObject {
    @Published private(set) var rows: [SavedTrack] = []
    private var last: CloudSongQuery?
    func isCurrent(_ query: CloudSongQuery) -> Bool { last == query }
    func update(_ request: CloudSongQuery, game: Game) async {
        if last == request { return }
        let library = game.library, playlists = game.playlists
        let recent = CloudPlaybackHistory.shared.value.recent
        let task = Task.detached(priority:.userInitiated) { () -> [SavedTrack] in
            var candidates = library.filter { song in
                request.scope.accepts(song) && (!request.flac || song.filename.lowercased().hasSuffix(".flac"))
            }
            if request.scope == .duplicates {
                let byHash = Dictionary(grouping:candidates.compactMap(\.cloud),by:{ $0.digest ?? $0.file.sha256 ?? "" })
                let ids = Set(byHash.flatMap { entry -> [String] in
                    guard entry.key.count == 64, entry.value.count > 1 else { return [] }
                    let groups = Dictionary(grouping:entry.value,by:{ $0.file.bytes })
                    return groups.values.flatMap { group -> [String] in
                        guard group.count > 1, CloudTrackResolver.identical(group[0],group[1]) else { return [] }
                        return group.map(\.identity)
                    }
                })
                candidates.removeAll { !ids.contains($0.cloud?.identity ?? "") }
            }
            if Task.isCancelled { return [] }
            let sorted = LibrarySelection.tracks(in:candidates,playlists:playlists,query:request.search,
                                                filter:request.filter,sort:request.sort,playlistFilter:request.playlist)
            if request.scope == .recent && request.order != nil && request.sort != "Queue" {
                let ids = Set(recent)
                return sorted.filter { ids.contains($0.id) }
            }
            if request.sort == "Queue", request.scope != .recent, let id = request.playlist,
               let list = playlists.first(where: { $0.id == id }) {
                let byFingerprint = Dictionary(sorted.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
                return list.fingerprints.compactMap { byFingerprint[$0] }
            }
            if let order = request.scope == .recent ? recent : (request.sort == "Queue" ? request.order : nil) {
                // Queue restoration can lag behind a new import. A queue
                // defines the order of Songs, never membership.
                var lookup = Dictionary(uniqueKeysWithValues:sorted.map { ($0.id,$0) })
                let ordered = order.compactMap { lookup.removeValue(forKey: $0) }
                guard request.scope != .recent, !lookup.isEmpty else { return ordered }
                return ordered + sorted.filter { lookup[$0.id] != nil }
            }
            return sorted
        }
        let result = await withTaskCancellationHandler(operation:{ await task.value },onCancel:{ task.cancel() })
        guard !Task.isCancelled else { return }
        last = request
        rows = request.reverse ? Array(result.reversed()) : result
    }
}

@MainActor struct CloudFilterMenu: View {
    @Binding var scope: CloudLibraryFilter
    let accent: Color
    var nested = false
    @ObservedObject private var manager = CloudAccountManager.shared

    var body: some View {
        Menu {
            option("All",.all)
            option("Cloud local",.local)
            option("Telegram",.telegram)
            option("Internet Archive",.archive)
            option("Online",.online)
            option("Cloud remote",.cloud)
            option("Cloud recently played",.recent)
            option("Cloud matching files",.duplicates)
            option("Cloud unavailable",.unavailable)
            ForEach(manager.accounts) { slot in
                Menu(slot.name + " · " + L10n.text(slot.kind.rawValue)) {
                    option("All",.account(slot.id))
                    ForEach(slot.folders) { folder in
                        option(folder.title,.folder(slot.id,folder.id))
                    }
                }
            }
        } label: {
            let symbol = scope == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            if nested { Label(L10n.text("Cloud source filter"), systemImage: symbol) }
            else { Image(systemName: symbol).font(.title3.bold()).frame(width:44,height:44).foregroundStyle(accent) }
        }.accessibilityLabel(L10n.text("Cloud source filter"))
    }
    private func option(_ title: String, _ option: CloudLibraryFilter) -> some View {
        Button { scope = option } label: {
            if scope == option { Label(L10n.text(title),systemImage:"checkmark") }
            else { Text(L10n.text(title)) }
        }
    }
}

extension SavedTrack {
    var sourceLabel: String {
        if cloud?.missing == true || unavailable == true { return L10n.text("Cloud unavailable") + " · " }
        if cloud != nil { return L10n.text("Cloud song") + " · " }
        return ""
    }
}
