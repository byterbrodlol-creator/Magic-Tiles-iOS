import Foundation
import SQLite3

struct SpectrumRank: Identifiable, Sendable {
    let id: String
    var trackID: UUID
    var name: String
    var sub = ""
    var album = ""
    var year = ""
    var minutes = 0
    var plays = 0
    var byDay = Array(repeating: 0, count: 7)
    var unique = 1
    var seconds = 0.0
    var duration = 0.0
}

struct SpectrumSkip: Identifiable, Sendable {
    let id: String
    let trackID: UUID
    let name: String
    let artist: String
    var fastest: Double
    var average: Double
    var count: Int
}

struct SpectrumWeek: Sendable {
    var start: Date
    var minutes = Array(repeating: 0, count: 7)
    var grid = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    var count = 0
    var track: [SpectrumRank] = []
    var artist: [SpectrumRank] = []
    var album: [SpectrumRank] = []
    var skips: [SpectrumSkip] = []
    var completion = 0.0
    var dayPlays = Array(repeating: 0, count: 7)
    var daySeconds = Array(repeating: 0.0, count: 7)
    var hourSeconds: [Double] = []

    // Preserve sub-minute listens across different days and hours. Round
    // exactly once for each displayed figure, after finding the real peaks.
    private var daily: [Double] {
        daySeconds.contains(where: { $0 > 0 }) ? daySeconds : minutes.map { Double($0 * 60) }
    }
    private var hourly: [Double] {
        if hourSeconds.count == 24 { return hourSeconds }
        return (0..<24).map { h in grid.reduce(0.0) { $0 + Double($1[h]) * 60 } }
    }
    var total: Int { Int((daily.reduce(0, +) / 60).rounded()) }
    var hot: [Int] { hourly.map { Int(($0 / 60).rounded()) } }
    var peak: Int { let values = hourly; return values.firstIndex(of: values.max() ?? 0) ?? 0 }
    var best: Int { let values = daily; return values.firstIndex(of: values.max() ?? 0) ?? 0 }
    var fastest: Double { skips.map(\.fastest).min() ?? 0 }
    var average: Double {
        let n = skips.reduce(0) { $0 + $1.count }
        return n > 0 ? skips.reduce(0) { $0 + $1.average * Double($1.count) } / Double(n) : 0
    }
    var mostSkipped: [SpectrumSkip] {
        skips.sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }
}

extension SpectrumStatistics {
    func firstWeek() async throws -> Date? {
        try await access { db in
            guard let raw = try db.scalar("SELECT min(day) FROM events"), let day = Int(raw) else { return nil }
            return SpectrumDates.date(day - SpectrumDates.weekday(day))
        }
    }

    func week(start: Date) async throws -> SpectrumWeek {
        let day = SpectrumDates.day(start)
        let monday = day - SpectrumDates.weekday(day)
        return try await report(monday..<(monday + 7))
    }

    /// The same aggregation over the entire calendar year. Each of the seven
    /// buckets represents a weekday; nothing is rolled over or deleted in January.
    func year(_ year: Int) async throws -> SpectrumWeek {
        let calendar = Calendar(identifier: .gregorian)
        guard (1700...4500).contains(year),
              let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: first)
        else { throw SpectrumHistoryError.unsupportedVersion }
        return try await report(SpectrumDates.day(first)..<SpectrumDates.day(end))
    }

    private func report(_ days: Range<Int>) async throws -> SpectrumWeek {
        try await access { db in
            var totals = SpectrumTotals()
            var cache = [String: SpectrumMedia]()
            try db.execute("""
                SELECT e.play,e.kind,e.day,e.hour,e.seconds,e.heard,e.percent,m.digest,m.payload
                FROM events e JOIN plays p ON p.id=e.play JOIN media m ON m.digest=p.digest
                WHERE e.day>=? AND e.day<? AND e.kind IN ('listen','next','previous','selection')
                ORDER BY e.stamp,e.play,e.seq
                """, [.int(days.lowerBound), .int(days.upperBound)]) { row in
                    let key = SpectrumDB.text(row, 7)
                    let media: SpectrumMedia
                    if let known = cache[key] { media = known }
                    else {
                        media = try JSONDecoder().decode(SpectrumMedia.self, from: SpectrumDB.data(row, 8))
                        cache[key] = media
                    }
                    if SpectrumDB.text(row, 1) == SpectrumAction.listen.rawValue {
                        // The cloud provider can resolve duration during a pause,
                        // after the last interval has already been persisted.
                        let percent = media.duration > 0
                            ? min(100, 100 * sqlite3_column_double(row, 5) / media.duration)
                            : sqlite3_column_double(row, 6)
                        totals.add(media, play: sqlite3_column_int64(row, 0),
                                   day: SpectrumDates.weekday(Int(sqlite3_column_int64(row, 2))),
                                   hour: Int(sqlite3_column_int64(row, 3)),
                                   seconds: sqlite3_column_double(row, 4), percent: percent)
                    } else { totals.skip(media, after: sqlite3_column_double(row, 5)) }
                }
            return totals.report(start: SpectrumDates.date(days.lowerBound))
        }
    }
}

private struct SpectrumTotals {
    struct Rank {
        var row: SpectrumRank
        var days = Array(repeating: 0.0, count: 7)
        var plays = Set<Int64>()
        var items = Set<String>()

        mutating func add(_ media: SpectrumMedia, play: Int64, day: Int, seconds: Double) {
            row.trackID = media.trackID
            row.seconds += seconds
            days[day] += seconds
            plays.insert(play)
            items.insert(media.identity)
        }

        var result: SpectrumRank {
            var value = row
            value.byDay = days.map { Int(($0 / 60).rounded()) }
            value.plays = plays.count
            value.unique = items.count
            value.minutes = Int((row.seconds / 60).rounded())
            return value
        }
    }

    private var tracks = [String: Rank]()
    private var albums = [String: Rank]()
    private var artists = [String: Rank]()
    private var skips = [String: SpectrumSkip]()
    private var completions = [Int64: Double]()
    private var daily = Array(repeating: Set<Int64>(), count: 7)
    private var cells = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)

    mutating func add(_ media: SpectrumMedia, play: Int64, day: Int, hour: Int, seconds: Double, percent: Double) {
        guard cells[day].indices.contains(hour), seconds > 0 else { return }
        completions[play] = max(completions[play] ?? 0, percent)
        daily[day].insert(play)
        cells[day][hour] += seconds
        let track = media.identity
        let artist = media.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let album = artist + "\u{1f}" + media.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tracks[track, default: Rank(row: SpectrumRank(id: track, trackID: media.trackID,
            name: media.title, sub: media.artist, album: media.album, year: media.year,
            duration: media.duration))].add(media, play: play, day: day, seconds: seconds)
        albums[album, default: Rank(row: SpectrumRank(id: album, trackID: media.trackID,
            name: media.album, sub: media.artist, album: media.album, year: media.year))]
            .add(media, play: play, day: day, seconds: seconds)
        artists[artist, default: Rank(row: SpectrumRank(id: artist, trackID: media.trackID,
            name: media.artist, sub: media.genre))].add(media, play: play, day: day, seconds: seconds)
    }

    mutating func skip(_ media: SpectrumMedia, after: Double) {
        var value = skips[media.identity] ?? SpectrumSkip(id: media.identity, trackID: media.trackID,
            name: media.title, artist: media.artist, fastest: after, average: 0, count: 0)
        value.fastest = min(value.fastest, after)
        value.count += 1
        value.average += (after - value.average) / Double(value.count)
        skips[media.identity] = value
    }

    func report(start: Date) -> SpectrumWeek {
        func ranked(_ groups: [String: Rank]) -> [SpectrumRank] {
            groups.values.map(\.result).sorted {
                if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
                if $0.plays != $1.plays { return $0.plays > $1.plays }
                return $0.id < $1.id
            }
        }
        let days = cells.map { $0.reduce(0, +) }
        let hours = (0..<24).map { h in cells.reduce(0.0) { $0 + $1[h] } }
        let skipRows = skips.values.sorted { $0.fastest == $1.fastest ? $0.id < $1.id : $0.fastest < $1.fastest }
        let completion = completions.values.reduce(0, +) / Double(max(1, completions.count))
        return SpectrumWeek(start: start, minutes: days.map { Int(($0 / 60).rounded()) },
                            grid: cells.map { row in row.map { Int(($0 / 60).rounded()) } },
                            count: completions.count, track: ranked(tracks), artist: ranked(artists),
                            album: ranked(albums), skips: skipRows, completion: completion,
                            dayPlays: daily.map(\.count), daySeconds: days, hourSeconds: hours)
    }
}
