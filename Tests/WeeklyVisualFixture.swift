import SwiftUI
import UIKit

/// Simulator-only. Never linked into the IPA. Use the same frozen activity as
/// the two latest weeks in the HTML, with locally drawn, non-personal artwork.
struct WeeklyVisualFixture: View {
    @StateObject private var player = OfflinePlayback()
    @StateObject private var model = WeeklyReportModel()
    @State private var theme: WeeklyTheme = .spectrum
    @State private var mode = ""
    @State private var avatar: String?
    @State private var calendar = false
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
        if mode == "settings" {
            let profile = AccountProfile(id: "weekly-fixture", username: "spectrum", nickname: profileName,
                                         avatar: "music.note", avatarJpeg: avatar, createdMs: 0, revision: 1)
            GeometryReader { proxy in
                OfflinePlayerSettings(player: player, theme: .constant("Classic"), vinylStyle: .constant(true),
                                      vinylMotion: .constant(true), accent: theme.accent, sleepMinutes: 0,
                                      setSleep: { _ in }, close: {}, embedded: true,
                                      weeklyProfile: profile, stageHeight: proxy.size.height)
            }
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
                            WeeklyHandle(theme: theme, motion: false, pressed: false, raised: true)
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
        let chart = mode == "graph" ? 0 : mode == "table" ? 2 : 1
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
        let samples = try WeeklyFixtureData.make()
        guard let latest = samples.last, let prior = samples.first else { throw CocoaError(.fileReadCorruptFile) }
        avatar = WeeklyFixtureData.art(50)?.base64EncodedString()
        model.fixture(latest, prior)
        await WeeklyStoryCard.preload(latest)
        let ready = documents.appendingPathComponent("weekly-ready")
        let exports = documents.appendingPathComponent("weekly-exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let allCases = ["settings", "compare-off", "selected-day", "sort-plays", "sort-time-ascending", "selected", "ring", "graph", "table", "hours", "picker", "track", "artist", "album",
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
                model.day = key == "selected-day" ? 1 : latest.best
                UserDefaults.standard.set(key != "compare-off", forKey: WeeklyPreference.compare)
                UserDefaults.standard.set(key == "hours", forKey: WeeklyPreference.hours)
                mode = key
                // Leave the screen in place until the host has taken its screenshot.
                try await Task.sleep(nanoseconds: 650_000_000)
                try "\(skin)/\(key)".write(to: ready, atomically: true, encoding: .utf8)
                for _ in 0..<300 {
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
        for line in activity.split(separator: "\n") {
            let fields = line.components(separatedBy: "|")
            if fields[0] == "week" {
                guard let day = Int(fields[1]), let count = Int(fields[2]),
                      let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: day))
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

    // week | day in Dec 2026 | play count | daily minutes
    // hours | 24 minute values for a day
    // kind | ID | artwork | name | subtitle | album | year | length | minutes | plays | unique | daily minutes
    private static let activity = """
    week|7|282|116,136,157,102,142,225,182
    hours|0,0,0,0,0,0,0,0,0,0,0,0,0,21,0,0,0,0,29,36,21,0,7,2
    hours|0,0,0,0,0,0,0,0,28,0,0,0,0,0,0,0,0,0,60,19,0,11,0,18
    hours|0,0,0,0,0,0,0,0,5,0,0,0,0,11,11,29,0,0,0,25,17,27,32,0
    hours|0,0,0,0,0,0,12,0,0,0,0,0,0,0,0,0,0,0,0,0,8,0,50,32
    hours|0,0,0,0,0,0,0,11,0,0,0,0,30,0,0,0,0,7,15,0,0,20,27,32
    hours|0,0,0,0,0,0,0,0,60,0,0,0,0,0,0,27,30,14,10,0,0,39,27,18
    hours|0,0,0,0,0,0,0,0,0,0,0,0,14,0,0,0,14,0,31,44,0,44,13,22
    track|44|4|Genesis|Grimes|Visions|2012|255|181|47|1|24,32,19,12,29,35,30
    track|48|5|REALiTi|Grimes|Art Angels|2015|307|149|33|1|14,24,30,4,18,39,20
    track|0|0|Vanished|Crystal Castles|Crystal Castles|2008|243|138|38|1|11,12,29,12,23,14,37
    track|55|9|Begin Again|Purity Ring|Another Eternity|2015|217|68|22|1|3,7,9,12,13,15,9
    track|45|4|Oblivion|Grimes|Visions|2012|251|67|18|1|16,7,0,0,4,18,22
    track|62|11|Sulk|TR/ST|TRST|2010|378|63|11|1|6,6,24,5,11,11,0
    track|1|0|Crimewave|Crystal Castles|Crystal Castles|2008|258|59|15|1|4,4,12,8,0,20,11
    track|60|9|Stranger Than Earth|Purity Ring|Another Eternity|2015|259|32|8|1|0,8,4,0,0,16,4
    track|71|15|Candy Walls|TR/ST|Candy Walls / Trinity|2011|278|21|5|1|0,4,5,4,4,0,4
    track|57|9|Heartsigh|Purity Ring|Another Eternity|2015|199|20|7|1|3,0,6,0,3,5,3
    track|43|3|Char|Crystal Castles|Char|2016|188|18|6|1|3,3,0,3,0,6,3
    track|63|11|Shoom|TR/ST|TRST|2010|326|18|4|1|0,5,0,9,4,0,0
    track|52|8|Fineshrine|Purity Ring|Shrines|2012|210|15|5|1|3,0,3,6,0,3,0
    track|46|5|Kill V. Maim|Grimes|Art Angels|2015|246|15|4|1|3,0,0,0,4,0,8
    track|69|13|Capitol|TR/ST|Joyland|2017|294|14|3|1|0,0,0,9,0,5,0
    track|50|6|4Æm|Grimes|Miss Anthropocene (Deluxe Edition)|2019|271|13|3|1|0,0,9,0,0,4,0
    track|65|12|Bicep|TR/ST|The Destroyer, Vol. 1|2014|277|13|3|1|0,0,0,4,0,4,5
    track|2|0|Untrust Us|Crystal Castles|Crystal Castles|2008|186|12|4|1|0,0,0,3,6,0,3
    track|7|0|Courtship Dating|Crystal Castles|Crystal Castles|2008|210|12|4|1|3,3,0,3,0,3,0
    track|47|5|Flesh without Blood|Grimes|Art Angels|2015|265|12|3|1|8,0,0,0,0,0,4
    track|3|0|Alice Practice|Crystal Castles|Crystal Castles|2008|161|11|5|1|0,2,1,0,2,3,3
    track|67|12|Unbleached|TR/ST|The Destroyer, Vol. 1|2014|219|11|4|1|2,3,0,3,0,3,0
    track|6|0|Air War|Crystal Castles|Crystal Castles|2008|252|11|3|1|4,0,3,0,0,0,4
    track|68|12|Grouch|TR/ST|The Destroyer, Vol. 1|2014|214|9|3|1|0,0,0,0,0,3,6
    track|66|12|Colossal|TR/ST|The Destroyer, Vol. 1|2014|310|9|2|1|0,0,0,0,0,9,0
    track|70|14|Iris|TR/ST|The Destroyer, Vol. 2|2019|318|9|2|1|0,4,0,5,0,0,0
    track|64|11|F.T.F.|TR/ST|TRST|2010|249|8|2|1|4,0,0,0,4,0,0
    track|5|0|Xxzxcuzx Me|Crystal Castles|Crystal Castles|2008|114|6|3|1|2,0,0,0,2,2,0
    track|54|8|Obedear|Purity Ring|Shrines|2012|210|6|2|1|0,0,0,0,0,3,3
    track|58|9|Repetition|Purity Ring|Another Eternity|2015|219|6|2|1|0,3,0,0,3,0,0
    track|59|9|Push Pull|Purity Ring|Another Eternity|2015|208|6|2|1|0,0,3,0,3,0,0
    track|4|0|Magic Spells|Crystal Castles|Crystal Castles|2008|367|6|1|1|0,6,0,0,0,0,0
    track|56|9|Bodyache|Purity Ring|Another Eternity|2015|173|5|2|1|0,3,0,0,0,2,0
    track|9|0|1991|Crystal Castles|Crystal Castles|2008|114|4|2|1|0,0,0,0,2,2,0
    track|51|7|Player Of Games|Grimes|Player Of Games|2021|246|4|1|1|0,0,0,0,4,0,0
    track|8|0|Good Time|Crystal Castles|Crystal Castles|2008|176|3|1|1|3,0,0,0,0,0,0
    track|49|5|Venus Fly (feat. Janelle Monáe)|Grimes|Art Angels|2015|226|3|1|1|0,0,0,0,3,0,0
    track|53|8|Lofticries|Purity Ring|Shrines|2012|240|3|1|1|0,0,0,0,0,0,3
    artist|1|31|Grimes|Арт-поп|||0|444|110|8|65,63,58,16,62,96,84
    artist|0|30|Crystal Castles|Электронная музыка|||0|280|82|11|30,30,45,29,35,50,61
    artist|3|33|TR/ST|Дарквейв|||0|175|39|10|12,22,29,39,23,35,15
    artist|2|32|Purity Ring|Синти-поп|||0|161|51|9|9,21,25,18,22,44,22
    album|0|0|Crystal Castles|Crystal Castles|Crystal Castles|2008|0|262|76|10|27,27,45,26,35,44,58
    album|4|4|Visions|Grimes|Visions|2012|0|248|65|2|40,39,19,12,33,53,52
    album|5|5|Art Angels|Grimes|Art Angels|2015|0|179|41|4|25,24,30,4,25,39,32
    album|9|9|Another Eternity|Purity Ring|Another Eternity|2015|0|137|43|6|6,21,22,12,22,38,16
    album|11|11|TRST|TR/ST|TRST|2010|0|89|17|3|10,11,24,14,19,11,0
    album|12|12|The Destroyer, Vol. 1|TR/ST|The Destroyer, Vol. 1|2014|0|42|12|4|2,3,0,7,0,19,11
    album|8|8|Shrines|Purity Ring|Shrines|2012|0|24|8|3|3,0,3,6,0,6,6
    album|15|15|Candy Walls / Trinity|TR/ST|Candy Walls / Trinity|2011|0|21|5|1|0,4,5,4,4,0,4
    album|3|3|Char|Crystal Castles|Char|2016|0|18|6|1|3,3,0,3,0,6,3
    album|13|13|Joyland|TR/ST|Joyland|2017|0|14|3|1|0,0,0,9,0,5,0
    album|6|6|Miss Anthropocene (Deluxe Edition)|Grimes|Miss Anthropocene (Deluxe Edition)|2019|0|13|3|1|0,0,9,0,0,4,0
    album|14|14|The Destroyer, Vol. 2|TR/ST|The Destroyer, Vol. 2|2019|0|9|2|1|0,4,0,5,0,0,0
    album|7|7|Player Of Games|Grimes|Player Of Games|2021|0|4|1|1|0,0,0,0,4,0,0
    week|14|358|128,165,104,197,174,276,240
    hours|29,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,0,0,0,0,0,59,7,18
    hours|0,0,0,0,0,0,0,0,0,0,0,0,8,28,0,0,0,0,1,0,43,28,0,57
    hours|0,0,0,0,0,0,0,0,0,0,0,14,0,0,0,0,0,0,30,0,0,12,48,0
    hours|0,0,0,0,0,0,0,28,0,17,14,0,0,0,0,0,0,0,18,0,43,12,43,22
    hours|0,0,0,0,0,0,0,0,0,29,0,0,8,0,16,0,0,0,0,5,38,29,49,0
    hours|0,16,0,0,0,0,0,7,0,9,0,0,13,41,0,0,0,0,50,60,29,0,29,22
    hours|26,0,0,0,0,0,0,0,26,22,0,0,7,0,0,0,0,19,11,17,34,60,10,8
    track|0|0|Vanished|Crystal Castles|Crystal Castles|2008|243|223|61|1|23,46,10,42,18,38,46
    track|44|4|Genesis|Grimes|Visions|2012|255|138|36|1|8,14,12,27,26,31,20
    track|62|11|Sulk|TR/ST|TRST|2010|378|105|19|1|6,11,22,11,16,28,11
    track|52|8|Fineshrine|Purity Ring|Shrines|2012|210|91|31|1|6,18,6,24,12,18,7
    track|32|2|Kerosene|Crystal Castles|(III)|2012|192|78|26|1|12,3,6,12,15,15,15
    track|17|1|Not In Love|Crystal Castles|(II)|2010|227|73|22|1|7,3,14,0,6,27,16
    track|45|4|Oblivion|Grimes|Visions|2012|251|57|15|1|8,0,4,7,10,20,8
    track|55|9|Begin Again|Purity Ring|Another Eternity|2015|217|42|13|1|6,3,0,6,4,20,3
    track|4|0|Magic Spells|Crystal Castles|Crystal Castles|2008|367|35|6|1|0,12,5,0,6,6,6
    track|65|12|Bicep|TR/ST|The Destroyer, Vol. 1|2014|277|34|8|1|0,8,0,13,0,13,0
    track|47|5|Flesh without Blood|Grimes|Art Angels|2015|265|32|8|1|8,4,0,0,4,8,8
    track|50|6|4Æm|Grimes|Miss Anthropocene (Deluxe Edition)|2019|271|25|6|1|4,4,0,4,0,4,9
    track|69|13|Capitol|TR/ST|Joyland|2017|294|23|5|1|0,9,5,0,0,9,0
    track|60|9|Stranger Than Earth|Purity Ring|Another Eternity|2015|259|20|5|1|4,4,0,4,0,4,4
    track|63|11|Shoom|TR/ST|TRST|2010|326|20|4|1|5,0,5,5,5,0,0
    track|54|8|Obedear|Purity Ring|Shrines|2012|210|19|7|1|0,0,3,3,0,1,12
    track|1|0|Crimewave|Crystal Castles|Crystal Castles|2008|258|19|5|1|0,0,0,7,0,4,8
    track|10|0|Knights|Crystal Castles|Crystal Castles|2008|194|18|6|1|0,3,6,3,3,0,3
    track|61|10|Asido|Purity Ring|Asido|2017|221|17|5|1|6,3,0,4,0,0,4
    track|71|15|Candy Walls|TR/ST|Candy Walls / Trinity|2011|278|16|4|1|0,0,0,0,4,4,8
    track|2|0|Untrust Us|Crystal Castles|Crystal Castles|2008|186|14|5|1|0,0,0,3,5,0,6
    track|56|9|Bodyache|Purity Ring|Another Eternity|2015|173|14|5|1|3,3,0,3,0,0,5
    track|49|5|Venus Fly (feat. Janelle Monáe)|Grimes|Art Angels|2015|226|14|4|1|3,0,0,0,8,3,0
    track|48|5|REALiTi|Grimes|Art Angels|2015|307|14|3|1|0,0,0,4,0,0,10
    track|66|12|Colossal|TR/ST|The Destroyer, Vol. 1|2014|310|13|3|1|4,0,0,0,5,4,0
    track|9|0|1991|Crystal Castles|Crystal Castles|2008|114|12|6|1|0,0,4,0,0,4,4
    track|51|7|Player Of Games|Grimes|Player Of Games|2021|246|11|3|1|4,0,0,0,0,3,4
    track|53|8|Lofticries|Purity Ring|Shrines|2012|240|11|3|1|0,0,0,0,4,0,7
    track|8|0|Good Time|Crystal Castles|Crystal Castles|2008|176|10|4|1|0,1,0,0,3,0,6
    track|67|12|Unbleached|TR/ST|The Destroyer, Vol. 1|2014|219|10|3|1|3,0,0,3,0,4,0
    track|7|0|Courtship Dating|Crystal Castles|Crystal Castles|2008|210|9|3|1|0,0,0,6,0,0,3
    track|57|9|Heartsigh|Purity Ring|Another Eternity|2015|199|9|3|1|3,0,0,0,0,3,3
    track|68|12|Grouch|TR/ST|The Destroyer, Vol. 1|2014|214|9|3|1|3,3,0,0,3,0,0
    track|3|0|Alice Practice|Crystal Castles|Crystal Castles|2008|161|8|4|1|0,2,2,0,2,2,0
    track|6|0|Air War|Crystal Castles|Crystal Castles|2008|252|7|2|1|0,4,0,0,3,0,0
    track|64|11|F.T.F.|TR/ST|TRST|2010|249|7|2|1|0,0,0,4,3,0,0
    track|11|0|Love and Caring|Crystal Castles|Crystal Castles|2008|139|6|3|1|0,0,0,2,0,0,4
    track|59|9|Push Pull|Purity Ring|Another Eternity|2015|208|6|2|1|0,0,0,0,3,3,0
    track|46|5|Kill V. Maim|Grimes|Art Angels|2015|246|5|2|1|0,4,0,0,1,0,0
    track|70|14|Iris|TR/ST|The Destroyer, Vol. 2|2019|318|5|1|1|0,0,0,0,5,0,0
    track|58|9|Repetition|Purity Ring|Another Eternity|2015|219|3|1|1|0,3,0,0,0,0,0
    track|5|0|Xxzxcuzx Me|Crystal Castles|Crystal Castles|2008|114|2|1|1|2,0,0,0,0,0,0
    artist|0|30|Crystal Castles|Электронная музыка|||0|514|154|14|44,74,47,75,61,96,117
    artist|1|31|Grimes|Арт-поп|||0|296|77|8|35,26,16,42,49,69,59
    artist|3|33|TR/ST|Дарквейв|||0|242|52|10|21,31,32,36,41,62,19
    artist|2|32|Purity Ring|Синти-поп|||0|232|75|10|28,34,9,44,23,49,45
    album|0|0|Crystal Castles|Crystal Castles|Crystal Castles|2008|0|363|106|12|25,68,27,63,40,54,86
    album|4|4|Visions|Grimes|Visions|2012|0|195|51|2|16,14,16,34,36,51,28
    album|11|11|TRST|TR/ST|TRST|2010|0|132|25|3|11,11,27,20,24,28,11
    album|8|8|Shrines|Purity Ring|Shrines|2012|0|121|41|3|6,18,9,27,16,19,26
    album|9|9|Another Eternity|Purity Ring|Another Eternity|2015|0|94|29|6|16,13,0,13,7,30,15
    album|2|2|(III)|Crystal Castles|(III)|2012|0|78|26|1|12,3,6,12,15,15,15
    album|1|1|(II)|Crystal Castles|(II)|2010|0|73|22|1|7,3,14,0,6,27,16
    album|12|12|The Destroyer, Vol. 1|TR/ST|The Destroyer, Vol. 1|2014|0|66|17|4|10,11,0,16,8,21,0
    album|5|5|Art Angels|Grimes|Art Angels|2015|0|65|17|4|11,8,0,4,13,11,18
    album|6|6|Miss Anthropocene (Deluxe Edition)|Grimes|Miss Anthropocene (Deluxe Edition)|2019|0|25|6|1|4,4,0,4,0,4,9
    album|13|13|Joyland|TR/ST|Joyland|2017|0|23|5|1|0,9,5,0,0,9,0
    album|10|10|Asido|Purity Ring|Asido|2017|0|17|5|1|6,3,0,4,0,0,4
    album|15|15|Candy Walls / Trinity|TR/ST|Candy Walls / Trinity|2011|0|16|4|1|0,0,0,0,4,4,8
    album|7|7|Player Of Games|Grimes|Player Of Games|2021|0|11|3|1|4,0,0,0,0,3,4
    album|14|14|The Destroyer, Vol. 2|TR/ST|The Destroyer, Vol. 2|2019|0|5|1|1|0,0,0,0,5,0,0
    """
}
