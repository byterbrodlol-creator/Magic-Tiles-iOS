import Foundation
import SwiftUI
import UIKit
import ImageIO

/// The reference's Offset layout, rendered by SwiftUI. The library owns its outer header and tabs.
@MainActor struct WaveScreen: View {
    @ObservedObject var model: WaveSession
    var darkness: Double
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    private var visualMood: WaveMood { model.current?.mood ?? model.mood }
    private var colors: WaveVisualColors { WaveVisualColors(mood: visualMood, darkness: darkness) }

    var body: some View {
        GeometryReader { geo in
            let w = min(540, max(1, geo.size.width))
            let artworkHeight = max(w * 0.52, min(w * 0.78, geo.size.height - w * 0.67 - 60))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    artwork(artworkHeight)
                    caption(w)
                    WaveSeekStrip(elapsed: model.elapsed, duration: model.duration,
                                  color: colors.ink, trackID: model.current?.id,
                                  seek: model.seek)
                        .padding(.horizontal, w * 0.0455)
                    transport(w)
                        .padding(.horizontal, w * 0.032)
                        .padding(.top, w * 0.017)
                        .padding(.bottom, w * 0.033)
                    moods(w)
                        .padding(.horizontal, w * 0.03)
                        .padding(.bottom, w * 0.03)
                }
                .frame(width: w)
                .background(colors.paper)
                .foregroundStyle(colors.ink)
                .frame(maxWidth: .infinity)
            }
        }
        .background(colors.paper)
        .animation(reduced ? nil : .easeInOut(duration: 0.27), value: visualMood)
    }

    private func artwork(_ height: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            WavePrintPoster(url: model.current?.artwork, colors: colors,
                            multicolor: model.mood == .any, fallback: model.current == nil)
                .equatable()
                .accessibilityHidden(true)
            if let status = model.status, !status.isEmpty {
                Text(status)
                    .font(.system(.caption, design: .monospaced, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(colors.plate, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(colors.plateInk)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if model.loading {
                ProgressView()
                    .tint(colors.plateInk)
                    .padding(13)
                    .background(colors.plate, in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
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
        }
        .frame(height: height)
        .clipped()
    }

    private func caption(_ width: CGFloat) -> some View {
        HStack(spacing: width * 0.03) {
            VStack(alignment: .leading, spacing: width * 0.008) {
                Text(model.current?.title ?? L10n.text("Wave"))
                    .font(.system(size: max(20, width * 0.08), weight: .heavy))
                    .tracking(-width * 0.0044)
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
                        WavePhoto(url: song.artwork, poster: false)
                            .frame(width: max(34, width * 0.13), height: max(34, width * 0.13))
                            .background(colors.plate.opacity(0.16))
                            .overlay { Rectangle().strokeBorder(colors.ink, lineWidth: 1) }
                            .accessibilityLabel(L10n.text("Next") + ": " + song.title)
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
            control(model.dislike, icon: "hand.thumbsdown", label: "Dislike", width: width)
                .disabled(model.current == nil)
            control(model.previous, icon: "backward.end.fill", label: "Previous", width: width)
            Button(action: model.togglePlayback) {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: max(25, width * 0.084), weight: .semibold))
                    .foregroundStyle(colors.plateInk)
                    .offset(x: model.playing ? 0 : 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { WaveSlant(lead: 0.10, trail: 0.10).fill(colors.plate) }
                    .contentShape(Rectangle())
            }
            .frame(width: width * 0.31)
            .accessibilityLabel(L10n.text(model.playing ? "Pause" : "Play"))
            .disabled(model.current == nil)
            control(model.next, icon: "forward.end.fill", label: "Next", width: width)
            control(model.like, icon: model.liked ? "heart.fill" : "heart", label: "Like", width: width)
                .accessibilityAddTraits(model.liked ? .isSelected : [])
                .disabled(model.current == nil)
        }
        .frame(height: height)
        .buttonStyle(WavePressStyle())
    }

    private func control(_ action: @escaping () -> Void, icon: String, label: String, width: CGFloat) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: max(19, width * 0.059), weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text(label))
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

private struct WavePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduced && configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

private struct WaveSeekStrip<ID: Equatable>: View {
    var elapsed: Double
    var duration: Double
    var color: Color
    var trackID: ID?
    var seek: (Double) -> Void
    @State private var preview: Double?
    @State private var dragTrackID: ID?
    @State private var dragging = false
    private var length: Double { duration.isFinite ? max(0, duration) : 0 }
    private var position: Double { preview ?? (elapsed.isFinite ? min(length, max(0, elapsed)) : 0) }

    var body: some View {
        HStack(spacing: 8) {
            Text(stamp(position)).accessibilityHidden(true)
            GeometryReader { geo in
                let railWidth = max(1, geo.size.width - 12)
                let offset = length > 0 ? CGFloat(position / length) * railWidth : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.25)).frame(width: railWidth, height: 4).offset(x: 6)
                    Capsule().fill(color).frame(width: offset, height: 4).offset(x: 6)
                    Circle().fill(color).frame(width: 11, height: 11).offset(x: offset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard length > 0 else { return }
                    if !dragging { dragTrackID = trackID; dragging = true }
                    guard dragTrackID == trackID else { return }
                    preview = length * Double(min(1, max(0, (value.location.x - 6) / railWidth)))
                }.onEnded { _ in
                    if dragTrackID == trackID, let preview { seek(preview) }
                    preview = nil
                    dragTrackID = nil
                    dragging = false
                })
            }
            .accessibilityLabel(L10n.text("Seek"))
            .accessibilityValue(stamp(position) + " / " + stamp(length))
            .accessibilityAdjustableAction { direction in
                guard length > 0 else { return }
                switch direction {
                case .increment: seek(min(length, position + 5))
                case .decrement: seek(max(0, position - 5))
                @unknown default: break
                }
            }
            Text(stamp(length)).accessibilityHidden(true)
        }
        .foregroundStyle(color)
        .font(.system(.caption, design: .monospaced, weight: .medium))
        .monospacedDigit()
        .frame(height: 46)
        .onChange(of: trackID) { _ in preview = nil }
    }

    private func stamp(_ value: Double) -> String {
        let n = Int(min(360_000, max(0, value)))
        return "\(n / 60):\(String(format: "%02d", n % 60))"
    }
}

private struct WavePrintPoster: View, Equatable {
    var url: URL?
    var colors: WaveVisualColors
    var multicolor: Bool
    var fallback: Bool
    var body: some View {
        ZStack {
            colors.accent
            if multicolor {
                RadialGradient(colors: [Color(red: 1, green: 0.79, blue: 0.31), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 400)
                RadialGradient(colors: [Color(red: 0.57, green: 0.65, blue: 0.95).opacity(0.68), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 310)
            }
            WavePhoto(url: url, poster: true)
                .blendMode(.multiply)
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
            if fallback {
                Image(systemName: "waveform")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(colors.printInk.opacity(0.56))
            }
        }
        .clipped()
    }
}

private struct WavePhoto: View {
    var url: URL?
    var poster: Bool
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
            } else if !poster {
                Image(systemName: "music.note")
                    .font(.system(size: 18))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LinearGradient(colors: [.white, .black.opacity(0.58), .white], startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
        .task(id: url) {
            guard let url else { photo = nil; loadedURL = nil; return }
            let bytes: Data?
            if url.isFileURL { bytes = nil }
            else { bytes = await WaveArtworkRequest.shared.image(url) }
            guard !Task.isCancelled else { return }
            let maximum = poster ? 960 : 240
            let source = await Task.detached(priority: .utility) { () -> CGImage? in
                let imageSource = url.isFileURL
                    ? CGImageSourceCreateWithURL(url as CFURL, nil)
                    : bytes.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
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

/// Metadata can point at arbitrary hosts. Never request an unapproved host or
/// follow its redirects; collect no more than 2 MiB per visible artwork.
private final class WaveArtworkRequest: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = WaveArtworkRequest()
    private static let limit = 2 * 1024 * 1024
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 7
        configuration.timeoutIntervalForResource = 10
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: shared, delegateQueue: nil)
    }()

    private static func permits(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["archive.org", "audius.co"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func image(_ url: URL) async -> Data? {
        guard Self.permits(url), !Task.isCancelled else { return nil }
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await Self.session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url.map(Self.permits) == true, http.mimeType?.hasPrefix("image/") == true,
                  http.expectedContentLength <= Int64(Self.limit) else { return nil }
            var data = Data()
            for try await byte in bytes {
                if data.count >= Self.limit || Task.isCancelled { return nil }
                data.append(byte)
            }
            return data.isEmpty ? nil : data
        } catch { return nil }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(Self.permits) == true ? request : nil)
    }
}
