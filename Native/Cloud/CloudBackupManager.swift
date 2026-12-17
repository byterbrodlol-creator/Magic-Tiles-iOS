import Foundation
import Combine

struct CloudExport: Identifiable {
    let url: URL
    var id: String { url.lastPathComponent }
}

@MainActor final class CloudBackupManager: ObservableObject {
    static let shared = CloudBackupManager()
    static let autoKey = "MT.cloud.automaticBackups"
    static let statsKey = "MT.cloud.includeStatistics"
    static let audioKey = "MT.cloud.includeAudio"

    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var versions: [CloudVersion] = []
    @Published var export: CloudExport?
    private weak var game: Game?
    private let manager = CloudAccountManager.shared
    private let store = CloudBackupStore.shared
    private var operation: Task<Void,Never>?
    private var debounce: Task<Void,Never>?
    private var lastSync = Date.distantPast
    private var lastSettings = CloudPreferences.capture()
    private var pending = false
    private var active = true
    private var applying = false
    private var edits: UInt64 = 0
    private struct Revision: Equatable {
        let library: UInt64
        let edits: UInt64
        let playback: Date
        let settings: CloudPreferences
        let themes: [SavedGameTheme]
    }
    private func revision(_ game: Game) -> Revision {
        .init(library:game.songLibrary.revision,edits:edits,playback:CloudPlaybackHistory.shared.value.modified,
              settings:.capture(),themes:ThemeStyle.savedThemes)
    }
    private var targets: [CloudAccount] { manager.accounts.filter { $0.enabled && $0.backup } }
    private var syncTargets: [CloudAccount] { manager.accounts.filter { $0.enabled && $0.sync } }
    private var automatic: Bool { UserDefaults.standard.bool(forKey:Self.autoKey) }

    func attach(_ value: Game) {
        game = value
        active = true
        poll()
    }
    func suspend() {
        active = false
        debounce?.cancel()
    }
    func poll() {
        guard active, !busy, let game, !game.loading, !game.playing else { return }
        let preferences = CloudPreferences.capture()
        if preferences != lastSettings { lastSettings = preferences; pending = true }
        if pending { flush() }
        else if Date().timeIntervalSince(lastSync) >= 300 && !syncTargets.isEmpty { synchronize() }
    }
    func changed() {
        guard !applying else { return }
        edits &+= 1
        guard automatic || !syncTargets.isEmpty else { return }
        pending = true
        debounce?.cancel()
        debounce = Task {
            do { try await Task.sleep(nanoseconds:8_000_000_000) } catch { return }
            flush()
        }
    }
    private func flush() {
        guard active, !busy, let game, !game.loading, !game.playing, pending else { return }
        pending = false
        run { game in
            var syncFailed = false
            if !self.syncTargets.isEmpty {
                do {
                    try await self.sync(game)
                    syncFailed = self.message == "Cloud partial failure"
                } catch {
                    try Task.checkCancellation()
                    self.manager.log("Spectrum",(error as? CloudError)?.key ?? "Cloud request failed",success:false)
                    syncFailed = true
                }
            }
            try Task.checkCancellation()
            if self.automatic { try await self.save(game,automatic:true,exporting:false) }
            if syncFailed { self.message = "Cloud partial failure" }
        }
    }
    func cancel() { operation?.cancel() }

    private func run(_ body: @escaping @MainActor (Game) async throws -> Void) {
        guard !busy, let game, !game.playing, !game.loading else { message = "Cloud busy"; return }
        busy = true
        message = ""
        operation = Task {
            defer { busy = false; operation = nil }
            do { try await body(game) }
            catch {
                message = Task.isCancelled ? "Cloud cancelled" : (error as? CloudError)?.key ?? "Cloud request failed"
                manager.log("Spectrum",message,success:false)
            }
        }
    }

    private func snapshot(_ game: Game) -> CloudSnapshot {
        CloudSnapshot(tracks:game.library,playlists:game.playlists,playback:CloudPlaybackHistory.shared.value,
                      accounts:manager.accounts,hidden:manager.hidden,preferences:.capture(),themes:ThemeStyle.savedThemes,
                      maps:game.cloudMaps,history:game.history)
    }
    private func commit(_ plan: CloudRestorePlan, game: Game, revision: Revision) throws {
        guard !game.loading, !game.playing, self.revision(game) == revision else { throw CloudError.conflict }
        applying = true
        defer { applying = false }
        let state = plan.state
        if plan.folders.contains(.settings) {
            if let themes = state.themes, !ThemeStyle.updateSavedThemes(themes) { throw CloudError.corrupt }
            state.preferences?.apply()
            lastSettings = CloudPreferences.capture()
        }
        game.applyCloudRestore(plan)
        if plan.folders.contains(.accounts) || (plan.folders.contains(.library) && state.hidden != manager.hidden) {
            manager.restore(state.accounts ?? manager.accounts,exclusions:state.hidden ?? manager.hidden,replace:plan.replace)
        }
        if plan.folders.contains(.playback), let playback = state.playback { CloudPlaybackHistory.shared.restore(playback) }
    }

    private func report(_ failures: [UUID:String], targets: [CloudAccount], success: String) {
        for slot in targets {
            manager.log(slot.name,failures[slot.id] ?? success,success:failures[slot.id] == nil)
        }
        message = failures.isEmpty ? success : "Cloud partial failure"
    }
    func backup(exporting: Bool) {
        run { game in try await self.save(game,automatic:false,exporting:exporting) }
    }
    private func save(_ game: Game, automatic: Bool, exporting: Bool) async throws {
        let options = UserDefaults.standard
        message = "Cloud saving"
        let url = try await store.write(snapshot(game),prefix:automatic ? "SpectrumAuto" : "Spectrum",
                                        audio:options.bool(forKey:Self.audioKey),statistics:options.bool(forKey:Self.statsKey))
        manager.log("Spectrum","Cloud saved locally")
        if exporting {
            export = CloudExport(url:url)
            message = "Cloud saved locally"
            return
        }
        let destinations = targets
        if destinations.isEmpty { message = "Cloud saved locally"; return }
        let failures = await store.upload(url,to:destinations)
        report(failures,targets:destinations,success:"Cloud backup complete")
    }
    func synchronize() { run { game in try await self.sync(game) } }
    private func sync(_ game: Game) async throws {
        let targets = syncTargets
        guard !targets.isEmpty else { throw CloudError.permission }
        lastSync = Date()
        message = "Cloud synchronizing"
        let revision = self.revision(game)
        let failures = try await store.synchronize(snapshot(game),accounts:targets) { plan in
            try self.commit(plan,game:game,revision:revision)
        }
        report(failures,targets:targets,success:"Cloud synchronized")
    }
    func list(_ account: CloudAccount?) {
        versions = []
        run { _ in
            if let account { self.versions = try await self.store.versions(account) }
            else { self.versions = try await self.store.localVersions() }
        }
    }
    func restore(_ version: CloudVersion, options: CloudRestoreOptions) {
        run { game in
            self.message = "Cloud restoring"
            let revision = self.revision(game)
            try await self.store.restore(version,local:self.snapshot(game),options:options) { plan in
                try self.commit(plan,game:game,revision:revision)
            }
            self.message = "Cloud restored"
            self.manager.log("Spectrum",self.message)
        }
    }
}
