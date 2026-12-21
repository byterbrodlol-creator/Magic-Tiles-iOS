import SwiftUI
import CryptoKit

typealias WeeklyTheme = MusicAppearance

extension MusicAppearance {
    private func pick(_ s: Int, _ c: Int, _ g: Int) -> Color {
        let v = apple ? (glass ? g : c) : s
        return Color(red: Double(v >> 16) / 255, green: Double((v >> 8) & 255) / 255,
                     blue: Double(v & 255) / 255)
    }
    var ink: Color { pick(0xf5f4ed, 0xfafafa, 0xfafafa) }
    var muted: Color { pick(0xb3b6ae, 0xafafb6, 0xd2ced6) }
    var panel: Color { pick(0x242721, 0x1c1c1e, 0x2b292f).opacity(glass ? 0.77 : 1) }
    var base: Color { pick(0x111310, 0, 0x09090d) }
    var line: Color { Color.white.opacity(apple ? 0.125 : 0.102) }
    var accent: Color { pick(0xdcf8a5, 0xff526f, 0xff8098) }
    var radius: CGFloat { glass ? 27 : apple ? 16 : 0 }

    func pad(_ width: CGFloat, landscape: Bool) -> CGFloat {
        landscape ? 14 : width <= 370 ? 13 : apple ? 18 : 16
    }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular, display: Bool = false) -> Font {
        if display && !apple { return .custom("AvenirNext-Heavy", fixedSize: size).italic() }
        return .system(size: size, weight: weight)
    }
}

extension SpectrumWeek {
    // The mockup assigns one of four colors to each artist. Use a stable
    // bucket across launches, devices and changes of the leading track.
    var tone: Color {
        let name = artist.first?.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !name.isEmpty else { return WeeklyTheme.spectrum.accent }
        let palette = [0xffc3d5, 0xdcf8a5, 0xffd58c, 0x9fe8cf]
        let digest = SHA256.hash(data: Data(("weekly:" + name).utf8))
        let index = digest.withUnsafeBytes { Int($0[0]) % palette.count }
        return WeeklyPlot.color(palette[index])
    }

    func accent(for theme: WeeklyTheme) -> Color {
        theme.apple ? theme.accent : tone
    }
}

private enum WeeklyAccentKey: EnvironmentKey {
    static let defaultValue = WeeklyTheme.spectrum.accent
}

extension EnvironmentValues {
    var weeklyAccent: Color {
        get { self[WeeklyAccentKey.self] }
        set { self[WeeklyAccentKey.self] = newValue }
    }
}

extension View {
    @ViewBuilder func weeklyMaterial(_ theme: WeeklyTheme, radius: CGFloat, fill: Color, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26, *), theme.glass && !UIAccessibility.isReduceTransparencyEnabled {
            self.background(fill.opacity(0.35), in: shape)
                .glassEffect(.regular.interactive(interactive), in: shape)
                .overlay {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.105), .white.opacity(0.018)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.33), .white.opacity(0.10)],
                                                                   startPoint: .top, endPoint: .bottom),
                                                    lineWidth: 0.85))
                        .allowsHitTesting(false)
                }
        } else {
            self.background(theme.glass ? Color(white: 0.13) : fill, in: shape)
        }
    }
}

enum WeeklyText {
    static func text(_ key: String) -> String { L10n.text(key) }
    static var days: [String] { ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"].map(text) }
    static var fullDays: [String] {
        ["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"].map(text)
    }
    static func count(_ n: Int) -> String {
        let digits = String(n)
        return digits.enumerated().map { index, c in
            (index > 0 && (digits.count - index) % 3 == 0 ? "\u{2009}" : "") + String(c)
        }.joined()
    }
    static func time(_ minutes: Int) -> String {
        if minutes < 0 { return "−" + time(-minutes) }
        let h = minutes / 60, m = minutes % 60
        var parts = [String]()
        if h > 0 { parts.append("\(h) " + text("hr")) }
        if m > 0 || h == 0 { parts.append("\(m) " + text("min")) }
        return parts.joined(separator: " ")
    }
    static func monday(_ date: Date) -> Date {
        let day = SpectrumDates.day(date)
        return SpectrumDates.date(day - SpectrumDates.weekday(day))
    }
    static func shift(_ date: Date, _ weeks: Int) -> Date {
        SpectrumDates.date(SpectrumDates.day(date) + weeks * 7)
    }
    static func range(_ start: Date) -> String {
        let end = SpectrumDates.date(SpectrumDates.day(start) + 6)
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.calendar = calendar
        let same = calendar.isDate(start, equalTo: end, toGranularity: .month)
        let ru = L10n.baseLanguage(L10n.locale.identifier) == "ru"
        formatter.dateFormat = ru ? (same ? "d" : "d MMM") : "MMMM d"
        let left = formatter.string(from: start)
        formatter.dateFormat = ru ? (same ? "d MMMM" : "d MMM") : (same ? "d" : "MMMM d")
        return left + (same ? "–" : " – ") + formatter.string(from: end)
    }
}

enum WeeklyArtwork {
    private static let folder = try? SongLibrary.trackFolder()
    private static let portraits = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("ArtistPortraits", isDirectory: true)

    private static func portraitURL(_ name: String) -> URL? {
        let digest = SHA256.hash(data: Data(name.lowercased().utf8))
        return portraits?.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined() + ".jpg")
    }
    static func storePortrait(_ image: UIImage, named name: String) async {
        guard let portraits, let url = portraitURL(name) else { return }
        await Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: portraits, withIntermediateDirectories: true)
                try image.jpegData(compressionQuality: 0.86)?.write(to: url, options: .atomic)
                CoverCache.shared.invalidate(url)
            } catch { /* An evictable portrait can always fall back to the local sleeve. */ }
        }.value
    }
    static func portrait(named name: String) -> UIImage? {
        portraitURL(name).flatMap { CoverCache.shared.image($0) }
    }

    private static let sleeves = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("WeeklySleeves", isDirectory: true)

    // Wave previews and archive streams can disappear from the playback queue.
    // Keep their downsampled artwork independently of the transport, never audio.
    static func retain(_ url: URL?, for id: UUID) {
        guard let url, url.isFileURL else { return }
        cache(id) { try? Data(contentsOf: url, options: .mappedIfSafe) }
    }
    static func retain(_ data: Data?, for id: UUID) {
        guard let data else { return }
        cache(id) { data }
    }
    private static func cache(_ id: UUID, read: @escaping @Sendable () -> Data?) {
        guard let sleeves else { return }
        Task.detached(priority: .utility) {
            let url = sleeves.appendingPathComponent(id.uuidString + ".jpg")
            guard !FileManager.default.fileExists(atPath: url.path),
                  let data = read(), let jpeg = CoverCache.jpeg(data) else { return }
            do {
                try FileManager.default.createDirectory(at: sleeves, withIntermediateDirectories: true)
                try jpeg.write(to: url, options: .atomic)
                CoverCache.shared.invalidate(url)
            } catch { NSLog("Weekly artwork cache unavailable: %@", error.localizedDescription) }
        }
    }

    private static func urls(_ id: UUID?) -> [URL] {
        guard let folder, let id else { return [] }
        var candidates = ["-custom.jpg", ".jpg"].map { folder.appendingPathComponent(id.uuidString + $0) }
        if let sleeves { candidates.append(sleeves.appendingPathComponent(id.uuidString + ".jpg")) }
        return candidates
    }
    static func image(_ id: UUID?) -> UIImage? {
        urls(id).lazy.compactMap { CoverCache.shared.cached($0) }.first
    }
    static func load(_ id: UUID?) async -> UIImage? {
        await Task.detached(priority: .utility) {
            for url in urls(id) where FileManager.default.fileExists(atPath: url.path) {
                if let image = CoverCache.shared.image(url) { return image }
            }
            return nil
        }.value
    }
}

struct WeeklyArt: View {
    let id: UUID?
    @State private var displayed: UIImage?
    @State private var revision = 0

    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [.gray, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image = displayed ?? WeeklyArtwork.image(id) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(.white)
                }
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
        .task(id: (id?.uuidString ?? "") + String(revision)) {
            displayed = WeeklyArtwork.image(id)
            let next = await WeeklyArtwork.load(id)
            if !Task.isCancelled { displayed = next }
        }
        .onReceive(NotificationCenter.default.publisher(for: CoverCache.changed)) { note in
            if let id, (note.object as? String)?.contains(id.uuidString) == true { revision += 1 }
        }
        .accessibilityHidden(true)
    }
}
