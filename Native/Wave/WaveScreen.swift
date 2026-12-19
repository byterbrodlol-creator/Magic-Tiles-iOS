import Foundation
import SwiftUI
import UIKit
import ImageIO

/// The reference's Offset layout, rendered by SwiftUI. The library owns its outer header and tabs.
@MainActor struct WaveScreen: View {
    @Environment(\.musicAppearance) private var skin
    @ObservedObject var model: WaveSession
    var darkness: Double
    var enableTelegram: (() -> Void)? = nil
    var openQueue: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var nextPulse = 0
    @State private var previousPulse = 0
    @State private var rejectPulse = 0
    @GestureState private var holdingPoster = false
    @State private var posterOffset: CGFloat = 0
    @State private var posterHorizontal: Bool?
    @State private var posterTrackID: String?
    private var visualMood: WaveMood { model.current?.mood ?? model.mood }
    private var colors: WaveVisualColors { WaveVisualColors(mood: visualMood, darkness: darkness) }

    var body: some View {
        if skin.apple { appleWave } else { spectrumWave }
    }

    private var appleWave: some View {
        GeometryReader { geo in
            let width = min(geo.size.width, 500)
            let side = max(150, min(width - 62, geo.size.height - 310))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    artwork(side)
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                        .padding(.top, 16)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.current?.title ?? WaveMoodLabel.title(model.mood)).font(.title2.bold())
                            if let artist = model.current?.artist {
                                Text(artist).font(.title3).foregroundStyle(.secondary)
                            }
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Button(action: openQueue) {
                            HStack(spacing: 6) {
                                Image(systemName: "list.bullet")
                                Text(verbatim: "\(model.upcoming.count)/\(WaveSession.readyTarget)").monospacedDigit()
                            }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityLabel(L10n.text("Queue")).accessibilityValue(Text("\(model.upcoming.count)"))
                    }.frame(minHeight: 58).padding(.top, 22)
                    WaveTimeline(elapsed: model.elapsed, duration: model.duration, color: .white, playing: model.playing,
                        track: model.current, file: model.waveformFile, seek: model.seek)
                    HStack(spacing: 0) {
                        waveButton("hand.thumbsdown", "Dislike", 21) { model.dislike() }
                        Spacer(minLength: 0)
                        waveButton("backward.fill", "Previous", 26) { move(forward: false) }
                        Spacer(minLength: 0)
                        waveButton(model.playing ? "pause.fill" : "play.fill", model.playing ? "Pause" : "Play", 38) { model.togglePlayback() }
                        Spacer(minLength: 0)
                        waveButton("forward.fill", "Next", 26) { move(forward: true) }
                        Spacer(minLength: 0)
                        waveButton(model.liked ? "heart.fill" : "heart", "Like", 21) { model.like() }
                    }.frame(height: 76)
                    Picker(L10n.text("Filter by mood"), selection: Binding(get: { model.mood }, set: { model.setMood($0) })) {
                        ForEach(WaveMood.allCases, id: \.self) { mood in
                            Text(WaveMoodLabel.title(mood)).tag(mood)
                        }
                    }.pickerStyle(.segmented).padding(.vertical, 12).padding(.horizontal, -10)
                    ForEach(Array(model.upcoming.prefix(2)), id: \.id) { song in
                        Button { select(song) } label: {
                            HStack(spacing: 12) {
                                WavePhoto(url: song.artwork, poster: false, fallbackTitle: song.title)
                                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading) {
                                    Text(song.title).font(.body)
                                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                                }.lineLimit(1)
                                Spacer()
                                Image(systemName: "play.fill").font(.caption)
                            }.frame(minHeight: 56).contentShape(Rectangle())
                        }
                    }
                }.buttonStyle(.plain).padding(.horizontal, 26).frame(width: width)
                    .frame(maxWidth: .infinity).padding(.bottom, 16)
            }
        }.foregroundStyle(.white)
            .background {
                LinearGradient(colors: [colors.accent.opacity(0.42 * (1 - darkness)), .black.opacity(0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .background(Color(white: 0.065)).ignoresSafeArea()
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.45), value: visualMood)
    }

    private func waveButton(_ symbol: String, _ key: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if symbol == "play.fill" || symbol == "pause.fill" {
                    MusicPlaySymbol(playing: model.playing, size: size)
                } else if symbol == "forward.fill" || symbol == "backward.fill" {
                    MusicSkipSymbol(forward: symbol == "forward.fill", size: size,
                                    count: symbol == "forward.fill" ? nextPulse : previousPulse)
                } else {
                    Image(systemName: symbol).font(.system(size: size, weight: .medium))
                        .musicSymbolResponse(symbol, reduced: reduced)
                }
            }.frame(minWidth: 44, minHeight: 52).contentShape(Rectangle())
        }.disabled(model.current == nil).accessibilityLabel(L10n.text(key))
    }

    @ViewBuilder private var applePoster: some View {
        if let track = model.current {
            WavePhoto(url: track.artwork, poster: false, fallbackTitle: track.title, fullResolution: true)
        } else {
            ZStack {
                LinearGradient(colors: [colors.accent.opacity(0.46), Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "waveform").font(.system(size: 74, weight: .medium)).foregroundStyle(.white.opacity(0.92))
                    .offset(y: -38)
            }
        }
    }

    private var appleNotice: some View {
        VStack(spacing: 8) {
            if let transfer = model.preparation {
                WaveTransferLabel(progress: transfer, colors: colors)
            }
            ForEach(model.saving.keys.sorted(), id: \.self) { key in
                if let transfer = model.saving[key] { WaveTransferLabel(progress: transfer, colors: colors) }
            }
            if model.preparation == nil && model.saving.isEmpty, let message = model.status, !message.isEmpty {
                Text(message).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                    .foregroundStyle(.white).shadow(radius: 3).lineLimit(4)
            }
            if model.current == nil {
                if model.loading && enableTelegram == nil {
                    if let progress = model.searchProgress, progress.isFinite {
                        ProgressView(value: min(1, max(0, progress))).tint(.white).frame(maxWidth: 190)
                        Text(progress, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit())
                    } else { ProgressView().tint(.white) }
                } else if model.canForceSearch || enableTelegram != nil {
                    Button(L10n.text(enableTelegram == nil ? "Wave search again" : "Wave Telegram connect"),
                           action: enableTelegram ?? model.forceSearch)
                        .buttonStyle(.borderedProminent).tint(.white.opacity(0.18))
                }
            }
        }.padding(16).frame(maxWidth: .infinity).foregroundStyle(.white)
            .background(LinearGradient(colors: [.clear, .black.opacity(model.current == nil ? 0 : 0.55)], startPoint: .top, endPoint: .bottom))
    }


    private var spectrumWave: some View {
        GeometryReader { geo in
            let w = min(540, max(1, geo.size.width))
            let artworkHeight = max(w * 0.52, min(w * 0.78, geo.size.height - w * 0.67 - 60))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    artwork(artworkHeight)
                        .clipShape(RoundedRectangle(cornerRadius: skin.glass ? 24 : skin.apple ? 12 : 0))
                        .padding(.horizontal, skin.apple ? 24 : 0)
                    caption(w)
                    WaveTimeline(elapsed: model.elapsed, duration: model.duration, color: colors.ink, playing: model.playing,
                                 track: model.current, file: model.waveformFile, seek: model.seek)
                        .padding(.horizontal, w * 0.0455)
                    transport(w)
                        .padding(.horizontal, w * 0.032)
                        .padding(.top, w * 0.017)
                        .padding(.bottom, w * 0.033)
                    moods(w)
                        .clipShape(RoundedRectangle(cornerRadius: skin.apple ? 28 : 0))
                        .padding(.horizontal, w * 0.03)
                        .padding(.bottom, w * 0.03)
                }
                .frame(width: w)
                .foregroundStyle(colors.ink)
                .frame(maxWidth: .infinity)
            }
        }
        .background {
            if model.mood == .any {
                WaveTasteWash(moods: model.paletteMoods, base: colors.paper, darkness: darkness, vivid: false)
            } else {
                colors.paper
            }
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.27), value: visualMood)
    }

    private func artwork(_ height: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Group {
                    if skin.apple { applePoster }
                    else { WavePrintPoster(url: model.current?.artwork, colors: colors,
                                multicolor: model.mood == .any, empty: model.current == nil,
                                taste: model.paletteMoods, darkness: darkness,
                                title: model.current?.title ?? L10n.text("Wave"))
                    .equatable() }
                }
                    .id(model.current?.id)
                    .offset(x: reduced ? 0 : posterOffset)
                    .transition(.opacity)
                    .animation(reduced ? nil : .easeInOut(duration: 0.22), value: model.current?.id)
            }
                // A fixed touch surface never moves with the drawing. Retarget
                // the current spring if a second drag starts during settlement.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture { if model.current != nil { model.togglePlayback() } }
                .simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .updating($holdingPoster) { _, active, _ in active = true }
                    .onChanged { value in
                        guard let track = model.current else { return }
                        let dx = value.translation.width, dy = value.translation.height
                        if posterHorizontal == nil {
                            posterHorizontal = abs(dx) > abs(dy) * 1.15
                            posterTrackID = track.id
                        }
                        guard !reduced, posterHorizontal == true, posterTrackID == track.id else { return }
                        let limit = min(70, max(28, height * 0.20))
                        let distance = dx * 0.54
                        let target = limit * distance / (limit + abs(distance))
                        withAnimation(.interactiveSpring(response: 0.17, dampingFraction: 0.92)) {
                            posterOffset = target
                        }
                    }
                    .onEnded { value in
                        defer { settlePoster() }
                        guard posterHorizontal == true, let track = model.current, posterTrackID == track.id else { return }
                        let dx = value.translation.width
                        let projected = value.predictedEndTranslation.width
                        guard abs(dx) > abs(value.translation.height),
                              abs(dx) >= min(58, height * 0.23) || (abs(dx) >= 24 && abs(projected) > 95 && projected * dx > 0) else { return }
                        move(forward: dx < 0)
                    })
                .onChange(of: holdingPoster) { pressed in
                    if !pressed && (posterOffset != 0 || posterHorizontal != nil) { settlePoster() }
                }
                .onChange(of: model.current?.id) { _ in settlePoster() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.text(model.playing ? "Pause" : "Play"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.togglePlayback() }
                .accessibilityIdentifier("wave.poster")
            if skin.apple { appleNotice }
            else {
            WaveNoticePanel(message: model.preparation == nil && model.saving.isEmpty ? model.status : nil,
                            empty: model.current == nil, progress: model.searchProgress,
                            searching: model.loading && enableTelegram == nil,
                            canSearch: model.canForceSearch || enableTelegram != nil, colors: colors,
                            actionLabel: enableTelegram == nil ? "Wave search again" : "Wave Telegram connect",
                            search: enableTelegram ?? model.forceSearch)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let mood = model.current?.mood {
                Text(WaveMoodLabel.title(mood).uppercased())
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.65)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(width: 118, height: 23)
                    .foregroundStyle(colors.plateInk)
                    .background(colors.plate)
                    .rotationEffect(.degrees(-90))
                    // Reserve the rotated bounds in layout so the badge stays inside the poster clip.
                    .frame(width: 23, height: 118)
                    .padding(.trailing, 14)
                    .padding(.bottom, 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let transfer = model.preparation {
                    WaveTransferLabel(progress: transfer, colors: colors)
                }
                ForEach(model.saving.keys.sorted(), id: \.self) { key in
                    if let transfer = model.saving[key] { WaveTransferLabel(progress: transfer, colors: colors) }
                }
                Button(action: openQueue) {
                    WaveReadyLabel(ready: model.upcoming.count, target: WaveSession.readyTarget,
                                   loading: model.loading || model.preparation != nil, colors: colors)
                }
                .buttonStyle(OfflineArtworkPressStyle())
                .accessibilityLabel(L10n.text("Queue") + ", " + L10n.text("Ready"))
                .accessibilityValue("\(model.upcoming.count) / \(WaveSession.readyTarget)")
                .accessibilityIdentifier("wave.ready")
            }
            .padding(.leading, 14).padding(.bottom, 12).padding(.trailing, 50)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: height)
        .clipped()
    }

    private func settlePoster() {
        withAnimation(reduced ? nil : .spring(response: 0.33, dampingFraction: 0.86)) {
            posterOffset = 0
        }
        posterHorizontal = nil
        posterTrackID = nil
    }

    private func select(_ song: WaveCandidate) {
        nextPulse &+= 1
        model.selectUpcoming(song.id)
    }

    private func move(forward: Bool) {
        if forward { nextPulse &+= 1; model.next() }
        else { previousPulse &+= 1; model.previous() }
    }

    private func caption(_ width: CGFloat) -> some View {
        HStack(spacing: width * 0.03) {
            VStack(alignment: .leading, spacing: width * 0.008) {
                Text(model.current?.title ?? L10n.text("Wave"))
                    .font(skin.apple ? .title2.bold() : .system(size: max(20, width * 0.08), weight: .heavy))
                    .tracking(skin.apple ? 0 : -width * 0.0044)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                if let artist = model.current?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: max(13, width * 0.04), weight: .medium))
                        .tracking(-0.45)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                HStack(spacing: width * 0.01) {
                    ForEach(Array(model.upcoming.prefix(2)), id: \.id) { song in
                        Button { select(song) } label: {
                            WavePhoto(url: song.artwork, poster: false, fallbackTitle: song.title)
                                .frame(width: max(44, width * 0.13), height: max(44, width * 0.13))
                                .background(colors.plate.opacity(0.16))
                                .overlay { Rectangle().strokeBorder(colors.ink, lineWidth: 1) }
                        }.buttonStyle(OfflineArtworkPressStyle())
                            .accessibilityLabel(L10n.text("Play") + ": " + song.title)
                    }
                }
            }
        }
        .frame(minHeight: max(72, width * 0.22))
        .padding(.horizontal, width * 0.0455)
        .padding(.top, width * 0.02)
    }

    private func transport(_ width: CGFloat) -> some View {
        let height = max(56, width * 0.174)
        return HStack(spacing: width * 0.01) {
            Button {
                rejectPulse &+= 1
                model.dislike()
            } label: {
                WaveRejectMark(trigger: rejectPulse)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Dislike")).disabled(model.current == nil)
            skipButton(forward: false)
            Button(action: model.togglePlayback) {
                OfflinePlayMorph(playing: model.playing, size: max(32, width * 0.10))
                    .foregroundStyle(colors.plateInk)
                    .offset(x: model.playing ? 0 : 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if skin.apple { Circle().fill(colors.plate) }
                        else { WaveSlant(lead: 0.10, trail: 0.10).fill(colors.plate) }
                    }
                    .contentShape(Rectangle())
            }
            .frame(width: width * 0.31)
            .accessibilityIdentifier("wave.play")
            .accessibilityLabel(L10n.text(model.playing ? "Pause" : "Play"))
            .disabled(model.current == nil)
            skipButton(forward: true)
            OfflineHeart(liked: model.liked, accent: colors.ink, neutral: colors.ink,
                         accessibilityTitle: L10n.text("Like")) { model.like() }
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(model.liked ? .isSelected : [])
                .disabled(model.current == nil)
        }
        .frame(height: height)
        .buttonStyle(OfflineArtworkPressStyle())
    }

    private func skipButton(forward: Bool) -> some View {
        Button { move(forward: forward) } label: {
            OfflineSkipIcon(forward: forward, trigger: forward ? nextPulse : previousPulse)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text(forward ? "Next" : "Previous"))
    }

    private func moods(_ width: CGFloat) -> some View {
        let options: [WaveMood] = [.any, .joy, .sad, .calm, .energy]
        let weights: [CGFloat] = [1.19, 0.85, 1.10, 0.93, 1]
        let unit = width * 0.94 / 5.07
        let index = options.firstIndex(of: model.mood) ?? 0
        let start = weights.prefix(index).reduce(0, +) * unit
        return ZStack(alignment: .leading) {
            WaveSlant(lead: index == 0 ? 0 : 0.10, trail: index == 4 ? 0 : 0.10)
                .fill(colors.plate)
                .frame(width: weights[index] * unit)
                .offset(x: start)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { i in
                    WaveMoodButton(mood: options[i], selected: index == i,
                                   colors: colors, width: width) { model.setMood(options[i]) }
                        .frame(width: weights[i] * unit)
                }
            }
        }
        .frame(height: min(76, max(55, width * 0.15)))
        .animation(reduced ? nil : .spring(response: 0.31, dampingFraction: 0.77), value: index)
        .overlay(alignment: .top) { Rectangle().fill(colors.ink.opacity(0.25)).frame(height: 1).allowsHitTesting(false) }
        .overlay(alignment: .bottom) { Rectangle().fill(colors.ink.opacity(0.25)).frame(height: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Filter by mood"))
    }
}

struct WaveVisualColors: Equatable {
    let paper: Color, ink: Color, plate: Color, plateInk: Color, accent: Color, printInk: Color

    init(mood: WaveMood, darkness: Double) {
        let pair: (UInt32, UInt32)
        switch mood {
        case .joy: pair = (0xffcb32, 0x231810)
        case .sad: pair = (0x94a7fc, 0x161630)
        case .calm: pair = (0xa6e2bf, 0x103d31)
        case .energy, .any: pair = (0xff532e, 0x10100e)
        }
        let d = darkness.isFinite ? min(1, max(0, darkness)) : 0
        func color(_ hex: UInt32, factor: Double = 1) -> Color {
            Color(red: Double((hex >> 16) & 255) / 255 * factor,
                  green: Double((hex >> 8) & 255) / 255 * factor,
                  blue: Double(hex & 255) / 255 * factor)
        }
        let factor = 1 - d
        let luminance: Double = [(16, 0.2126), (8, 0.7152), (0, 0.0722)].reduce(0) { total, part in
            let x = Double((pair.0 >> part.0) & 255) / 255 * factor
            return total + part.1 * (x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4))
        }
        let lightText = luminance < 0.179
        accent = color(pair.0)
        printInk = color(pair.1)
        paper = color(pair.0, factor: factor)
        ink = lightText ? color(0xf8f8f7) : color(0x10100e)
        plate = lightText ? color(pair.0) : color(pair.1)
        plateInk = lightText ? color(0x10100e) : color(pair.0, factor: max(0.84, factor))
    }
}

private enum WaveMoodLabel {
    static func title(_ mood: WaveMood) -> String {
        switch mood {
        case .any: return L10n.text("Any mood")
        case .joy: return L10n.text("Joy")
        case .sad: return L10n.text("Sadness")
        case .calm: return L10n.text("Calm")
        case .energy: return L10n.text("Energy")
        }
    }
}

private struct WaveMoodButton: View {
    var mood: WaveMood
    var selected: Bool
    var colors: WaveVisualColors
    var width: CGFloat
    var activate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var serial = 0
    @State private var pulse = false

    var body: some View {
        Button {
            activate()
            if !reduced { serial &+= 1 }
        } label: {
            VStack(spacing: 4) {
                WaveMoodMark(mood: mood)
                    .stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                    .frame(width: max(17, width * 0.0525), height: max(17, width * 0.0525))
                    .scaleEffect(x: pulse && mood == .any ? 1.30 : (pulse ? 1.13 : 1),
                                 y: pulse && mood == .calm ? 0.66 : (pulse ? 1.16 : 1))
                    .rotationEffect(.degrees(pulse ? angle : 0))
                    .offset(y: pulse && mood == .sad ? 3 : 0)
                    .accessibilityHidden(true)
                Text(WaveMoodLabel.title(mood))
                    .font(.system(size: max(10.5, min(14, width * 0.03)), weight: selected ? .bold : .semibold))
                    .tracking(-0.25)
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(selected ? colors.plateInk : colors.ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: serial) {
            guard serial != 0, !reduced else { pulse = false; return }
            withAnimation(.easeOut(duration: 0.10)) { pulse = true }
            try? await Task.sleep(nanoseconds: 105_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.56)) { pulse = false }
        }
        .onChange(of: reduced) { if $0 { pulse = false } }
    }

    private var angle: Double {
        switch mood {
        case .any: return 0
        case .joy: return 38
        case .sad: return -8
        case .calm: return 0
        case .energy: return -21
        }
    }
}

private struct WaveMoodMark: Shape {
    var mood: WaveMood
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24)
        }
        return Path { path in
            switch mood {
            case .any:
                path.move(to: p(2, 12))
                path.addCurve(to: p(12, 12), control1: p(2, 4), control2: p(8, 5))
                path.addCurve(to: p(22, 12), control1: p(16, 19), control2: p(22, 20))
                path.addCurve(to: p(12, 12), control1: p(22, 4), control2: p(16, 5))
                path.addCurve(to: p(2, 12), control1: p(8, 19), control2: p(2, 20))
                path.closeSubpath()
            case .joy:
                path.addEllipse(in: CGRect(origin: p(7, 7), size: CGSize(width: r.width * 10 / 24, height: r.height * 10 / 24)))
                for i in 0..<8 {
                    let a = CGFloat(i) * .pi / 4
                    path.move(to: p(12 + cos(a) * 8.1, 12 + sin(a) * 8.1))
                    path.addLine(to: p(12 + cos(a) * 10.1, 12 + sin(a) * 10.1))
                }
            case .sad:
                path.move(to: p(12, 2))
                path.addCurve(to: p(5, 15), control1: p(10, 6), control2: p(5, 10))
                path.addCurve(to: p(19, 15), control1: p(5, 24), control2: p(19, 24))
                path.addCurve(to: p(12, 2), control1: p(19, 10), control2: p(14, 6))
                path.closeSubpath()
                path.move(to: p(9, 15))
                path.addQuadCurve(to: p(11, 18), control: p(9, 17))
            case .calm:
                for y in [CGFloat(7), 12, 17] {
                    path.move(to: p(2, y))
                    for i in 0..<4 {
                        let x = CGFloat(i) * 5 + 2
                        let wave: CGFloat = i.isMultiple(of: 2) ? -3.4 : 3.4
                        path.addQuadCurve(to: p(x + 5, y), control: p(x + 2.5, y + wave))
                    }
                }
            case .energy:
                path.move(to: p(14, 2))
                let points: [(CGFloat, CGFloat)] = [(4, 14), (11, 14), (10, 22), (20, 9), (13, 9)]
                for (x, y) in points {
                    path.addLine(to: p(x, y))
                }
                path.closeSubpath()
            }
        }
    }
}

private struct WaveSlant: Shape {
    var lead: CGFloat
    var trail: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(lead, trail) }
        set { lead = newValue.first; trail = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: r.minX + r.width * lead, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX - r.width * trail, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            path.closeSubpath()
        }
    }
}

private struct WavePrintPoster: View, Equatable {
    var url: URL?
    var colors: WaveVisualColors
    var multicolor: Bool
    var empty: Bool
    var taste: [WaveMood]
    var darkness: Double
    var title: String
    var body: some View {
        ZStack {
            if multicolor {
                WaveTasteWash(moods: taste, base: colors.accent, darkness: darkness, vivid: true)
            } else {
                colors.accent
            }
            if empty {
                WaveEmptyPress(ink: colors.printInk)
            } else {
                WavePhoto(url: url, poster: true, fallbackTitle: title)
                    .blendMode(.multiply)
            }
            Canvas { context, size in
                let w = size.width, h = size.height
                guard w > 0, h > 0 else { return }
                var marks = Path()
                for x in [w * 0.044, w * 0.956] {
                    for y in [h * 0.07, h * 0.93] {
                        marks.move(to: CGPoint(x: x - 6, y: y)); marks.addLine(to: CGPoint(x: x + 6, y: y))
                        marks.move(to: CGPoint(x: x, y: y - 6)); marks.addLine(to: CGPoint(x: x, y: y + 6))
                    }
                }
                var dots = Path()
                for row in 0..<54 {
                    for col in 0..<69 {
                        let v = (row * 97 + col * 37 + row * col * 7) % 19
                        guard v > 5 else { continue }
                        let x = CGFloat(col) * w / 68
                        let y = CGFloat(row) * h / 53
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 0.8 + CGFloat(v) * 0.054, height: 1.15))
                    }
                }
                context.fill(dots, with: .color(colors.printInk.opacity(0.44)))
                context.stroke(marks, with: .color(.white.opacity(0.60)), lineWidth: 0.8)
            }
        }
        .clipped()
    }
}

private struct WavePhoto: View {
    var url: URL?
    var poster: Bool
    var fallbackTitle: String = ""
    var fullResolution = false
    @State private var photo: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        GeometryReader { geo in
            if let photo, loadedURL == url {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .saturation(poster ? 0 : 1)
                    .contrast(poster ? 1.42 : 1)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else {
                WaveMissingArt(seed: fallbackTitle, compact: !poster)
            }
        }
        .task(id: url) {
            guard let url, url.isFileURL else { photo = nil; loadedURL = nil; return }
            let maximum = (poster || fullResolution) ? 960 : 240
            let source = await Task.detached(priority: .utility) { () -> CGImage? in
                let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil)
                guard let imageSource else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maximum
                ]
                return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            photo = source.map { UIImage(cgImage: $0) }
            loadedURL = url
        }
    }
}
