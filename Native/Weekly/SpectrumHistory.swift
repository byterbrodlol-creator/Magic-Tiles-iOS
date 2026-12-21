import Foundation

/// A snapshot, not a foreign key into the mutable music library. Files, tokens and lyrics
/// are deliberately excluded. Equal snapshots share one row across plays and devices.
struct SpectrumMedia: Codable, Equatable, Sendable {
    let trackID: UUID
    let fingerprint: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    var year = ""
    var genre = ""
    var bpm: Double?
    var origin: String?
    var hasArtwork = false

    var identity: String { fingerprint.isEmpty ? trackID.uuidString : fingerprint }

    // A cloud item initially has the provider's key. Once the file has been
    // downloaded its fingerprint becomes the digest, but its UUID is stable.
    func matches(_ other: SpectrumMedia) -> Bool {
        trackID == other.trackID || identity == other.identity
    }
}

enum SpectrumAction: String, Sendable {
    case start, listen, pause, resume, seek, next, previous, selection, natural, stop, failure, transition
    case dislike, later, tired

    // Retain the original transport event for old reports and persist a
    // separate reason only when a Wave feedback control initiated the skip.
    var transport: SpectrumAction {
        switch self {
        case .dislike: return .next
        case .later, .tired: return .selection
        default: return self
        }
    }
}

struct SpectrumEvent: Sendable {
    let sequence: Int
    let kind: SpectrumAction
    let time: Date
    let day: Int
    let hour: Int
    let zone: String
    let offset: Int
    let position: Double
    let seconds: Double
    let heard: Double
    let percent: Double
}

/// Local days are integer Gregorian days from 1970-01-01. The offset is captured
/// when music plays, so travelling later does not retroactively move a Sunday.
enum SpectrumDates {
    static func day(_ date: Date, zone: TimeZone = .current) -> Int {
        Int(floor((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86400))
    }

    static func weekday(_ day: Int) -> Int { ((day + 3) % 7 + 7) % 7 }

    static func date(_ day: Int, zone: TimeZone = .current) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Noon avoids missing/ambiguous midnights. Remove the offset at the desired date.
        let noon = Date(timeIntervalSince1970: Double(day) * 86400 + 43200)
        return calendar.startOfDay(for: noon.addingTimeInterval(-Double(zone.secondsFromGMT(for: noon))))
    }
}

/// One physical playback, across pauses, seeks, lock screen and foreground changes.
/// A five-second heartbeat extends one interval row until a discontinuity or hour
/// boundary. The last durable checkpoint is authoritative after process death.
struct SpectrumTimeline {
    struct Sample {
        let position: Double
        var date = Date()
        var uptime = ProcessInfo.processInfo.systemUptime
        var zone = TimeZone.current
    }

    let id = UUID()
    let started: Date
    var media: SpectrumMedia
    let source: String
    private var last: Sample?
    private var sequence = 0
    private var interval: SpectrumEvent?
    private(set) var heard = 0.0
    private(set) var paused = false

    init(media: SpectrumMedia, source: String, started: Date) {
        self.media = media
        self.source = source
        self.started = started
    }

    private mutating func make(_ kind: SpectrumAction, at date: Date, zone: TimeZone,
                               position: Double, adding delta: Double = 0) -> SpectrumEvent {
        let offset = zone.secondsFromGMT(for: date)
        let day = SpectrumDates.day(date, zone: zone)
        let hour = Int(floor((date.timeIntervalSince1970 + Double(offset) - Double(day) * 86400) / 3600))
        var seconds = delta
        if let prior = interval, kind == .listen, prior.day == day, prior.hour == hour,
           prior.zone == zone.identifier, prior.offset == offset {
            seconds += prior.seconds
        } else { sequence += 1 }
        heard += delta
        let event = SpectrumEvent(sequence: sequence, kind: kind, time: date, day: day, hour: hour,
                                  zone: zone.identifier, offset: offset, position: position,
                                  seconds: seconds, heard: heard,
                                  percent: media.duration > 0 ? min(100, 100 * heard / media.duration) : 0)
        interval = kind == .listen ? event : nil
        return event
    }

    /// The transport tells us both where a seek began and where to resume sampling.
    /// No time is inferred from wall clock alone, including after stalls or clock changes.
    mutating func observe(_ action: SpectrumAction, _ sample: Sample,
                          seekTo: Double? = nil) -> [SpectrumEvent] {
        guard sample.position.isFinite, sample.position >= 0 else { return [] }
        var events: [SpectrumEvent] = []
        if let previous = last, !paused {
            let wall = sample.uptime - previous.uptime
            let advance = sample.position - previous.position
            if wall > 0, advance > 0, advance <= wall + 0.25 {
                let elapsed = min(advance, wall)
                let zone = previous.zone
                let end = sample.date
                var cursor = end.addingTimeInterval(-elapsed)
                // Use the *start* of each slice as the local hour key. At a boundary
                // the playhead belongs to the end of the preceding half-open slice.
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                while cursor < end {
                    let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end ?? end
                    let next = hourEnd > cursor ? min(hourEnd, end) : end
                    let amount = next.timeIntervalSince(cursor)
                    let position = sample.position - end.timeIntervalSince(next)
                    events.append(make(.listen, at: cursor, zone: zone, position: position, adding: amount))
                    cursor = next
                }
            }
        }
        let position = seekTo ?? sample.position
        if action != .listen {
            events.append(make(action, at: sample.date, zone: sample.zone, position: position))
        }
        if action == .pause { paused = true }
        if action == .resume { paused = false }
        last = Sample(position: position, date: sample.date, uptime: sample.uptime, zone: sample.zone)
        return events
    }
}
