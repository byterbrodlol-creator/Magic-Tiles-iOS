import SwiftUI
import AVFoundation

@MainActor final class CloudPins: ObservableObject {
    static let shared = CloudPins()
    @Published private(set) var progress: [UUID:CloudProgress] = [:]
    @Published private(set) var keys = Set<String>()
    @Published var error: String?
    private var workers: [UUID:Task<Void,Never>] = [:]
    private var waiting: [SavedTrack] = []
    private weak var game: Game?

    func attach(_ game: Game) {
        self.game = game
        Task { keys = await CloudAudioCache.shared.pinnedKeys() }
    }
    func isPinned(_ track: SavedTrack) -> Bool {
        guard track.cloud != nil else { return false }
        let filename = (track.filename as NSString).deletingPathExtension
        return keys.contains(String(filename.dropFirst("cloud-".count)))
    }
    func unpinDetached(_ requested: Set<String>, in tracks: [SavedTrack]) async {
        error = nil
        do {
            let released = try await CloudAudioCache.shared.unpinDetached(requested,in:tracks)
            keys.subtract(released)
        } catch {
            keys = await CloudAudioCache.shared.pinnedKeys()
            self.error = "Cloud request failed"
        }
    }
    func toggle(_ song: SavedTrack) {
        guard let remote = song.cloud else { return }
        if progress[song.id] != nil {
            if let worker = workers[song.id] { worker.cancel() }
            else { waiting.removeAll { $0.id == song.id }; progress[song.id] = nil }
        } else if isPinned(song) {
            Task {
                do {
                    try await CloudAudioCache.shared.pin(remote,enabled:false)
                    keys.remove(remote.key)
                } catch { self.error = "Cloud request failed" }
            }
        } else {
            progress[song.id] = .init(phase:.caching,total:remote.file.bytes)
            waiting.append(song)
            pump()
        }
    }

    private func pump() {
        while workers.count < 2 && !waiting.isEmpty {
            let item = waiting.removeFirst()
            guard let ref = item.cloud else { continue }
            let account = CloudAccountManager.shared.account(ref.account)
            workers[item.id] = Task {
                defer { workers[item.id] = nil; progress[item.id] = nil; pump() }
                do {
                    let reader = try await CloudAudioReader.open(ref,account:account,progress:{ [weak self] value in
                        Task { @MainActor in
                            if self?.workers[item.id] != nil { self?.progress[item.id] = value }
                        }
                    })
                    let local = try await reader.materialize()
                    let info = try await CloudMetadata.extract(AVURLAsset(url:local.audio.url),song:item,
                                                               account:account,local:local,waveform:false,sidecars:true)
                    try Task.checkCancellation()
                    guard game?.updateCloudSong(item,info:info) != nil else { throw CloudError.conflict }
                    try await CloudAudioCache.shared.pin(ref,enabled:true)
                    keys.insert(ref.key)
                } catch {
                    if !Task.isCancelled { self.error = (error as? CloudError)?.key ?? "Cloud request failed" }
                }
            }
        }
    }
}

@MainActor struct CloudPinButton: View {
    let track: SavedTrack
    @ObservedObject private var pins = CloudPins.shared
    var body: some View {
        let pinned = pins.isPinned(track)
        let active = pins.progress[track.id] != nil
        Button { pins.toggle(track) } label: {
            Label(L10n.text(active ? "Cloud cancel pin" : pinned ? "Cloud unpin" : "Cloud pin"),
                  systemImage:active ? "xmark" : pinned ? "pin.slash" : "pin")
        }
    }
}

@MainActor struct CloudCachePage: View {
    @ObservedObject var game: Game
    let accent: Color
    @AppStorage(CloudAudioCache.limitKey) private var limit = 1024
    @AppStorage(CloudAudioCache.cellularKey) private var cellular = false
    @ObservedObject private var pins = CloudPins.shared
    @State private var custom = ""
    @State private var usage = CloudAudioCache.Usage()
    @State private var busy = false
    @State private var chooseCustom = false
    @State private var message = ""
    @State private var query = ""
    @State private var detached = Set<String>()
    @State private var pendingRemoval = Set<String>()
    @State private var confirmRemoval = false
    private struct PinReview: Equatable {
        let revision: UInt64
        let keys: Set<String>
    }
    @StateObject private var projection = CloudLibraryProjection()
    private var search: CloudSongQuery {
        .init(revision:game.songLibrary.revision,scope:.cloud,search:query,filter:"All",sort:"Queue",playlist:nil)
    }
    private let limits = [512,1024,2048,5120]

    var body: some View {
        CloudPageView(title:"Streaming and cache",accent:accent) {
            CloudHeading("Cloud cache size")
            SpectrumSegments(labels:["512 MB","1 GB","2 GB","5 GB","Custom"],icons:[],
                             selected:chooseCustom ? 4 : (limits.firstIndex(of:limit) ?? 4),accent:accent,height:52) { index in
                chooseCustom = index == 4
                if index < limits.count { limit = limits[index]; refresh(trim:true) }
            }
            if chooseCustom || !limits.contains(limit) {
                HStack {
                    TextField(L10n.text("MB"),text:$custom).keyboardType(.numberPad).padding(12).background(SpectrumStyle.surface)
                    Button(L10n.text("Apply")) {
                        if let value = Int(custom), (1...1_000_000).contains(value) {
                            limit = value
                            refresh(trim:true)
                        }
                    }.frame(minHeight:44)
                }
            }
            Toggle(L10n.text("Cloud cellular prefetch"),isOn:$cellular)
            size("Cloud temporary",usage.temporary)
            size("Cloud pinned",usage.pinned)
            CloudAction(key:"Cloud clear cache",accent:accent,icon:"trash") { refresh(trim:true,clear:true) }
                .disabled(busy)
            Text(L10n.text("Cloud cache explanation")).font(.footnote).foregroundStyle(.secondary)
            if !detached.isEmpty {
                CloudAction(key:"Cloud unpin detached",accent:ThemeStyle.warning,icon:"pin.slash") {
                    pendingRemoval = detached
                    confirmRemoval = true
                }.disabled(busy)
            }
            if let error = pins.error { Text(L10n.text(error)).foregroundStyle(ThemeStyle.warning) }
            if !message.isEmpty { Text(L10n.text(message)).foregroundStyle(accent) }
            CloudHeading("Cloud keep offline")
            TextField(L10n.text("Search songs or artists"),text:$query).padding(12).background(SpectrumStyle.surface)
            ForEach(projection.rows) { track in
                let value = pins.progress[track.id]
                Button { pins.toggle(track) } label: {
                    CloudRow(title:track.displayTitle,accent:accent,symbol:pins.isPinned(track) ? "pin.fill" : "pin",
                             detail:value?.label ?? L10n.text(pins.isPinned(track) ? "Cloud unpin" : "Cloud pin"),
                             busy:value != nil,arrow:false)
                }.buttonStyle(MenuMotionButtonStyle())
            }
        }
        .task(id:search) { await projection.update(search,game:game) }
        .task(id:PinReview(revision:game.songLibrary.revision,keys:pins.keys)) {
            let orphans = await CloudAudioCache.shared.detachedPins(in:game.library)
            if !Task.isCancelled { detached = orphans }
        }
        .confirmationDialog(L10n.format("Cloud detached count %lld",Int64(pendingRemoval.count)),
                            isPresented:$confirmRemoval,titleVisibility:.visible) {
            Button(L10n.text("Cloud unpin detached"),role:.destructive) {
                let requested = pendingRemoval
                busy = true
                Task {
                    await pins.unpinDetached(requested,in:game.library)
                    busy = false
                }
            }
            Button(L10n.text("Cancel"),role:.cancel) {}
        } message: {
            Text(L10n.text("Cloud detached explanation"))
        }
        .onAppear { custom = String(limit); refresh() }
        .onChange(of:pins.keys) { _ in refresh() }
    }
    private func size(_ key: String, _ bytes: Int64) -> some View {
        HStack {
            Text(L10n.text(key))
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount:bytes,countStyle:.binary)).monospacedDigit().foregroundStyle(accent)
        }.padding(12).background(SpectrumStyle.surface)
    }
    private func refresh(trim: Bool = false, clear: Bool = false) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if trim { try await CloudAudioCache.shared.trim(limit:clear ? 0 : Int64(limit) * 1024 * 1024) }
                usage = try await CloudAudioCache.shared.usage()
                message = clear ? "Cloud cleared" : ""
            } catch { message = "Cloud request failed" }
        }
    }
}
