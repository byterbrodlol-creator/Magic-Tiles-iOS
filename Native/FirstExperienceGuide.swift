import SwiftUI

enum FirstExperienceGuide {
    struct Module: Identifiable {
        let id: String
        let tips: [String]
        var title: String {
            let key = "onboard.module." + id
            return L10n.text(key)
        }
    }
    static let modules = [
        Module(id: "song", tips: ["import", "files", "analysis", "results", "edit", "source", "find", "recognize", "save", "lyricmode", "difficulty", "play"]),
        Module(id: "studio", tips: ["studio", "tools", "map", "chartSave", "lrc", "vion"]),
        Module(id: "multi", tips: ["multi", "room", "modes", "matchsong", "share", "ready"]),
        Module(id: "appearance", tips: ["appearance", "themeStudio", "beat", "highlights"]),
        Module(id: "profile", tips: ["profile", "security", "friends"]),
        Module(id: "advanced", tips: ["audio", "library", "performance", "cloud", "language"])
    ]
    static let allTips = modules.flatMap(\.tips)
    static func title(_ id: String) -> String {
        let key = "onboard.tip." + id
        return L10n.text(key)
    }
    static func detail(_ id: String) -> String {
        let key = "onboard.tip." + id + ".detail"
        return L10n.text(key)
    }
}

private struct ExperienceAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
}
extension View {
    func experienceTip(_ id: String, available: Bool = true) -> some View {
        transformAnchorPreference(key: ExperienceAnchorKey.self, value: .bounds) { anchors, anchor in
            if available { anchors[id] = anchor }
        }
    }
}

// Bounds come from the real controls, without duplicating or resizing them.
struct FirstExperienceSpotlight: ViewModifier {
    let accent: Color
    @AppStorage(FirstExperienceState.tipsKey) private var enabled = false
    @AppStorage(FirstExperienceState.seenKey) private var seen = ""
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ExperienceAnchorKey.self) { anchors in
            if enabled {
                GeometryReader { proxy in
                    let visited = FirstExperienceState.seen(seen)
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    let visible = FirstExperienceGuide.allTips.first { id in
                        guard !visited.contains(id), let anchor = anchors[id] else { return false }
                        let rect = proxy[anchor]
                        return rect.width > 0 && rect.height > 0 && bounds.insetBy(dx: -1, dy: -1).contains(rect) && rect.height < bounds.height * 0.55
                    }
                    if let id = visible, let anchor = anchors[id] {
                        spotlight(id, rect: proxy[anchor], size: proxy.size).id(id).transition(.opacity)
                    }
                }
            }
        }
    }

    private func spotlight(_ id: String, rect: CGRect, size: CGSize) -> some View {
        let hole = rect.insetBy(dx: -3, dy: -3)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(hole)
            }.fill(Color.black.opacity(0.70), style: FillStyle(eoFill: true))
             .allowsHitTesting(false).accessibilityHidden(true)
            Rectangle().strokeBorder(accent, lineWidth: 1.5)
                .frame(width: hole.width, height: hole.height)
                .position(x: hole.midX, y: hole.midY)
                .allowsHitTesting(false).accessibilityHidden(true)
            VStack {
                if rect.midY > size.height / 2 {
                    tip(id).padding(.top, 12)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    tip(id).padding(.bottom, 12)
                }
            }.padding(.horizontal, 16).frame(maxWidth: 420)
             .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tip(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("onboard.guide")).font(.caption2.bold()).foregroundStyle(accent)
                Spacer()
                Button {
                    withAnimation(reduced ? nil : .easeOut(duration: 0.2)) { enabled = false }
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel(L10n.text("onboard.dismissTips"))
            }
            Text(FirstExperienceGuide.title(id)).font(.headline.italic()).accessibilityAddTraits(.isHeader)
            Text(FirstExperienceGuide.detail(id)).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) {
                    seen = FirstExperienceState.marking(id, in: seen)
                }
            } label: {
                HStack {
                    Text(L10n.text("onboard.gotIt")).font(.subheadline.bold())
                    Spacer()
                    Image(systemName: "arrow.right")
                }.padding(.horizontal, 12).frame(minHeight: 44)
                 .foregroundStyle(SpectrumStyle.ink(accent))
                 .background(SpectrumSlant(left: 0, right: 0.2).fill(accent))
            }.buttonStyle(MenuMotionButtonStyle())
        }.padding(12).foregroundStyle(.white).background(SpectrumStyle.surface)
         .overlay { Rectangle().strokeBorder(accent, lineWidth: 1) }
    }
}

struct FirstExperienceHelp: View {
    let accent: Color
    var replaySetup: (() -> Void)? = nil
    @AppStorage(FirstExperienceState.tipsKey) private var enabled = false
    @AppStorage(FirstExperienceState.seenKey) private var seen = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.text("onboard.help.detail")).font(.subheadline).foregroundStyle(.secondary)
                Toggle(L10n.text("onboard.quick"), isOn: $enabled)
                    .toggleStyle(SpectrumToggleStyle(accent: accent)).padding(12).background(SpectrumStyle.surface)
                ForEach(FirstExperienceGuide.modules) { module in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(module.tips, id: \.self) { id in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(FirstExperienceGuide.title(id)).font(.subheadline.bold())
                                        Spacer()
                                        Button {
                                            seen = FirstExperienceState.marking(id, in: seen)
                                        } label: {
                                            Image(systemName: FirstExperienceState.seen(seen).contains(id) ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(accent).frame(width: 44, height: 44)
                                        }.buttonStyle(.plain)
                                         .accessibilityLabel(L10n.text("onboard.gotIt"))
                                    }
                                    Text(FirstExperienceGuide.detail(id)).font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button(L10n.text("onboard.replayTips")) {
                                seen = FirstExperienceState.removing(module.tips, from: seen)
                                enabled = true
                            }.font(.subheadline.bold()).frame(minHeight: 44)
                        }.padding(.top, 12)
                    } label: {
                        HStack {
                            Text(module.title).font(.headline)
                            Spacer()
                            Text(verbatim: "\(module.tips.filter { FirstExperienceState.seen(seen).contains($0) }.count)/\(module.tips.count)")
                                .font(.caption.bold()).foregroundStyle(accent)
                        }.frame(minHeight: 44)
                    }.padding(12).background(SpectrumStyle.surface)
                }
                if let replaySetup {
                    Button(action: replaySetup) {
                        Text(L10n.text("onboard.replay")).font(.headline.italic())
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .foregroundStyle(SpectrumStyle.ink(accent))
                            .background(SpectrumSlant(left: 0, right: 0.2).fill(accent))
                    }.buttonStyle(MenuMotionButtonStyle())
                }
            }.padding(16).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(SpectrumStyle.base).foregroundStyle(.white).tint(accent)
    }
}
