import Foundation
import Combine

struct CloudLog: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var name: String
    var message: String
    var success: Bool
}

@MainActor final class CloudAccountManager: ObservableObject {
    static let shared = CloudAccountManager()
    static let accountKey = "MT.cloud.sources.v1"
    static let deletedKey = "MT.cloud.hidden.v1"

    @Published private(set) var accounts: [CloudAccount]
    @Published private(set) var counts: [UUID:Int] = [:]
    @Published private(set) var status: [UUID:String] = [:]
    @Published private(set) var scanning = Set<UUID>()
    @Published private(set) var logs: [CloudLog]
    @Published var notice: String?
    private weak var game: Game?
    private var running: [UUID:Task<Void,Never>] = [:]
    private var generations: [UUID:UUID] = [:]
    private var queue: [(UUID,Bool)] = []
    private var checkpoints: [UUID:CloudCheckpoint] = [:]
    private var lastScan: [UUID:Date] = [:]
    private(set) var hidden: Set<String>
    private var saving = DispatchQueue(label:"cloud.accounts",qos:.utility)

    private init() {
        let stored = LocalProgressStore.read(Self.accountKey,fallback:[CloudAccount]())
        accounts = stored.filter { $0.kind != .retiredOneDrive }
        logs = LocalProgressStore.read("MT.cloud.log",fallback:[])
        hidden = LocalProgressStore.read(Self.deletedKey,fallback:[])
    }

    func attach(_ game: Game) {
        if self.game !== game {
            self.game = game
            CloudPins.shared.attach(game)
            recount()
        }
        checkAutomatic()
    }
    func recount() {
        var values = [UUID:Int]()
        for track in game?.library ?? [] {
            if let remote = track.cloud, !remote.missing { values[remote.account,default:0] += 1 }
        }
        counts = values
    }
    func account(_ id: UUID) -> CloudAccount? { accounts.first { $0.id == id } }
    func log(_ name: String, _ key: String, success: Bool = true) {
        logs.insert(CloudLog(name:name,message:key,success:success),at:0)
        logs = Array(logs.prefix(150))
        let rows = logs
        saving.async { LocalProgressStore.write(rows,key:"MT.cloud.log") }
    }
    private func persist() {
        let list = accounts, exclusions = hidden
        let key = Self.accountKey, deleted = Self.deletedKey
        saving.async {
            LocalProgressStore.write(list,key:key)
            LocalProgressStore.write(exclusions,key:deleted)
        }
        NotificationCenter.default.post(name:SongLibrary.changed,object:nil)
    }
    func save(_ value: CloudAccount, rescan: Bool = false) {
        guard value.kind != .retiredOneDrive else { return }
        if let index = accounts.firstIndex(where:{ $0.id == value.id }) { accounts[index] = value }
        else { accounts.append(value) }
        persist()
        if !value.enabled || rescan {
            cancel(value.id)
            checkpoints[value.id] = nil
            if value.enabled && rescan { scan(value.id) }
        }
    }
    func remove(_ account: CloudAccount) {
        cancel(account.id)
        accounts.removeAll { $0.id == account.id }
        status[account.id] = nil
        checkpoints[account.id] = nil
        persist()
        markMissing(account.id)
        Task {
            if account.kind == .mega { await MegaConfiguration.logout(account.id) }
            await CloudAuthManager.shared.clear(account)
        }
    }
    func forget(_ folder: CloudFolder, in account: CloudAccount) {
        var copy = account
        copy.folders.removeAll { $0.id == folder.id }
        if copy.kind.system {
            if account.folders.first?.id == folder.id { copy.backup = false; copy.sync = false }
            copy.address = copy.folders.first?.title ?? ""
            Task.detached { CloudVault(account,folder:folder.id).remove() }
        }
        markMissing(account.id,folder:folder.id)
        save(copy,rescan:true)
    }
    func hide(_ tracks: [CloudTrack]) {
        guard !tracks.isEmpty else { return }
        for account in Set(tracks.map(\.account)) {
            if scanning.contains(account) { cancel(account) }
            checkpoints[account] = nil
        }
        for track in tracks { hidden.insert(CloudHash.hex(track.identity)) }
        persist()
        recount()
    }
    func restore(_ list: [CloudAccount], exclusions: Set<String>, replace: Bool) {
        for id in Array(scanning) { cancel(id) }
        checkpoints.removeAll()
        // Credentials and bookmarks on this device survive only for the same slot and endpoint.
        var existing = Dictionary(uniqueKeysWithValues:accounts.map { ($0.id,$0) })
        var restored = [CloudAccount]()
        for item in list where item.kind != .retiredOneDrive {
            if let local = existing.removeValue(forKey:item.id) {
                guard local.kind == item.kind, local.address == item.address else {
                    // A portable reference cannot retarget or erase a live local credential.
                    restored.append(local)
                    continue
                }
                var keep = local
                keep.name = item.name
                if !keep.kind.system {
                    let ids = Set(keep.folders.map(\.id))
                    keep.folders += item.folders.filter { !ids.contains($0.id) }
                }
                restored.append(keep)
            } else { restored.append(item.portable()) }
        }
        if !replace { restored += existing.values }
        else {
            for removed in existing.values {
                Task {
                    if removed.kind == .mega { await MegaConfiguration.logout(removed.id) }
                    await CloudAuthManager.shared.clear(removed)
                }
            }
        }
        accounts = restored
        hidden = exclusions
        persist()
        recount()
    }

    private func markMissing(_ account: UUID, folder: UUID? = nil) {
        guard let game else { return }
        game.objectWillChange.send()
        let library = game.songLibrary
        for index in library.tracks.indices where library.tracks[index].cloud?.account == account {
            if folder == nil || library.tracks[index].cloud?.folder == folder { library.tracks[index].cloud?.missing = true }
        }
        library.persist()
        recount()
    }

    func checkAutomatic() {
        guard let game, !game.playing, !game.loading else { return }
        for item in accounts where item.enabled && item.automatic && !item.folders.isEmpty {
            if Date().timeIntervalSince(lastScan[item.id] ?? .distantPast) >= 900 { scan(item.id,manual:false) }
        }
    }
    func scan(_ id: UUID, manual: Bool = true) {
        guard let account = account(id), account.enabled, !account.folders.isEmpty,
              !scanning.contains(id) else { return }
        scanning.insert(id)
        queue.append((id,manual))
        status[id] = "Cloud waiting"
        pump()
    }

    func cancel(_ id: UUID) {
        generations[id] = nil
        queue.removeAll { $0.0 == id }
        running.removeValue(forKey:id)?.cancel()
        if scanning.remove(id) != nil { status[id] = "Cloud cancelled" }
        pump()
    }
    private func pump() {
        while running.count < 2 && !queue.isEmpty {
            let (id,manual) = queue.removeFirst()
            guard let item = account(id), let game else { scanning.remove(id); continue }
            let generation = UUID()
            generations[id] = generation
            status[id] = "Cloud indexing"
            lastScan[id] = Date()
            running[id] = Task {
                var changed = false
                defer {
                    if changed { game.songLibrary.persist() }
                    if generations[id] == generation {
                        scanning.remove(id)
                        running[id] = nil
                        pump()
                    }
                }
                do {
                    let provider = try item.provider()
                    let watermark = try await CloudLibraryIndex.shared.scan(provider,previous:game.library,excluded:hidden,
                        checkpoint:manual ? nil : checkpoints[id]) { [weak self] batch in
                        guard let self, self.generations[id] == generation, !Task.isCancelled else { return }
                        // Never let a late page change the chart identity mid-analysis or mid-round.
                        if (game.playing || game.loading) && !batch.updates.isEmpty {
                            self.lastScan[id] = nil
                            self.checkpoints[id] = nil
                            self.cancel(id)
                            self.recount()
                            return
                        }
                        self.counts[id] = batch.found
                        if !batch.updates.isEmpty {
                            changed = true
                            game.objectWillChange.send()
                            game.songLibrary.applyCloud(batch.updates)
                        }
                    }
                    guard generations[id] == generation, !Task.isCancelled else { return }
                    checkpoints[id] = watermark
                    status[id] = "Cloud up to date"
                    if manual || changed { log(item.name,"Cloud up to date") }
                } catch {
                    guard generations[id] == generation, !Task.isCancelled else { return }
                    checkpoints[id] = nil
                    let message = (error as? CloudError)?.key ?? "Cloud request failed"
                    status[id] = message
                    log(item.name,message,success:false)
                    recount()
                }
            }
        }
    }
}
