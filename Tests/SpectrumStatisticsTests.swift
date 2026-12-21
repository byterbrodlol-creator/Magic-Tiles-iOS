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
            check(try db.scalar("PRAGMA user_version") == "2", "migration committed")
            do {
                try db.transaction {
                    try db.execute("DELETE FROM events")
                    throw SpectrumHistoryError.invalidBackup
                }
            } catch SpectrumHistoryError.invalidBackup {}
            check(try db.scalar("SELECT count(*) FROM events WHERE kind='next'") == "1", "rollback")
        }
        print("Spectrum statistics: sessions, skips, dates, WAL, migrations, backup and rollback passed")
    }
}
