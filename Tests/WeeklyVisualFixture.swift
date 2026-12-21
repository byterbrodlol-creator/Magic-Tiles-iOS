import SwiftUI
import UIKit

struct WeeklyDragSample: EnvironmentKey {
    static var defaultValue: WeeklyDragSample? { nil }
    let fraction: CGFloat
    let weeks: [SpectrumWeek]
}

extension EnvironmentValues {
    var weeklyDragSample: WeeklyDragSample? {
        get { self[WeeklyDragSample.self] }
        set { self[WeeklyDragSample.self] = newValue }
    }
}

/// Simulator-only. Never linked into the IPA. Use the same frozen activity as
/// the five calendar weeks in the HTML, with locally drawn, non-personal artwork.
struct WeeklyVisualFixture: View {
    @StateObject private var player = OfflinePlayback()
    @StateObject private var model = WeeklyReportModel()
    @State private var theme: WeeklyTheme = .spectrum
    @State private var mode = ""
    @State private var avatar: String?
    @State private var calendar = false
    @State private var weeks: [SpectrumWeek] = []
    private let profileName = "Spectrum QA"
    private let documents = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
    private var scenario: String { ProcessInfo.processInfo.environment["WEEKLY_DEVICE"] ?? "iphone" }

    var body: some View {
        Group {
            if mode.isEmpty { ProgressView() }
            else {
                screen.id(theme.rawValue + mode)
                    .environment(\.musicAppearance, theme)
                    .environment(\.locale, L10n.locale)
                    .preferredColorScheme(.dark)
            }
        }
        .task {
            do { try await capture() }
            catch {
                let errorFile = documents.appendingPathComponent("weekly-error")
                try? String(describing: error).write(to: errorFile, atomically: true, encoding: .utf8)
            }
        }
    }

    private func face(_ size: CGFloat) -> ProfileAvatar {
        ProfileAvatar(symbol: "person", jpeg: avatar, size: size, nickname: profileName)
    }

    @ViewBuilder private var screen: some View {
        if mode == "settings" || mode.hasPrefix("pull-") {
            let percent = Int(mode.dropFirst(5))
            let style = ProfileAppearance(primary: "#456AC6", secondary: "#AD4578",
                                          particleColor: "#FFE9BE", preset: "Sparkles")
            let profile = AccountProfile(id: "weekly-fixture", username: "spectrum", nickname: profileName,
                                         avatar: "music.note", avatarJpeg: avatar, createdMs: 0, revision: 1,
                                         appearance: style.encoded)
            GeometryReader { _ in
                OfflinePlayerSettings(player: player, theme: .constant("Classic"), vinylStyle: .constant(true),
                                      vinylMotion: .constant(true), accent: theme.accent, sleepMinutes: 0,
                                      setSleep: { _ in }, close: {}, embedded: true,
                                      weeklyProfile: profile)
                    .environment(\.weeklyDragSample, percent.map {
                        WeeklyDragSample(fraction: CGFloat($0) / 100, weeks: weeks)
                    })
                    // A saturated underlay makes even partial bleed from a
                    // player below the settings surface visible in captures.
                    .background(percent == nil ? Color.clear : Color(red: 1, green: 0, blue: 1))
            }
        } else if mode == "save-panel" {
            WeeklyStoryPreview(card: WeeklyStoryCard(week: model.week, index: 0), theme: theme,
                               motion: false, presentShareSheet: false)
        } else if mode.hasPrefix("story-"), let index = Int(mode.dropFirst(6)) {
            WeeklyStories(week: model.week, previous: model.previous, theme: theme, name: profileName,
                          avatar: face(30), hours: false, compare: true, motion: false, initialScene: index)
        } else {
            GeometryReader { proxy in
                let landscape = proxy.size.height <= 510 && proxy.size.width >= 540
                let width = min(proxy.size.width, landscape ? 900 : 510)
                ZStack {
                    theme.base.ignoresSafeArea()
                    if theme.glass {
                        WeeklyArt(id: model.week.track.dropFirst().first?.trackID)
                            .saturation(1.7).blur(radius: 56).opacity(0.37)
                            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.83)],
                                                    startPoint: .top, endPoint: .bottom))
                            .ignoresSafeArea()
                    }
                    report(width, landscape)
                        .frame(width: width)
                        .overlay(alignment: .bottom) {
                            WeeklyHandle(theme: theme, progress: 1)
                        }
                    if mode == "picker" {
                        WeeklyPicker(model: model, theme: theme, close: {}).frame(width: width)
                    }
                }
            }
        }
    }

    private func report(_ width: CGFloat, _ landscape: Bool) -> some View {
        let top = ["track", "artist", "album", "detail", "expanded", "sort-plays", "sort-time-ascending"].contains(mode)
        let category = mode == "artist" ? 1 : mode == "album" ? 2 : 0
        let section: String? = top ? "top" : (mode == "heat" || mode == "selected") ? "heat" : nil
        let chart = mode == "graph" ? 0 : (mode == "table" || mode == "previous") ? 2 : 1
        return VStack(spacing: 0) {
            WeeklyHeader(theme: theme, width: width, landscape: landscape, close: {})
                .frame(height: 64)
                .overlay(alignment: .leading) {
                    face(36).overlay(Circle().strokeBorder(.white, lineWidth: 1))
                        .padding(.leading, theme.pad(width, landscape: landscape))
                }
            WeeklyReport(model: model, theme: theme, name: profileName, avatar: face(30), width: width,
                         landscape: landscape, motion: false, progress: 1, calendar: $calendar,
                         initialMode: chart, initialCategory: category, initialSection: section,
                         expand: mode == "expanded", detail: mode == "detail" ? model.week.track.first?.id : nil,
                         initialSort: mode == "sort-plays" ? .plays : .minutes,
                         descending: mode != "sort-time-ascending", initialCell: mode == "selected" ? 69 : nil)
        }
    }

    @MainActor private func capture() async throws {
        let owner = "weekly-fixture"
        let key = ProfileCardEffect.key(owner)
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: key)
        let style = ProfileAppearance(primary: "#456AC6", secondary: "#AD4578", preset: "Sparkles")
        guard ProfileCardEffect.saved(owner) == .inherit,
              ProfileCardEffect.inherit.card(style) == style,
              ProfileCardEffect.off.card(style).preset == "Off",
              ProfileCardEffect.stars.card(style).primary == style.primary,
              ProfileAppearance.decode(style.encoded) == style else { throw CocoaError(.coderInvalidValue) }
        defaults.set(ProfileCardEffect.stars.rawValue, forKey: key)
        guard ProfileCardEffect.saved(owner).starsOnCard,
              ProfileCardEffect.saved("other-weekly-fixture") == .inherit else { throw CocoaError(.coderInvalidValue) }
        if scenario == "interaction" {
            theme = (MusicAppearance(rawValue: UserDefaults.standard.string(forKey: MusicAppearance.key) ?? "") ?? .spectrum).effective
            avatar = WeeklyFixtureData.art(50)?.base64EncodedString()
            mode = "settings"
            return
        }
        let samples = try WeeklyFixtureData.make()
        guard samples.count == 5, let latest = samples.last else { throw CocoaError(.fileReadCorruptFile) }
        avatar = WeeklyFixtureData.art(50)?.base64EncodedString()
        weeks = samples
        model.fixture(samples, index: 4)
        await WeeklyStoryCard.preload(latest)
        let ready = documents.appendingPathComponent("weekly-ready")
        let exports = documents.appendingPathComponent("weekly-exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let historical = ["week-1": 1, "week-2": 2, "week-3": 3, "previous": 3]
        let allCases = ["settings", "pull-25", "pull-50", "pull-75", "week-1", "week-2", "week-3", "previous", "save-panel", "compare-off", "selected-day", "sort-plays", "sort-time-ascending", "selected", "ring", "graph", "table", "hours", "picker", "track", "artist", "album",
                        "detail", "expanded", "heat", "story-0", "story-1", "story-2", "story-3", "story-4"]
        let modes = scenario == "iphone" ? allCases : ["ring", "table", "detail", "heat", "story-0", "story-4"]
        let themes: [(String, WeeklyTheme)] = [("spectrum", .spectrum), ("classic", .classic), ("liquid", .liquid)]
        for (skin, appearance) in themes {
            if scenario == "iphone" {
                for index in 0..<5 {
                    let image = WeeklyStoryExport.render(week: latest, theme: appearance, index: index)
                    guard image.cgImage?.width == 1080, image.cgImage?.height == 1920,
                          let bytes = image.pngData(), UIImage(data: bytes)?.cgImage?.width == 1080
                    else { throw CocoaError(.fileWriteUnknown) }
                    try bytes.write(to: exports.appendingPathComponent("\(skin)-story-\(index).png"), options: .atomic)
                }
            }
            UserDefaults.standard.set(appearance.rawValue, forKey: MusicAppearance.key)
            theme = appearance
            for key in modes {
                model.fixture(samples, index: historical[key] ?? 4)
                if key == "selected-day" { model.day = 1 }
                UserDefaults.standard.set(key != "compare-off", forKey: WeeklyPreference.compare)
                UserDefaults.standard.set(key == "hours", forKey: WeeklyPreference.hours)
                mode = key
                // Leave the screen in place until the host has taken its screenshot.
                try await Task.sleep(nanoseconds: key == "save-panel" ? 2_500_000_000 : 650_000_000)
                try "\(skin)/\(key)".write(to: ready, atomically: true, encoding: .utf8)
                for _ in 0..<2100 {
                    if !FileManager.default.fileExists(atPath: ready.path) { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                if FileManager.default.fileExists(atPath: ready.path) { throw URLError(.timedOut) }
            }
        }
        try "done".write(to: ready, atomically: true, encoding: .utf8)
    }
}

private enum WeeklyFixtureData {
    static func art(_ seed: Int) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 480), format: format)
        return renderer.image { renderer in
            let context = renderer.cgContext
            let tint = CGFloat((seed * 137 + 14) % 360) / 360
            let dark = UIColor(hue: tint, saturation: 0.6, brightness: 0.22, alpha: 1)
            let light = UIColor(hue: tint, saturation: 0.5, brightness: 0.94, alpha: 1)
            context.setFillColor(dark.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 480))
            context.setStrokeColor(light.cgColor)
            context.setLineWidth(4)
            for i in 0..<41 {
                let x = CGFloat(i * 6 + seed % 3 * 20)
                context.strokeEllipse(in: CGRect(x: x, y: x * 0.6 - 72, width: 384 - x, height: 536 - x))
            }
            let caption = String(format: "%02d", seed + 1) as NSString
            caption.draw(at: CGPoint(x: 24, y: 336), withAttributes: [
                .font: UIFont.systemFont(ofSize: 103, weight: .black), .foregroundColor: UIColor.white
            ])
        }.jpegData(compressionQuality: 0.92)
    }

    static func make() throws -> [SpectrumWeek] {
        let folder = try SongLibrary.trackFolder()
        var identifiers = [Int: UUID]()
        var weeks = [SpectrumWeek]()
        let calendar = Calendar(identifier: .gregorian)
        func series(_ value: String) -> [Int] { value.split(separator: ",").compactMap { Int($0) } }
        guard let file = Bundle.main.url(forResource: "WeeklyFixture", withExtension: "txt") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let activity = try String(contentsOf: file, encoding: .utf8)
        for line in activity.split(separator: "\n") {
            let fields = line.components(separatedBy: "|")
            if fields[0] == "week" {
                guard let day = Int(fields[1]), let count = Int(fields[2]),
                      let start = calendar.date(from: DateComponents(year: 2026, month: day >= 16 ? 11 : 12, day: day))
                else { throw CocoaError(.fileReadCorruptFile) }
                let minutes = series(fields[3])
                var value = SpectrumWeek(start: start, minutes: minutes, grid: [], count: count)
                value.dayPlays = day == 14 ? [37,44,29,55,49,75,69] : [31,35,39,28,39,61,49]
                value.daySeconds = minutes.map { Double($0 * 60) }
                weeks.append(value)
                continue
            }
            let i = weeks.count - 1
            if fields[0] == "hours" {
                weeks[i].grid.append(series(fields[1]))
                continue
            }
            guard fields.count == 12, let number = Int(fields[1]), let cover = Int(fields[2]),
                  let duration = Double(fields[7]), let minutes = Int(fields[8]),
                  let plays = Int(fields[9]), let unique = Int(fields[10])
            else { throw CocoaError(.fileReadCorruptFile) }
            let uuid = identifiers[cover] ?? UUID()
            if identifiers[cover] == nil {
                guard let data = art(cover) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: folder.appendingPathComponent(uuid.uuidString + ".jpg"), options: .atomic)
                identifiers[cover] = uuid
            }
            let row = SpectrumRank(id: fields[0] + String(format: "%03d", number), trackID: uuid,
                                   name: fields[3], sub: fields[4], album: fields[5], year: fields[6],
                                   minutes: minutes, plays: plays, byDay: series(fields[11]),
                                   unique: unique, seconds: Double(minutes * 60), duration: duration)
            switch fields[0] {
            case "track": weeks[i].track.append(row)
            case "album": weeks[i].album.append(row)
            case "artist": weeks[i].artist.append(row)
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
        for week in weeks {
            guard week.grid.count == 7, week.grid.allSatisfy({ $0.count == 24 }),
                  week.grid.map({ $0.reduce(0, +) }) == week.minutes,
                  week.track.reduce(0, { $0 + $1.minutes }) == week.total,
                  week.track.reduce(0, { $0 + $1.plays }) == week.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return weeks
    }
}
