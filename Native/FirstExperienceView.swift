import SwiftUI

struct FirstExperienceView: View {
    @ObservedObject var game: Game
    @ObservedObject var accounts: AccountStore
    let finish: (Bool) -> Void
    @AppStorage(InterfaceLanguage.storageKey) private var language = InterfaceLanguage.system
    @AppStorage(SpectrumStyle.key) private var style = "Spectrum"
    @AppStorage("MT.theme") private var theme = "Classic"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var step = Step.language
    @State private var confirmation = 0.0
    @State private var confirming = false
    @State private var accountPresented = false
    @AppStorage(FirstExperienceState.tipsKey) private var existingTips = false
    @AppStorage(FirstExperienceState.completedKey) private var completed = false
    @State private var tips = true
    @Namespace private var languageSelection

    private enum Step: Int, CaseIterable {
        case language, welcome, account, profile, engine, appearance, ready
        var key: String {
            switch self {
            case .language: return "language"
            case .welcome: return "welcome"
            case .account: return "account"
            case .profile: return "profile"
            case .engine: return "engine"
            case .appearance: return "appearance"
            case .ready: return "ready"
            }
        }
    }
    private var accent: Color { SpectrumStyle.accent(game.menuPalette(for: theme).accent) }
    private func text(_ key: String) -> String {
        let localizedKey = "onboard." + key
        return L10n.text(localizedKey, locale: language.locale)
    }

    var body: some View {
        VStack(spacing: 0) {
            top
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(text(step.key).uppercased()).font(L10n.font("AvenirNext-Heavy", size: 32)).italic()
                        .accessibilityAddTraits(.isHeader)
                    Text(text(step.key + ".detail")).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    page
                }.padding(16).frame(maxWidth: 560).frame(maxWidth: .infinity)
                 .id(step).transition(.opacity.combined(with: .offset(x: reduced ? 0 : 16)))
            }
            footer
        }.foregroundStyle(.white).background(SpectrumStyle.base.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .environment(\.locale, language.locale)
        .interactiveDismissDisabled()
        .onAppear { if completed { tips = existingTips } }
        .sheet(isPresented: $accountPresented) {
            ProfileView(accounts: accounts, game: game, closeProfile: { accountPresented = false })
        }
        .task(id: confirming) {
            guard confirming else { return }
            do { try await Task.sleep(nanoseconds: 540_000_000) } catch { return }
            guard !Task.isCancelled, confirming else { return }
            confirming = false
            move(to: .welcome)
        }
    }

    private var top: some View {
        VStack(spacing: 10) {
            HStack {
                Text(verbatim: "MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1)
                Spacer()
                Button(text("skip")) { finish(false) }.font(.caption.bold()).frame(minHeight: 44).disabled(confirming)
            }
            HStack(spacing: 4) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    SpectrumSlant(left: 0.15, right: 0.15).fill(item.rawValue <= step.rawValue ? accent : SpectrumStyle.surface).frame(height: 4)
                }
            }.accessibilityHidden(true)
        }.padding(.horizontal, 16).padding(.bottom, 4)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .language:
            FirstExperienceGlobe(accent: accent, language: language, confirmation: confirmation)
            languageOptions
        case .welcome:
            emblem("music.note")
            feature("account", icon: "person.crop.circle")
            feature("engine", icon: "waveform.path")
            feature("appearance", icon: "paintpalette")
        case .account:
            emblem("person.crop.circle")
            if accounts.signedIn { Text(text("account.signed")).font(.headline).foregroundStyle(accent) }
            action("account.open") { accountPresented = true }
            if !accounts.signedIn { action("account.guest", primary: false) { move(to: .profile) } }
        case .profile:
            if let profile = accounts.profile {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(profile.nickname).font(.title2.bold())
                        Text("@" + profile.username).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ProfileAvatar(symbol: profile.avatar, jpeg: profile.avatarJpeg, size: 84, nickname: profile.nickname, accountID: profile.id)
                }.padding(16).background(SpectrumStyle.surface)
                action("profile.open") { accountPresented = true }
            } else {
                emblem("person.crop.circle")
                Text(text("profile.guest")).font(.subheadline).foregroundStyle(.secondary)
                action("account.open", primary: false) { accountPresented = true }
            }
        case .engine:
            HStack(alignment: .top, spacing: 12) {
                ForEach(ChartEngine.selectable) { engine in
                    Button { game.setChartEngine(engine) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            EngineArtwork(engine: engine).aspectRatio(1, contentMode: .fit)
                            HStack {
                                Text(verbatim: engine.title).font(.headline.italic())
                                Spacer(minLength: 0)
                                if game.chartEngine == engine { Image(systemName: "checkmark") }
                            }
                            Text(text(engine == .phonon ? "engine.phonon" : "engine.adaptive"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                         .background(SpectrumStyle.surface)
                         .overlay { Rectangle().strokeBorder(game.chartEngine == engine ? accent : .clear, lineWidth: 1) }
                    }.buttonStyle(MenuMotionButtonStyle())
                    .disabled(game.loading || game.playing)
                    .accessibilityAddTraits(game.chartEngine == engine ? .isSelected : [])
                }
            }
        case .appearance:
            Text(text("style")).font(.caption.bold())
            SpectrumSegments(labels: ["Spectrum", "Legacy"], icons: [], selected: style == "Legacy" ? 1 : 0, accent: accent, height: 52) {
                style = $0 == 0 ? "Spectrum" : "Legacy"
            }
            Text(text("theme")).font(.caption.bold())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(ThemeStyle.builtInThemes + ThemeStyle.savedThemes.map(\.key), id: \.self) { name in
                    Button { theme = name } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            palettePreview(name)
                            Text(ThemeStyle.title(name)).font(.caption.bold()).lineLimit(2)
                        }.padding(8).frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                         .background(SpectrumStyle.surface)
                         .overlay { Rectangle().strokeBorder(theme == name ? accent : .clear, lineWidth: 1) }
                    }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(theme == name ? .isSelected : [])
                }
            }
            Text(text("appearance.preview")).font(.caption.bold())
            HStack(spacing: 6) {
                ForEach(["BPM", "BEST", "TILES"], id: \.self) { key in
                    VStack(alignment: .leading) {
                        Text(L10n.text(key)).font(.caption2.bold())
                        Text(verbatim: "—").font(.title3.bold()).italic()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(12).foregroundStyle(.black).background(Color(white: 0.94))
            Text(L10n.text("PLAY")).font(.headline.italic()).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 12).foregroundStyle(SpectrumStyle.ink(accent))
                .background {
                    if style == "Legacy" { RoundedRectangle(cornerRadius: 9).fill(accent) }
                    else { SpectrumSlant(left: 0, right: 0.2).fill(accent) }
                }.accessibilityHidden(true)
        case .ready:
            emblem("checkmark")
            Toggle(isOn: $tips) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(text("quick")).font(.headline)
                    Text(text("quick.detail")).font(.caption).foregroundStyle(.secondary)
                }
            }.toggleStyle(SpectrumToggleStyle(accent: accent)).padding(12).background(SpectrumStyle.surface)
        }
    }

    private var languageOptions: some View {
        VStack(spacing: 6) {
            ForEach([InterfaceLanguage.system, .ru, .en]) { item in
                Button {
                    withAnimation(reduced ? nil : .spring(response: 0.31, dampingFraction: 0.73)) { language = item }
                } label: {
                    HStack(spacing: 12) {
                        Group {
                            if item == .system { Image(systemName: "globe") }
                            else { Text(verbatim: item.rawValue.uppercased()).font(.caption.bold()) }
                        }.frame(width: 36, height: 36)
                         .foregroundStyle(language == item ? SpectrumStyle.ink(accent) : .secondary)
                         .background(language == item ? accent : SpectrumStyle.base)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label).font(.subheadline.bold()).foregroundStyle(language == item ? accent : .white)
                            if item == .system { Text(text("system.detail")).font(.caption2).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if language == item { Image(systemName: "checkmark").foregroundStyle(accent) }
                    }.padding(10).frame(minHeight: 56).frame(maxWidth: .infinity, alignment: .leading)
                     .background(SpectrumStyle.surface)
                     .overlay {
                         if language == item {
                             Rectangle().strokeBorder(accent, lineWidth: 1.5).matchedGeometryEffect(id: "language", in: languageSelection)
                         }
                     }
                }.buttonStyle(MenuMotionButtonStyle()).disabled(confirming)
                 .accessibilityAddTraits(language == item ? .isSelected : [])
            }
        }
    }

    private func palettePreview(_ name: String) -> some View {
        let palette = game.menuPalette(for: name)
        return HStack(spacing: 4) {
            ForEach(0..<3) { index in
                RoundedRectangle(cornerRadius: 2).fill(palette.tile.first ?? palette.accent).frame(height: index == 1 ? 30 : 44)
            }
        }.padding(8).frame(height: 60).frame(maxWidth: .infinity).background(palette.screen)
    }

    private func feature(_ key: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(accent).frame(width: 32)
            Text(text(key)).font(.headline)
            Spacer()
        }.padding(12).frame(minHeight: 52).background(SpectrumStyle.surface)
    }

    private func emblem(_ icon: String) -> some View {
        ZStack {
            SpectrumSlant(left: 0.22, right: 0.22).fill(accent.opacity(0.12)).frame(width: 176, height: 126)
            SpectrumSlant(left: 0.22, right: 0.22).stroke(accent.opacity(0.35), lineWidth: 1).frame(width: 140, height: 100)
            Image(systemName: icon).font(.system(size: 48, weight: .light)).foregroundStyle(accent)
        }.frame(height: 148).frame(maxWidth: .infinity)
         .background(SpectrumStyle.mix(SpectrumStyle.base, accent, 0.06)).accessibilityHidden(true)
    }

    private func action(_ key: String, primary: Bool = true, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                Text(text(key).uppercased()).font(.subheadline.weight(.heavy)).italic()
                Spacer()
                Image(systemName: "arrow.right")
            }.padding(.horizontal, 14).frame(minHeight: 52)
             .foregroundStyle(primary ? SpectrumStyle.ink(accent) : .white)
             .background(SpectrumSlant(left: 0, right: 0.20).fill(primary ? accent : SpectrumStyle.surface))
        }.buttonStyle(MenuMotionButtonStyle())
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if step != .language {
                Button {
                    if let previous = Step(rawValue: step.rawValue - 1) { move(to: previous) }
                } label: {
                    Image(systemName: "arrow.left").frame(width: 52, height: 52).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(text("back"))
            }
            action(step == .ready ? "finish" : "next") { next() }.disabled(confirming || (step == .engine && game.loading))
        }.padding(16).background(SpectrumStyle.base)
    }

    private func move(to next: Step) {
        if next == .language { confirmation = 0 }
        withAnimation(reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.38)) { step = next }
    }

    private func next() {
        if step == .ready { finish(tips); return }
        if step == .language && !reduced {
            guard !confirming else { return }
            confirming = true
            withAnimation(.easeInOut(duration: 0.54)) { confirmation = 1 }
        } else if let next = Step(rawValue: step.rawValue + 1) { move(to: next) }
    }
}
