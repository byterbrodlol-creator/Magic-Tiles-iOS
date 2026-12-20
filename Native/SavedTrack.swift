import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct SavedTrack: Codable, Identifiable {
    let id: UUID
    var title: String
    var filename: String
    var fingerprint: String
    var duration: Double
    var cloud: CloudTrack? = nil
    var sourceName: String? = nil
    // Only the in-memory Wave preview owns this reference. A restored
    // catalogue must never select artwork from a serialized file path.
    var preview: Preview?
    struct Preview: Codable {
        var url: URL?
        init(_ url: URL?) { self.url = url }
        init(from decoder: Decoder) throws { url = nil }
        func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encodeNil() }
    }
    var smartWaveCover: URL? {
        get { preview?.url }
        set { preview = Preview(newValue) }
    }
    var unavailable: Bool? = nil
    var best: Int = 0
    var completions: Int = 0
    var lastPlayed: Date? = nil
    var modeBests: [String:Int]? = nil
    var modeCompletions: [String:Int]? = nil
    var deviceClears:[String:[String:Int]]? = nil
    var lastDifficulty: String? = nil
    var metadata: TrackMetadata? = nil
    var bpm: Double? = nil
    var favorite: Bool? = nil
    var addedAt: Date? = nil
    var userTitle: String? = nil
    var userArtist: String? = nil
    var customCover: Bool? = nil
    var customCoverVersion: UUID? = nil
    var userLyrics:String? = nil
    var downloadedTimedLyrics: String? = nil
    var downloadedPlainLyrics: String? = nil
    var archiveCredit: ArchiveSourceCredit? = nil
    var vionLyricsEdited:Bool? = nil
    var vionImported:Bool? = nil
    var vionSignerFingerprint:String? = nil
    var vionTheme:SavedGameTheme? = nil
    var displayLyrics:String {
        if let downloadedTimedLyrics { return downloadedTimedLyrics }
        if let userLyrics { return userLyrics }
        if let imported = metadata?.lyrics, !imported.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return imported }
        return downloadedPlainLyrics ?? ""
    }
    var displayTitle: String { if let value=userTitle, !value.isEmpty{return value};if let value=metadata?.title, !value.isEmpty { return value }; return title }
    var artist: String { if let value=userArtist{return value.isEmpty ? "Unknown artist":value};if let value=metadata?.artist, !value.isEmpty { return value }; return "Unknown artist" }
    func record(for mode: Difficulty,engine:ChartEngine=ChartEngine.saved) -> Int { RecordIdentity.best(modeBests ?? [:],engine:engine,mode:mode) }
    func clears(for mode: Difficulty,engine:ChartEngine=ChartEngine.saved) -> Int {
        (modeCompletions ?? [:]).filter{$0.key.hasPrefix(RecordIdentity.preferredPrefix(modeCompletions ?? [:],engine:engine,mode:mode))}.values.reduce(0,+)
    }
    var legacyBest:Int {
        max((modeBests ?? [:]).filter{!$0.key.contains("|")}.values.max() ?? 0,modeBests == nil ? best:0)
    }
    var timeLabel: String {
        guard duration.isFinite, duration > 0, duration < 1e10 else { return "—" }
        let seconds = Int(duration)
        return "\(seconds/60):\(String(format: "%02d",seconds%60))"
    }
}
