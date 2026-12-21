import Foundation

@main
struct SpectrumStatisticsTests {
    static func check(_ condition: Bool, _ label: String) {
        precondition(condition, label)
    }

    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(SpectrumStatistics.filename)
        let store = SpectrumStatistics(location: url)
        let utc = TimeZone(secondsFromGMT: 0)!
        let start = ISO8601DateFormatter().date(from: "2024-01-01T10:00:00Z")!
        let monday = SpectrumDates.date(SpectrumDates.day(start, zone: utc))
        let song = SpectrumMedia(trackID: UUID(), fingerprint: "one", title: "Трек",
                                 artist: "A", album: "Album", duration: 200)
        func sample(_ position: Double, _ time: Double) -> SpectrumTimeline.Sample {
            .init(position: position, date: start.addingTimeInterval(time), uptime: time, zone: utc)
        }

        // Real time advances during a pause, a stall and a forward seek. None is listening.
        var play = SpectrumTimeline(media: song, source: "library", started: start)
        var events = play.observe(.start, sample(0, 0))
        events += play.observe(.listen, sample(5, 5))
        events += play.observe(.listen, sample(10, 10))
        events += play.observe(.pause, sample(12, 12))
        events += play.observe(.resume, sample(12, 75))
        events += play.observe(.listen, sample(12, 80))
        events += play.observe(.seek, sample(14, 82), seekTo: 150)
        events += play.observe(.next, sample(156, 88))
        check(play.heard == 20 && events.last?.percent == 10, "elapsed and percentage")
        check(events.last?.position == 156, "skip position distinct from listened seconds")
        store.record(play, events: events)
        store.record(play, events: events)
        let stats = try await store.week(start: monday)
        check(stats.count == 1 && stats.completion == 10, "duplicate session ignored")
        check(stats.fastest == 20 && stats.skips.first?.count == 1, "pause and seek are not skips")
        check(stats.track.first?.seconds == 20 && stats.daySeconds[0] == 20, "day and track agree")
        check(stats.grid.count == 7 && stats.grid.flatMap { $0 }.count == 168, "grid")
        try await store.access { db in
            check(try db.scalar("PRAGMA journal_mode") == "wal", "WAL")
            check(try db.scalar("SELECT count(*) FROM events WHERE kind='listen'") == "3", "interval coalescing")
            check(try db.scalar("PRAGMA user_version") == String(SpectrumDB.version), "current schema")
        }

        var repeatPlay = SpectrumTimeline(media: song, source: "wave", started: start)
        store.record(repeatPlay, events: repeatPlay.observe(.start, sample(0, 0)))
        let skipped = repeatPlay.observe(.previous, sample(2, 2))
        store.record(repeatPlay, events: skipped)
        var natural = SpectrumTimeline(media: song, source: "archive", started: start)
        var complete = natural.observe(.start, sample(0, 0))
        complete += natural.observe(.natural, sample(200, 200))
        store.record(natural, events: complete)
        let annual = try await store.year(2024)
        check(annual.count == 3 && annual.skips.count == 1, "natural completion excluded")
        check(annual.mostSkipped.first?.count == 2 && annual.fastest == 2 && annual.average == 11,
              "repeated skip aggregation")
        check(annual.artist.first?.plays == 3 && annual.album.first?.unique == 1, "ranks")

        // Midnight also crosses Monday and the year. No duplicate wall time.
        let midnight = ISO8601DateFormatter().date(from: "2024-01-01T00:00:00Z")!
        var across = SpectrumTimeline(media: song, source: "cloud", started: midnight.addingTimeInterval(-60))
        var split = across.observe(.start, .init(position: 0, date: across.started, uptime: 0, zone: utc))
        split += across.observe(.natural, .init(position: 120, date: midnight.addingTimeInterval(60),
                                                uptime: 120, zone: utc))
        store.record(across, events: split)
        check(try await store.year(2023).grid[6][23] == 1, "Sunday and prior year")
        check(try await store.week(start: monday).grid[0][0] == 1, "Monday")
        check(try await store.firstWeek() == Calendar.current.date(byAdding: .day, value: -7, to: monday),
              "earliest week")
        let plus = TimeZone(secondsFromGMT: 9 * 3600)!
        var travel = SpectrumTimeline(media: song, source: "library", started: start)
        _ = travel.observe(.start, sample(0, 0))
        let old = travel.observe(.listen, .init(position: 60, date: start.addingTimeInterval(60), uptime: 60, zone: plus))
        let new = travel.observe(.listen, .init(position: 120, date: start.addingTimeInterval(120), uptime: 120, zone: plus))
        check(old.first?.hour == 10 && new.first?.hour == 19, "time zone change preserves past")
        let eastern = TimeZone(identifier: "America/New_York")!
        let summer = ISO8601DateFormatter().date(from: "2024-03-10T06:59:30Z")!
        var dst = SpectrumTimeline(media: song, source: "library", started: summer)
        _ = dst.observe(.start, .init(position: 0, date: summer, uptime: 0, zone: eastern))
        let spring = dst.observe(.listen, .init(position: 60, date: summer.addingTimeInterval(60), uptime: 60, zone: eastern))
        check(spring.map(\.hour) == [1, 3] && spring.map(\.seconds) == [30, 30], "DST gap")

        // A live checkpoint, still unclosed when the backup is taken.
        var live = SpectrumTimeline(media: song, source: "library", started: start)
        var pending = live.observe(.start, sample(0, 0))
        pending += live.observe(.listen, sample(60, 60))
        store.record(live, events: pending)
        let backup = try await store.exportBackup()
        defer { try? FileManager.default.removeItem(at: backup.deletingLastPathComponent()) }
        check(backup.lastPathComponent == "SpectrumStatistics-Backup.zip", "backup filename")
        let reopened = SpectrumStatistics(location: url)
        let saved = try await reopened.week(start: monday)
        check(saved.count == 5 && saved.daySeconds[0] == 342, "durable WAL checkpoint")
        let zipCheck = Process()
        zipCheck.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        zipCheck.arguments = ["-t", backup.path]
        try zipCheck.run()
        zipCheck.waitUntilExit()
        check(zipCheck.terminationStatus == 0, "standard ZIP compatibility")

        let target = SpectrumStatistics(location: directory.appendingPathComponent("merged.sqlite"))
        let advanced = live.observe(.listen, sample(90, 90))
        target.record(live, events: advanced)
        try await target.importBackup(backup, replace: false)
        try await target.importBackup(backup, replace: false)
        let merged = try await target.week(start: monday)
        check(merged.count == saved.count && merged.daySeconds[0] == 372, "merge preserves newest checkpoint")
        try await target.importBackup(backup, replace: true)
        check(try await target.week(start: monday).daySeconds[0] == 342, "replace from snapshot")

        var damaged = try Data(contentsOf: backup)
        damaged[damaged.count / 2] ^= 0x80
        let bad = directory.appendingPathComponent("damaged.zip")
        try damaged.write(to: bad)
        do {
            try await target.importBackup(bad, replace: true)
            preconditionFailure("corruption accepted")
        } catch { }
        check(try await target.week(start: monday).daySeconds[0] == 342, "corruption leaves original untouched")
        let oldURL = directory.appendingPathComponent("old.sqlite")
        do {
            let v1 = try SpectrumDB(oldURL)
            for sql in SpectrumDB.tables { try v1.execute(sql) }
            try v1.execute("PRAGMA user_version=1")
            try v1.store(play, events)
        }
        let migrated = SpectrumStatistics(location: oldURL)
        check(try await migrated.week(start: monday).count == 1, "v1 migration retained history")
        try await migrated.access { db in
            check(try db.scalar("PRAGMA user_version") == String(SpectrumDB.version), "migration committed")
            do {
                try db.transaction {
                    try db.execute("DELETE FROM events")
                    throw SpectrumHistoryError.invalidBackup
                }
            } catch SpectrumHistoryError.invalidBackup {}
            check(try db.scalar("SELECT count(*) FROM events WHERE kind='next'") == "1", "rollback")
        }
        try await checkPrecisionAndReasons(directory, start: start, monday: monday, utc: utc, song: song)
        try await checkReplacement(directory, start: start, monday: monday, utc: utc, song: song)
        try await checkMedia(directory, start: start, monday: monday, utc: utc, song: song)
        print("Spectrum statistics: sessions, skips, dates, WAL, migrations, backup and rollback passed")
    }

    @MainActor static func checkReplacement(_ directory: URL, start: Date, monday: Date, utc: TimeZone,
                                             song: SpectrumMedia) async throws {
        let store = SpectrumStatistics(location: directory.appendingPathComponent("playing.sqlite"))
        let empty = try await store.exportBackup()
        defer { try? FileManager.default.removeItem(at: empty.deletingLastPathComponent()) }
        var time = 0.0
        let sample: (Double) -> SpectrumTimeline.Sample = { position in
            .init(position: position, date: start.addingTimeInterval(time), uptime: time, zone: utc)
        }
        let active = SpectrumListener(store: store, sample: sample)
        let paused = SpectrumListener(store: store, sample: sample)
        active.play(song, source: "library") { time }
        paused.play(song, source: "wave") { min(time, 5) }
        time = 5
        active.checkpoint()
        paused.pause()
        let oldGeneration = store.playbackGeneration
        let original = try await store.access { try $0.scalar("SELECT uuid FROM plays WHERE source='library'") }
        try await store.importBackup(empty, replace: true)
        // Simulate an in-flight batch submitted while SQLite was committing.
        var stale = SpectrumTimeline(media: song, source: "obsolete", started: start)
        let staleEvents = stale.observe(.start, sample(5))
        store.record(stale, events: staleEvents, generation: oldGeneration)
        time = 10
        active.checkpoint()
        paused.checkpoint()
        check(try await store.week(start: monday).daySeconds[0] == 5, "replacement drops pre-import listening")
        try await store.access { db in
            check(try db.scalar("SELECT count(*) FROM plays") == "2", "stale writes ignored")
            check(try db.scalar("SELECT uuid FROM plays WHERE source='library'") != original, "fresh session")
            check(try db.scalar("SELECT count(*) FROM events WHERE kind='start' AND position=5") == "2",
                  "both sessions restart from the live playhead")
            check(try db.scalar("SELECT count(*) FROM events WHERE kind='pause'") == "1", "pause preserved")
        }
        active.finish(.next)
        paused.play(song, source: "wave") { time - 5 }
        time = 13
        paused.finish(.previous)
        let week = try await store.week(start: monday)
        check(week.daySeconds[0] == 8 && week.fastest == 3 && week.average == 4, "resumed skip rebased")
    }

    static func checkMedia(_ directory: URL, start: Date, monday: Date, utc: TimeZone,
                           song: SpectrumMedia) async throws {
        func sample(_ time: Double) -> SpectrumTimeline.Sample {
            .init(position: time, date: start.addingTimeInterval(time), uptime: time, zone: utc)
        }
        let original = SpectrumStatistics(location: directory.appendingPathComponent("before.sqlite"))
        let resolved = SpectrumStatistics(location: directory.appendingPathComponent("after.sqlite"))
        let placeholder = SpectrumMedia(trackID: song.trackID, fingerprint: "provider-key", title: "Pending",
                                        artist: "", album: "", duration: 0)
        var play = SpectrumTimeline(media: placeholder, source: "cloud", started: start)
        var events = play.observe(.start, sample(0))
        events += play.observe(.listen, sample(5))
        original.record(play, events: events)
        resolved.record(play, events: events)
        play.media = song
        let advanced = play.observe(.listen, sample(10))
        resolved.record(play, events: advanced)
        let before = try await original.exportBackup()
        defer { try? FileManager.default.removeItem(at: before.deletingLastPathComponent()) }
        let after = try await resolved.exportBackup()
        defer { try? FileManager.default.removeItem(at: after.deletingLastPathComponent()) }
        try await original.importBackup(after, replace: false)
        try await resolved.importBackup(before, replace: false)
        for store in [original, resolved] {
            let week = try await store.week(start: monday)
            check(week.track.first?.id == song.identity && week.track.first?.name == song.title,
                  "latest metadata wins in either merge order")
            check(week.count == 1 && week.daySeconds[0] == 10 && week.completion == 5,
                  "metadata and latest checkpoint agree")
        }
        var paused = SpectrumTimeline(media: placeholder, source: "cloud", started: start)
        var pausedEvents = paused.observe(.start, sample(0))
        pausedEvents += paused.observe(.pause, sample(10))
        original.record(paused, events: pausedEvents)
        paused.media = song
        let end = paused.observe(.stop, sample(10))
        original.record(paused, events: end)
        check(try await original.week(start: monday).completion == 5,
              "duration resolved while paused applies to previously recorded intervals")

        let store = SpectrumStatistics(location: directory.appendingPathComponent("tags.sqlite"))
        let huge = SpectrumMedia(trackID: UUID(), fingerprint: "big", title: String(repeating: "Я", count: 540_000),
                                 artist: "A", album: "Album", duration: 100)
        for (media, source) in [(huge, "cloud"), (song, ""), (song, "library")] {
            var item = SpectrumTimeline(media: media, source: source, started: start)
            var records = item.observe(.start, sample(0))
            records += item.observe(.natural, sample(10))
            store.record(item, events: records)
        }
        let result = try await store.week(start: monday)
        check(result.count == 2 && result.daySeconds[0] == 20, "bad record cannot block subsequent playback")
        check(result.track.first(where: { $0.id == "big" })?.name.hasPrefix("Я") == true,
              "bound oversized tags without losing the observation")
        let backup = try await store.exportBackup()
        defer { try? FileManager.default.removeItem(at: backup.deletingLastPathComponent()) }
        try await store.importBackup(backup, replace: true)
        check(try await store.week(start: monday).count == 2, "backup remains available after invalid input")
    }

    static func checkPrecisionAndReasons(_ directory: URL, start: Date, monday: Date, utc: TimeZone,
                                         song: SpectrumMedia) async throws {
        let store = SpectrumStatistics(location: directory.appendingPathComponent("short.sqlite"))
        let resolved = SpectrumMedia(trackID: song.trackID, fingerprint: "cloud-digest", title: song.title,
                                     artist: song.artist, album: song.album, duration: song.duration)
        check(song.matches(resolved), "resolving the provider fingerprint preserves the current session")
        let reasons: [SpectrumAction] = [.dislike, .later, .tired, .selection, .next, .previous, .natural]
        for (day, reason) in reasons.enumerated() {
            let date = start.addingTimeInterval(Double(day * 86400))
            let seconds = day == 5 ? 29.0 : 25.0
            var play = SpectrumTimeline(media: song, source: "wave", started: date)
            var events = play.observe(.start, .init(position: 0, date: date, uptime: 0, zone: utc))
            events += play.observe(reason, .init(position: seconds, date: date.addingTimeInterval(seconds),
                                                uptime: seconds, zone: utc))
            store.record(play, events: events)
            store.record(play, events: events)
        }
        let week = try await store.week(start: monday)
        check(week.total == 3 && week.best == 5, "round after summing 179 seconds across seven days")
        check(week.peak == 10 && week.hot[10] == 3, "rank exact hour totals before rounding")
        check(week.skips.first?.count == 6, "each feedback action produces exactly one skip")
        let backup = try await store.exportBackup()
        defer { try? FileManager.default.removeItem(at: backup.deletingLastPathComponent()) }
        let target = SpectrumStatistics(location: directory.appendingPathComponent("short-copy.sqlite"))
        try await target.importBackup(backup, replace: true)
        try await target.importBackup(backup, replace: false)
        try await target.access { db in
            check(try db.scalar("SELECT group_concat(reason) FROM (SELECT reason FROM skip_reasons ORDER BY reason)")
                  == "dislike,later,tired", "feedback reasons survive merge without duplicates")
        }
        let v2URL = directory.appendingPathComponent("version-two.sqlite")
        do {
            let v2 = try SpectrumDB(v2URL)
            for sql in SpectrumDB.tables + SpectrumDB.indexes { try v2.execute(sql) }
            try v2.execute("PRAGMA user_version=2")
            var play = SpectrumTimeline(media: song, source: "cloud", started: start)
            var events = play.observe(.start, .init(position: 0, date: start, uptime: 0, zone: utc))
            events += play.observe(.next, .init(position: 45, date: start.addingTimeInterval(45), uptime: 45, zone: utc))
            try v2.store(play, events)
        }
        try await target.access { db in
            try db.restore(v2URL, replace: true)
            check(try db.scalar("SELECT count(*) FROM skip_reasons") == "0", "replace clears old feedback")
        }
        check(try await target.week(start: monday).fastest == 45, "older snapshot remains importable")
        let migrated = SpectrumStatistics(location: v2URL)
        try await migrated.access { db in
            check(try db.scalar("SELECT count(*) FROM skip_reasons") == "0", "v2 migration installed reason table")
            check(try db.scalar("SELECT count(*) FROM events") == "3", "v2 migration retained events")
        }
    }
}
