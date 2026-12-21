import SwiftUI

enum OfflinePlayerPalette {
    static let background = Color(red: 20.0 / 255, green: 21.0 / 255, blue: 25.0 / 255)
    static let text = Color(red: 244.0 / 255, green: 244.0 / 255, blue: 241.0 / 255)
    static let muted = Color(red: 166.0 / 255, green: 168.0 / 255, blue: 173.0 / 255)
    static let surface = Color(red: 27.0 / 255, green: 29.0 / 255, blue: 33.0 / 255)
}

extension View {
    // An overlay keeps the original arrows centered and the hit target fixed.
    func shuffleSparkles(_ visible: Bool) -> some View {
        overlay(alignment: .topTrailing) {
            if visible {
                Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold))
                    .offset(x: 8, y: -7).accessibilityHidden(true)
            }
        }
    }

    func shuffleAccessibility(_ mode: OfflineQueue.ShuffleMode) -> some View {
        accessibilityLabel(L10n.text("Offline shuffle"))
            .accessibilityValue(L10n.text(mode == .smart ? "Smart Shuffle" : mode == .regular ? "On" : "Off"))
            .accessibilityHint(mode == .smart ? L10n.text("A Wave pick after every 2–3 songs") : "")
            .accessibilityAddTraits(mode == .off ? [] : .isSelected)
            .accessibilityIdentifier("player-shuffle")
    }
}

/// The mark is part of the track's label so it travels with the row on reorder.
struct WavePickBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "waveform").accessibilityHidden(true)
            Text(L10n.text("Wave"))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 5).padding(.vertical, 2)
        .background(.white.opacity(0.16), in: Capsule())
        .fixedSize()
    }
}

/// Player-specific vector glyphs, drawn in a 24-point design grid.
struct OfflineGlyph: View {
    let name: String
    var size: CGFloat = 24
    init(_ name: String, size: CGFloat = 24) { self.name = name; self.size = size }
    var body: some View {
        let filled = ["play.fill", "pause.fill", "heart.fill", "ellipsis", "forward.end.fill", "vinyl.skip.triangle", "vinyl.skip.bar"].contains(name)
        return Group {
            if name == "shuffle" || name == "repeat" {
                ZStack {
                    OfflineArrowShape(shuffle: name == "shuffle", second: false).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter))
                    OfflineArrowShape(shuffle: name == "shuffle", second: true).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter))
                }
            } else if filled { OfflineGlyphShape(name: name).fill() }
            else { OfflineGlyphShape(name: name).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter)) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct OfflineGlyphShape: Shape {
    let name: String
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x,y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x,y)) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { p.addRect(CGRect(x: pt(x,y).x, y: pt(x,y).y, width: w * r.width / 24, height: h * r.height / 24)) }
        switch name {
        case "play.fill": move(5,3); line(22,12); line(5,21); p.closeSubpath()
        case "pause.fill": rect(5,4,5,16); rect(14,4,5,16)
        case "forward.end.fill", "vinyl.skip.triangle":
            move(3,5); line(16,12); line(3,19); p.closeSubpath()
            if name == "forward.end.fill" { rect(17.7,3.7,2.6,16.6) }
        case "vinyl.skip.bar": rect(17.7,3.7,2.6,16.6)
        case "heart", "heart.fill":
            move(12,21); line(3,12); line(3,6); line(7,3); line(12,7); line(17,3); line(21,6); line(21,13); p.closeSubpath()
        case "chevron.left": move(15,4); line(7,12); line(15,20)
        case "chevron.down": move(4,8); line(12,16); line(20,8)
        case "xmark": move(5,5); line(19,19); move(19,5); line(5,19)
        case "plus", "plus.circle": move(12,3); line(12,21); move(3,12); line(21,12)
        case "ellipsis": rect(3,10,4,4); rect(10,10,4,4); rect(17,10,4,4)
        case "checkmark": move(4,12); line(9,17); line(20,6)
        case "line.3.horizontal": for y in [CGFloat(6),12,18] { move(4,y); line(20,y) }
        case "list.bullet": for y in [CGFloat(5),12,19] { move(3,y); line(5,y); move(9,y); line(21,y) }
        case "music.note.list": move(3,4); line(21,4); move(3,9); line(16,9); move(3,14); line(12,14); move(3,19); line(9,19); move(16,19); line(16,9); line(22,7); line(22,16); move(13,19); line(16,16); line(19,19); line(16,22); p.closeSubpath()
        case "arrow.up.left.and.arrow.down.right": move(3,10); line(3,3); line(10,3); move(14,3); line(21,3); line(21,10); move(21,14); line(21,21); line(14,21); move(10,21); line(3,21); line(3,14); move(3,3); line(9,9); move(21,21); line(15,15)
        default: move(8,18); line(8,4); line(20,2); line(20,15); move(5,18); line(8,15); line(11,18); line(8,21); p.closeSubpath(); move(17,15); line(20,12); line(23,15); line(20,18); p.closeSubpath()
        }
        return p
    }
}

struct OfflineArrowShape: Shape {
    let shuffle: Bool
    let second: Bool
    var part: Int? = nil
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x,y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x,y)) }
        let x: CGFloat = shuffle ? 22 : (second ? 3 : 21)
        let y: CGFloat = shuffle ? (second ? 5 : 19) : (second ? 18.5 : 5.5)
        if part == nil || part == 0 {
            if shuffle {
                let start = 24 - y
                move(2,start); line(5,start)
                p.addCurve(to: pt(19,y), control1: pt(11,start), control2: pt(13,y))
                line(x,y)
            } else if second {
                move(21,12); line(21,14)
                p.addQuadCurve(to: pt(16.5,18.5), control: pt(21,18.5)); line(x,y)
            } else {
                move(3,12); line(3,10)
                p.addQuadCurve(to: pt(7.5,5.5), control: pt(3,5.5)); line(x,y)
            }
        }
        let tip = x + (x == 3 ? 4 : -4)
        if part == nil || part == 1 { move(x,y); line(tip,y-4) }
        if part == nil || part == 2 { move(x,y); line(tip,y+4) }
        return p
    }
}

@MainActor struct OfflinePlayerSettings: View {
    @ObservedObject var player: OfflinePlayback
    @Environment(\.musicAppearance) private var skin
    @AppStorage("offline.wordMode") private var wordMode = false
    @AppStorage("wave.darkness") private var waveDarkness: Double = 0
    @Binding var theme: String
    @Binding var vinylStyle: Bool
    @Binding var vinylMotion: Bool
    let accent: Color
    let sleepMinutes: Int
    let setSleep: (Int) -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var embedded = false
    var dockInset: CGFloat = 0
    var openTelegram: () -> Void = {}
    var openCloud: () -> Void = {}
    var weeklyProfile: AccountProfile?
    var openWeeklyProfile: (CGRect) -> Void = { _ in }
    @AppStorage("MT.startupMode") private var startup = "game"
    @AppStorage("MT.volume") private var volume = 1.0
    @AppStorage("MT.vibration") private var vibration = 1.0
    @AppStorage("MT.offlinePlayer.lockScreenFavorite") private var lockScreenFavorite = true
    @AppStorage("MT.offlinePlayer.lockScreenImmersive") private var lockScreenImmersive = true
    @AppStorage("MT.offlinePlayer.lockScreenMotion") private var lockScreenMotion = false
    @AppStorage(MusicAppearance.miniProgressKey) private var miniProgress = false
    @State private var page = "root"
    private var title: String {
        switch page {
        case "appearance": return "Appearance"
        case "lyrics": return "Lyrics"
        case "timer": return "Offline sleep timer"
        case "audio": return "Audio & haptics"
        case "crossfade": return "Smart Crossfade"
        case "launch": return "Startup"
        case "lockScreen": return "Lock Screen"
        case "performance": return "Performance"
        case "help": return "Help"
        default: return "Settings"
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if page != "root" || !embedded {
                        Button {
                            if page == "root" { close() } else { navigate("root") }
                        } label: {
                            if skin.apple { Image(systemName: "chevron.left").foregroundStyle(.white).frame(width: 44, height: 44) }
                            else { V19SettingsMark(name: "back").stroke(accent, lineWidth: 1.8)
                                .frame(width: 20, height: 20).frame(width: 44, height: 44)
                                .background(SpectrumStyle.surface).contentShape(Rectangle()) }
                        }.accessibilityLabel(L10n.text("Back"))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        if skin.apple { Text(L10n.text(title)).font(page == "root" ? .largeTitle.bold() : .title.bold()) }
                        else {
                        Text("MAGIC TILES / SPECTRUM").font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(.secondary)
                        Text(L10n.text(title).uppercased()).font(.system(size: page == "root" ? 32 : 26, weight: .heavy).italic())
                            .tracking(-0.6).lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: page == "root" ? 64 : nil, alignment: .bottomLeading)
                    .padding(.bottom, 8)
                Group {
                    if page == "root" {
                        WeeklyBanner(profile: weeklyProfile, theme: skin, open: openWeeklyProfile)
                        VStack(alignment: .leading, spacing: 10) {
                            Button { navigate("appearance") } label: {
                                HStack {
                                    Text(L10n.text("Appearance"))
                                    Image(systemName: "chevron.right")
                                }
                                .font(.system(size: skin.glass ? 17 : 12, weight: .semibold))
                                .textCase(skin.glass ? nil : .uppercase)
                                .tracking(skin.apple ? 0.2 : 1.4).foregroundStyle(skin.muted)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }
                            MusicAppearanceChoices()
                            WeeklySettings(theme: skin)
                            if skin.apple { appleCategories } else { categories }
                        }.modifier(WeeklyFollowingSettings())
                    } else { detail }
                }.id(page).transition(reduced ? .identity : .opacity.combined(with: .offset(x: 12)))
            }
            .padding(16).buttonStyle(.plain)
            // Liquid Glass floats above the scrolling settings, not above an
            // empty band. Inset the end of the content, not the viewport.
            .padding(.bottom, skin.glass ? dockInset : 0)
        }
        .id(page)
        .clipped().padding(.bottom, skin.glass ? 0 : dockInset)
        .background {
            (page == "root" ? skin.base : (skin.apple ? Color(uiColor: .systemGroupedBackground) : SpectrumStyle.base)).ignoresSafeArea()
        }
        .weeklyReveal(profile: weeklyProfile, enabled: page == "root")
    }

    private func navigate(_ destination: String) {
        withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.28)) { page = destination }
    }
    private func heading(_ key: String) -> some View {
        Text(L10n.text(key).uppercased()).font(.system(size: 11, weight: .bold))
            .tracking(1.3).foregroundStyle(.secondary).padding(.top, 8)
    }
    @ViewBuilder private var categories: some View {
        Group {
            heading("Personalize")
            category("lyrics", "Lyrics", "Sync to word timestamps")
            heading("Playback")
            crossfadeCategory
            category("timer", "Offline sleep timer", sleepMinutes == 0 ? L10n.text("Off") : L10n.format("Offline minutes %lld", Int64(sleepMinutes)), localized: true)
            category("audio", "Audio & haptics", "Volume")
        }
        Group {
            heading("System")
            category("launch", "Startup", startup == "music" ? "Open music player" : "Open game menu")
            category("lockScreen", "Lock Screen", "Cover artwork and favorites")
            if !skin.apple { category("performance", "Performance", "Animation and motion") }
            category("cloud", "CLOUD", "Cloud menu summary")
            category("telegram", "Telegram", "Connect music source")
            category("help", "Help", "Controls and mode switching")
        }
    }

    private var appleCategories: some View {
        VStack(alignment: .leading, spacing: 18) {
            appleSection("Personalize") {
                category("lyrics", "Lyrics", "Sync to word timestamps")
            }
            appleSection("Playback") {
                crossfadeCategory
                settingsDivider
                category("timer", "Offline sleep timer", sleepMinutes == 0 ? L10n.text("Off") : L10n.format("Offline minutes %lld", Int64(sleepMinutes)), localized: true)
                settingsDivider
                category("audio", "Audio & haptics", "Volume")
            }
            appleSection("System") {
                category("launch", "Startup", startup == "music" ? "Open music player" : "Open game menu")
                settingsDivider
                category("lockScreen", "Lock Screen", "Cover artwork and favorites")
                settingsDivider
                category("cloud", "CLOUD", "Cloud menu summary")
                settingsDivider
                category("telegram", "Telegram", "Connect music source")
                settingsDivider
                category("help", "Help", "Controls and mode switching")
            }
        }
    }

    private var settingsDivider: some View { Divider().padding(.leading, 54).accessibilityHidden(true) }

    private var crossfadeCategory: some View {
        let settings = player.crossfade
        let status = settings.enabled ? L10n.format("%.1f s", settings.duration) : L10n.text("Off")
        return category("crossfade", "Smart Crossfade", status, localized: true)
    }

    private func appleSection<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text(key)).font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary).padding(.leading, 12).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func category(_ key: String, _ label: String, _ description: String, localized: Bool = false) -> some View {
        Button {
            if key == "telegram" { openTelegram() }
            else if key == "cloud" { openCloud() }
            else { navigate(key) }
        } label: {
            HStack(spacing: 12) {
                if key == "crossfade" {
                    if !skin.apple { Rectangle().fill(accent).frame(width: 2, height: 34) }
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(player.crossfade.enabled ? accent : Color.secondary).frame(width: 30)
                } else if skin.apple {
                    let icons = ["appearance":"paintbrush.fill","lyrics":"quote.bubble.fill","timer":"moon.fill","audio":"speaker.wave.2.fill","launch":"power","lockScreen":"lock.fill","performance":"speedometer","cloud":"icloud.fill","telegram":"paperplane.fill","help":"questionmark.circle.fill"]
                    Image(systemName: icons[key] ?? "gearshape").foregroundStyle(accent).frame(width: 30)
                } else {
                Rectangle().fill(accent).frame(width: 2, height: 34)
                if key == "cloud" {
                    Image(systemName: "icloud").font(.system(size: 21,weight:.medium)).foregroundStyle(accent).frame(width: 30)
                } else {
                    V19SettingsMark(name: key).stroke(accent, lineWidth: 1.8).frame(width: 24, height: 24).frame(width: 30)
                }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text(label)).font(skin.apple ? .body : .system(size: 15, weight: .semibold))
                    Text(localized ? description : L10n.text(description)).font(skin.apple ? .caption : .system(size: 11)).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if skin.apple { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
                else { V19SettingsMark(name: "right").stroke(.secondary, lineWidth: 1.6).frame(width: 18, height: 18) }
            }.padding(.horizontal, 12).frame(minHeight: 58).contentShape(Rectangle())
                .background { if !skin.apple { SpectrumStyle.surface } }
        }
    }

    @ViewBuilder private func level(_ value: Binding<Double>, label: String) -> some View {
        if skin.apple { Slider(value: value).tint(accent).accessibilityLabel(L10n.text(label)) }
        else { SpectrumValueSlider(value: value, bounds: 0...1, accent: accent, label: L10n.text(label)) }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case "crossfade":
            crossfadeSettings
        case "appearance":
            if skin.apple {
                switchRow("Show progress in mini player", value: $miniProgress)
                    .accessibilityIdentifier("apple-mini-progress-toggle")
            } else {
                switchRow("Offline vinyl style", value: $vinylStyle)
                switchRow("Offline vinyl animations", value: $vinylMotion)
            }
            heading("Wave")
            HStack {
                Text(L10n.text("Wave darkness")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(waveDarkness, format: .percent.precision(.fractionLength(0)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            level($waveDarkness, label: "Wave darkness")
            if !skin.apple {
            heading("Theme")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(ThemeStyle.builtInThemes + ThemeStyle.savedThemes.map(\.key), id: \.self) { key in
                    themeButton(key)
                }
            }
            }
        case "launch":
            switchRow("Open music player at launch", value: Binding(get: { startup == "music" }, set: { startup = $0 ? "music" : "game" }))
        case "lockScreen":
            switchRow("Favorite button", value: $lockScreenFavorite)
#if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                switchRow("Full-screen artwork", value: $lockScreenImmersive)
                if lockScreenImmersive {
                    switchRow("Animate artwork", value: $lockScreenMotion)
                    Text(L10n.text("Look up public-domain covers by artist and album on Internet Archive. Saved videos work offline."))
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
#endif
        case "audio":
            heading("Volume")
            level($volume, label: "Volume")
            heading("Vibration")
            level($vibration, label: "Vibration")
        case "lyrics": switchRow("Sync to word timestamps", value: $wordMode)
        case "performance": switchRow("Offline vinyl animations", value: $vinylMotion)
        case "timer":
            if skin.apple {
                VStack(spacing: 0) {
                    ForEach([0,5,15,30,60], id: \.self) { minutes in
                        Button { setSleep(minutes) } label: {
                            HStack(spacing: 12) {
                                Text(minutes == 0 ? L10n.text("Offline timer off") : L10n.format("Offline minutes %lld", Int64(minutes)))
                                    .font(.body)
                                Spacer(minLength: 4)
                                if sleepMinutes == minutes { Image(systemName: "checkmark").foregroundStyle(accent) }
                            }.padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(sleepMinutes == minutes ? .isSelected : [])
                        if minutes != 60 { Divider().padding(.leading, 14).accessibilityHidden(true) }
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
            ForEach([0,5,15,30,60], id: \.self) { minutes in
                Button { setSleep(minutes) } label: {
                    HStack {
                        Text(minutes == 0 ? L10n.text("Offline timer off") : L10n.format("Offline minutes %lld", Int64(minutes)))
                        Spacer()
                        if sleepMinutes == minutes { OfflineGlyph("checkmark", size: 19) }
                    }.padding(.horizontal, 12).frame(minHeight: 44)
                        .foregroundStyle(sleepMinutes == minutes ? SpectrumStyle.ink(accent) : Color.white)
                        .background(sleepMinutes == minutes ? accent : SpectrumStyle.surface).clipShape(RoundedRectangle(cornerRadius: skin.apple ? 14 : 0))
                }
            }
            }
        default:
            Text(L10n.text("Hold Play to switch modes")).font(.headline)
            Text(L10n.text("Swipe up or down on the timeline to change its style")).font(.subheadline)
        }
    }

    private func themeButton(_ key: String) -> some View {
        let color = ThemeStyle.accent(key)
        return Button { theme = key } label: {
            VStack(alignment: .leading, spacing: 7) {
                LinearGradient(colors: [color.opacity(0.65), SpectrumStyle.base], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 70).overlay { Rectangle().fill(color).frame(width: 44, height: 50) }
                HStack(spacing: 2) {
                    Text(key.hasPrefix("Custom:") ? ThemeStyle.title(key) : L10n.text(ThemeStyle.title(key)))
                        .font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    if theme == key { OfflineGlyph("checkmark", size: 14).foregroundStyle(accent) }
                }.padding(.horizontal, 6).frame(minHeight: 28)
            }.padding(3).background(SpectrumStyle.surface).overlay { Rectangle().strokeBorder(theme == key ? accent : Color.clear, lineWidth: 2) }
        }
    }
    @ViewBuilder func switchRow(_ title: String, value: Binding<Bool>) -> some View {
        if skin.apple {
            Toggle(L10n.text(title), isOn: value)
                .toggleStyle(.switch).tint(accent).padding(.horizontal, 14).frame(minHeight: 50)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        else {
            spectrumSwitch(value, label: Text(L10n.text(title)).font(.subheadline.bold()))
        }
    }

    private func spectrumSwitch<Label: View>(_ value: Binding<Bool>, label: Label) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack {
                label
                Spacer()
                ZStack(alignment: .leading) {
                    Rectangle().fill(value.wrappedValue ? accent : .white.opacity(0.18))
                    Rectangle().fill(value.wrappedValue ? OfflinePlayerPalette.background : .white).frame(width: 15, height: 15)
                        .offset(x: value.wrappedValue ? 22 : 3)
                }.frame(width: 42, height: 23).animation(reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.26), value: value.wrappedValue)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(Text(L10n.text(value.wrappedValue ? "On" : "Off")))
    }
}

private struct V19SettingsMark: Shape {
    let name: String
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        switch name {
        case "lockScreen":
            p.addRoundedRect(in: CGRect(x: point(5, 1).x, y: point(5, 1).y, width: rect.width * 14 / 24, height: rect.height * 22 / 24), cornerSize: CGSize(width: rect.width / 8, height: rect.height / 8))
            p.move(to: point(9, 19)); p.addLine(to: point(15, 19))
            p.move(to: point(8, 7)); p.addLine(to: point(16, 7)); p.addLine(to: point(16, 14)); p.addLine(to: point(8, 14)); p.closeSubpath()
        case "telegram":
            p.move(to: point(2, 10))
            p.addLine(to: point(22, 3))
            p.addLine(to: point(17, 21))
            p.addLine(to: point(10, 15))
            p.addLine(to: point(6, 19))
            p.addLine(to: point(7, 12))
            p.closeSubpath()
            p.move(to: point(7, 12))
            p.addLine(to: point(22, 3))
            p.move(to: point(10, 15))
            p.addLine(to: point(22, 3))
        case "launch":
            p.move(to: point(3, 4))
            p.addLine(to: point(21, 4))
            p.addLine(to: point(21, 20))
            p.addLine(to: point(3, 20))
            p.closeSubpath()
            p.move(to: point(9, 8))
            p.addLine(to: point(16, 12))
            p.addLine(to: point(9, 16))
            p.closeSubpath()
        case "appearance":
            p.move(to: point(3, 5))
            p.addLine(to: point(8, 2))
            p.addLine(to: point(16, 2))
            p.addLine(to: point(22, 8))
            p.addLine(to: point(22, 13))
            p.addLine(to: point(17, 16))
            p.addLine(to: point(13, 16))
            p.addLine(to: point(11, 21))
            p.addLine(to: point(6, 21))
            p.addLine(to: point(2, 16))
            p.addLine(to: point(2, 9))
            p.closeSubpath()
            p.move(to: point(7, 7))
            p.addLine(to: point(8, 7))
            p.move(to: point(13, 6))
            p.addLine(to: point(14, 6))
            p.move(to: point(17, 10))
            p.addLine(to: point(18, 10))
            p.move(to: point(6, 13))
            p.addLine(to: point(7, 13))
        case "lyrics":
            p.move(to: point(3, 3))
            p.addLine(to: point(9, 3))
            p.addLine(to: point(9, 9))
            p.addLine(to: point(5, 9))
            p.addLine(to: point(3, 12))
            p.move(to: point(13, 3))
            p.addLine(to: point(19, 3))
            p.addLine(to: point(19, 9))
            p.addLine(to: point(15, 9))
            p.addLine(to: point(13, 12))
            p.move(to: point(3, 16))
            p.addLine(to: point(21, 16))
            p.move(to: point(3, 21))
            p.addLine(to: point(17, 21))
        case "audio":
            p.move(to: point(3, 9))
            p.addLine(to: point(7, 9))
            p.addLine(to: point(13, 4))
            p.addLine(to: point(13, 20))
            p.addLine(to: point(7, 15))
            p.addLine(to: point(3, 15))
            p.closeSubpath()
            p.move(to: point(16, 8))
            p.addLine(to: point(19, 12))
            p.addLine(to: point(16, 16))
            p.move(to: point(19, 4))
            p.addLine(to: point(23, 12))
            p.addLine(to: point(19, 20))
        case "performance":
            p.move(to: point(3, 20))
            p.addLine(to: point(3, 10))
            p.addLine(to: point(8, 4))
            p.addLine(to: point(16, 4))
            p.addLine(to: point(21, 10))
            p.addLine(to: point(21, 20))
            p.closeSubpath()
            p.move(to: point(12, 13))
            p.addLine(to: point(17, 8))
            p.move(to: point(6, 12))
            p.addLine(to: point(7, 12))
            p.move(to: point(12, 7))
            p.addLine(to: point(12, 8))
            p.move(to: point(17, 16))
            p.addLine(to: point(18, 16))
        case "timer":
            p.move(to: point(8, 2))
            p.addLine(to: point(16, 2))
            p.move(to: point(12, 2))
            p.addLine(to: point(12, 5))
            p.move(to: point(12, 5))
            p.addLine(to: point(20, 9))
            p.addLine(to: point(20, 19))
            p.addLine(to: point(12, 22))
            p.addLine(to: point(4, 18))
            p.addLine(to: point(4, 9))
            p.closeSubpath()
            p.move(to: point(12, 8))
            p.addLine(to: point(12, 14))
            p.addLine(to: point(16, 16))
        case "help":
            p.move(to: point(4, 5))
            p.addLine(to: point(8, 2))
            p.addLine(to: point(16, 2))
            p.addLine(to: point(20, 6))
            p.addLine(to: point(20, 10))
            p.addLine(to: point(12, 15))
            p.addLine(to: point(12, 19))
            p.move(to: point(12, 21))
            p.addLine(to: point(13, 21))
        case "right":
            p.move(to: point(9, 4))
            p.addLine(to: point(17, 12))
            p.addLine(to: point(9, 20))
        case "back":
            p.move(to: point(15, 4))
            p.addLine(to: point(7, 12))
            p.addLine(to: point(15, 20))
        default: break
        }
        return p
    }
}
