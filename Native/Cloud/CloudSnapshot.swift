import Foundation

/// Only explicitly typed music, appearance and gameplay preferences cross devices.
/// Credentials, device identifiers, server overrides and opt-ins are never defaults payloads.
struct CloudPreferences: Codable, Equatable {
    private static let switches = [
        "MT.beatPulse","MT.beatReactiveColor","MT.colorWords","MT.flashes","MT.floatingPoints",
        "MT.lyricWords","MT.lyricWave","MT.pauseBeforeCrowns","MT.pauseBeforeEndless",
        "MT.rollingScore","MT.semanticHighlighting","MT.offlinePlayer.vinylStyle",
        "MT.offlinePlayer.vinylMotion","MT.offlinePlayer.lockScreenFavorite",
        "MT.offlinePlayer.lockScreenImmersive","MT.offlinePlayer.lockScreenMotion","MagicTiles.ShowTiming","offline.wordMode"
    ]
    private static let numbers = ["MT.volume","MT.particles","MT.vibration","MT.lyricOpacity","MT.colorSensitivity"]
    private static let integers = ["MT.fps","MT.kineticAccentLimit",CloudAudioCache.limitKey]
    private static let strings = [
        "MT.interfaceStyle","MT.interfaceLanguage","MT.startupMode","MT.theme","MT.chartEngine",
        "MT.cinematicEffect","MT.hitColor","MT.kineticTransition","MT.lyricStyle","MT.particlePreset"
    ]
    var bools: [String:Bool] = [:]
    var doubles: [String:Double] = [:]
    var ints: [String:Int] = [:]
    var text: [String:String] = [:]

    static func capture(_ defaults: UserDefaults = .standard) -> Self {
        var item = Self()
        for key in switches where defaults.object(forKey:key) != nil { item.bools[key] = defaults.bool(forKey:key) }
        for key in numbers where defaults.object(forKey:key) != nil { item.doubles[key] = defaults.double(forKey:key) }
        for key in integers where defaults.object(forKey:key) != nil { item.ints[key] = defaults.integer(forKey:key) }
        for key in strings { item.text[key] = defaults.string(forKey:key) }
        return item
    }
    func apply(_ defaults: UserDefaults = .standard) {
        for (key,value) in bools where Self.switches.contains(key) { defaults.set(value,forKey:key) }
        for (key,value) in doubles where Self.numbers.contains(key) && value.isFinite && (0...10).contains(value) {
            defaults.set(value,forKey:key)
        }
        for (key,value) in ints where Self.integers.contains(key) && (0...1_000_000).contains(value) {
            if key == "MT.fps" && value > 240 { continue }
            defaults.set(value,forKey:key)
        }
        for (key,value) in text where Self.strings.contains(key) && value.utf8.count < 256 { defaults.set(value,forKey:key) }
    }
}

struct CloudSnapshot: Codable {
    var tracks: [SavedTrack]
    var playlists: [SongPlaylist]
    var playback: CloudPlaybackState?
    var accounts: [CloudAccount]?
    var hidden: Set<String>?
    var preferences: CloudPreferences?
    var themes: [SavedGameTheme]?
    var maps: [String:EditableMap]?
    var history: [PlayRecord]?
    var changes: [String:CloudStamp]?

    /// Custom charts are keyed by audio content. A replaced recording can leave
    /// a legitimate chart for the old audio on this device. Never attach it to the new mix.
    func withLinkedMaps() -> Self {
        guard let maps, !maps.isEmpty else { return self }
        var copy = self
        let live = Set(tracks.map(\.fingerprint))
        copy.maps = maps.filter { live.contains($0.value.fingerprint) }
        return copy
    }

    func portable(statistics: Bool) -> Self {
        var clean = withLinkedMaps()
        clean.accounts = accounts?.map { $0.portable() }
        clean.tracks = tracks.map { song in
            var value = song
            value.unavailable = nil
            if !statistics { value.resetStatistics() }
            return value
        }
        clean.history = statistics ? history?.map { row in
            var copy = row
            copy.accountID = nil
            return copy
        } : nil
        return clean
    }

    /// Reject data that can trigger invalid dictionary keys, paths, duration conversions
    /// or unsafe links before it is made visible to any existing screen.
    func validate() throws {
        guard Set(tracks.map(\.id)).count == tracks.count,
              Set(playlists.map(\.id)).count == playlists.count else { throw CloudError.corrupt }
        var lengths = [String:Double]()
        for song in tracks {
            guard song.filename.safeLeaf, song.filename.utf8.count <= 255,
                  song.fingerprint.isSHA256,
                  song.duration.isFinite, (0...1e9).contains(song.duration),
                  song.bpm.map({ $0.isFinite && (0...1e6).contains($0) }) ?? true,
                  song.title.utf8.count < 65536, song.displayLyrics.utf8.count <= 1_000_000,
                  (song.userLyrics?.utf8.count ?? 0) <= 1_000_000,
                  (song.downloadedTimedLyrics?.utf8.count ?? 0) <= OfflineSyncedLyrics.maxBytes,
                  (song.downloadedPlainLyrics?.utf8.count ?? 0) <= OfflineSyncedLyrics.maxBytes,
                  song.vionTheme?.valid != false, (0...1_000_000_000).contains(song.completions),
                  (0...1_000_000_000_000).contains(song.best),
                  (song.modeBests ?? [:]).values.allSatisfy({ (0...1_000_000_000_000).contains($0) }),
                  (song.modeCompletions ?? [:]).values.allSatisfy({ (0...1_000_000_000).contains($0) }),
                  (song.deviceClears ?? [:]).values.allSatisfy({ $0.values.allSatisfy({ (0...1_000_000_000).contains($0) }) })
                  else { throw CloudError.corrupt }
            if let ref = song.cloud {
                guard ref.file.name.safeLeaf, ref.file.audio, ref.filename == song.filename,
                      ref.file.bytes.map({ (1...Int64.max/2).contains($0) }) ?? true,
                      ref.digest?.isSHA256 != false, ref.file.sha256?.isSHA256 != false,
                      (ref.digest ?? ref.key) == song.fingerprint else { throw CloudError.corrupt }
            } else {
                let ext = (song.filename as NSString).pathExtension
                let base = (song.filename as NSString).deletingPathExtension
                guard UUID(uuidString:base) == song.id, ext.count <= 16,
                      ext.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
                      !["jpg","png","jpeg","json","spectrum"].contains(ext.lowercased()) else { throw CloudError.corrupt }
            }
            if let credit = song.archiveCredit {
                for url in [credit.details,credit.license] {
                    guard ["https","http"].contains(url.scheme ?? ""), url.host != nil,
                          url.user == nil, url.password == nil else { throw CloudError.corrupt }
                }
            }
            lengths[song.fingerprint] = max(lengths[song.fingerprint] ?? 0,song.duration)
        }
        let slots = accounts ?? []
        let folders = slots.flatMap(\.folders)
        let ids = slots.map(\.id) + folders.map(\.id)
        guard Set(ids).count == ids.count, (hidden ?? []).allSatisfy(\.isSHA256) else { throw CloudError.corrupt }
        for slot in slots {
            guard slot.hasSafeAddress else { throw CloudError.address }
            if slot.kind.system && !slot.folders.allSatisfy({ $0.path == $0.id.uuidString }) { throw CloudError.corrupt }
        }
        for list in playlists where !list.fingerprints.allSatisfy(\.isSHA256) { throw CloudError.corrupt }
        if let themes {
            guard themes.count <= 40, themes.allSatisfy(\.valid), Set(themes.map(\.id)).count == themes.count else { throw CloudError.corrupt }
        }
        for (key,map) in maps ?? [:] {
            let prefix = map.fingerprint + "|" + map.mode
            guard map.fingerprint.isSHA256, key == prefix || key == prefix + "|Phonon",
                  let duration = lengths[map.fingerprint],
                  VionPackage.validMap(map,duration:duration,fingerprint:map.fingerprint) else { throw CloudError.corrupt }
        }
        if let playback {
            guard playback.position.isFinite, (0...1e9).contains(playback.position), playback.queue.safeForRestore else { throw CloudError.corrupt }
        }
        if let history {
            guard Set(history.map(\.id)).count == history.count else { throw CloudError.corrupt }
            for item in history {
                let counts = [item.score,item.perfect,item.great,item.cool,item.misses,item.skipped,
                              item.maxCombo,item.timingCount,item.stars,item.crowns]
                guard counts.allSatisfy({ (0...1_000_000_000_000).contains($0) }),
                      item.seconds.isFinite, (0...1e9).contains(item.seconds),
                      item.maxRate.isFinite, (0...1e4).contains(item.maxRate) else { throw CloudError.corrupt }
            }
        }
    }
}

extension SavedTrack {
    mutating func resetStatistics() {
        best = 0
        completions = 0
        modeBests = nil
        modeCompletions = nil
        deviceClears = nil
        lastDifficulty = nil
        lastPlayed = nil
    }
    mutating func copyStatistics(_ song: SavedTrack) {
        best = song.best
        completions = song.completions
        modeBests = song.modeBests
        modeCompletions = song.modeCompletions
        deviceClears = song.deviceClears
        lastDifficulty = song.lastDifficulty
        lastPlayed = song.lastPlayed
    }
}

extension String {
    var isSHA256: Bool { utf8.count == 64 && utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
}

enum CloudCategory: String, CaseIterable, Identifiable {
    case library = "Cloud library data", favorites = "Favorites", playlists = "Playlists", playback = "Cloud playback"
    case art = "Cloud covers", audio = "Cloud local audio", maps = "Cloud maps", stats = "Cloud statistics"
    case settings = "Cloud settings data", accounts = "Cloud account list"
    var id: String { rawValue }
}

struct CloudRestoreOptions {
    var categories = Set(CloudCategory.allCases)
    var replace = false
}
