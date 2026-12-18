import Foundation
import SwiftUI
import UIKit

/// A direction is chosen once. A system interruption or track replacement never
/// seeks, even if a horizontal preview was already being dragged.
struct WaveRailDrag {
    enum Axis { case vertical, horizontal }
    private(set) var axis: Axis?
    mutating func update(x: CGFloat, y: CGFloat) {
        guard axis == nil, max(abs(x), abs(y)) >= 6 else { return }
        axis = abs(y) > abs(x) ? .vertical : .horizontal
    }
    func changesStyle(travel: CGFloat, duration: TimeInterval) -> Bool {
        axis == .vertical && (abs(travel) >= 18 || (abs(travel) >= 12 && duration < 0.16))
    }
}

struct WaveTimeline: View {
    let elapsed: Double, duration: Double
    let color: Color
    let track: WaveCandidate?
    let file: URL?
    let seek: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("wave.timeline.expanded") private var expanded = false
    @State private var bins: [CGFloat] = []
    @State private var failed = false
    @State private var preview: Double?
    @State private var drag = WaveRailDrag()
    @State private var began = Date.distantPast
    @State private var interactive: CGFloat?
    @State private var origin: CGFloat = 0.5
    @State private var dragTrackID: String?
    @State private var preparedID: String?
    private var length: Double { duration.isFinite ? max(0, duration) : 0 }
    private var position: Double { preview ?? (elapsed.isFinite ? max(0, min(length, elapsed)) : 0) }
    private var fraction: CGFloat { length > 0 ? CGFloat(position / length) : 0 }
    private var morph: CGFloat { interactive ?? (expanded ? 1 : 0) }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.27) }
    private var sampleKey: String { "\(track?.id ?? "")|\(file?.lastPathComponent ?? "")" }

    var body: some View {
        HStack(spacing: 8) {
            Text(stamp(position)).accessibilityHidden(true)
            GeometryReader { geo in
                let railWidth = max(1, geo.size.width - 12)
                ZStack {
                    WaveRailDrawing(peaks: bins, color: color, progress: fraction,
                                    morph: morph, origin: origin)
                    if expanded && bins.isEmpty && track != nil {
                        Text(L10n.text(failed ? "Wave peaks unavailable" : "Wave loading peaks"))
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .accessibilityHidden(true)
                    }
                    WaveRailTouch(
                        began: { x in
                            began = Date(); drag = WaveRailDrag(); dragTrackID = track?.id
                            origin = min(1, max(0, (x - 6) / railWidth))
                        },
                        moved: { x, dx, dy in
                            guard dragTrackID == track?.id else { return }
                            drag.update(x: dx, y: dy)
                            if drag.axis == .horizontal, length > 0 {
                                preview = Double(min(1, max(0, (x - 6) / railWidth))) * length
                            } else if drag.axis == .vertical, !reduced {
                                let change = min(1, max(0, (abs(dy) - 5) / 39))
                                interactive = expanded ? 1 - change : change
                            }
                        },
                        ended: { x, dx, dy, cancelled in
                            if !cancelled && dragTrackID == track?.id {
                                drag.update(x: dx, y: dy)
                                if drag.changesStyle(travel: dy, duration: Date().timeIntervalSince(began)) {
                                    toggleStyle()
                                } else if drag.axis == .horizontal && length > 0 {
                                    seek(Double(min(1, max(0, (x - 6) / railWidth))) * length)
                                }
                            }
                            reset()
                        },
                        tapped: { x in
                            guard length > 0 else { return }
                            seek(Double(min(1, max(0, (x - 6) / railWidth))) * length)
                        }
                    )
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("wave.seek")
                .accessibilityLabel(L10n.text("Seek"))
                .accessibilityValue(stamp(position) + " / " + stamp(length))
                .accessibilityHint(L10n.text("Wave timeline hint"))
                .accessibilityAdjustableAction { direction in
                    guard length > 0 else { return }
                    switch direction {
                    case .increment: seek(min(length, position + 5))
                    case .decrement: seek(max(0, position - 5))
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text(L10n.text("Offline waveform"))) { toggleStyle() }
            }
            Text(stamp(length)).accessibilityHidden(true)
        }
        .foregroundStyle(color)
        .font(.system(.caption, design: .monospaced, weight: .medium)).monospacedDigit()
        .frame(height: 48)
        .onChange(of: sampleKey) { _ in
            bins = []; preparedID = nil; failed = false; reset()
        }
        .task(id: sampleKey + (expanded ? "|open" : "|closed")) {
            guard expanded, let track, preparedID != sampleKey else { return }
            let key = sampleKey
            let result = await WavePeaks.load(track: track, file: file)
            guard !Task.isCancelled, sampleKey == key else { return }
            bins = result
            failed = result.isEmpty
            // A later close/open may retry an unavailable stream, but never on clock ticks.
            if !result.isEmpty { preparedID = key }
#if SPECTRUM_VISUAL_CAPTURE
            if !result.isEmpty, ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "wave-rail" {
                let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/wave-rail-verified")
                try? "expanded=true peaks=\(result.count)\n".write(to: url, atomically: true, encoding: .utf8)
            }
#endif
        }
#if SPECTRUM_VISUAL_CAPTURE
        .onAppear {
            if ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "wave-rail" {
                expanded = false
                var fixture = WaveRailDrag()
                fixture.update(x: 2, y: -30)
                if fixture.changesStyle(travel: -30, duration: 0.21) { toggleStyle() }
            } else { expanded = false }
        }
#endif
    }

    private func toggleStyle() { withAnimation(motion) { expanded.toggle(); interactive = nil } }
    private func reset() {
        withAnimation(motion) { interactive = nil }
        preview = nil; drag = WaveRailDrag(); dragTrackID = nil
    }
    private func stamp(_ value: Double) -> String {
        let n = Int(min(360_000, max(0, value)))
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}

/// A dedicated rail recognizer takes precedence over the enclosing library
/// scroll only for touches beginning on this 48-point strip. Scroll anywhere else.
private struct WaveRailTouch: UIViewRepresentable {
    let began: (CGFloat) -> Void
    let moved: (CGFloat, CGFloat, CGFloat) -> Void
    let ended: (CGFloat, CGFloat, CGFloat, Bool) -> Void
    let tapped: (CGFloat) -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.input = self
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) { uiView.input = self }

    final class Surface: UIView {
        var input: WaveRailTouch?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        private weak var configuredScroll: UIScrollView?
        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            isAccessibilityElement = false
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(didTap(_:)))
            tap.require(toFail: pan)
            addGestureRecognizer(tap)
        }
        required init?(coder: NSCoder) { return nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    if configuredScroll !== scroll {
                        scroll.panGestureRecognizer.require(toFail: pan)
                        configuredScroll = scroll
                    }
                    break
                }
                ancestor = view.superview
            }
        }
        @objc private func didTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended { input?.tapped(recognizer.location(in: self).x) }
        }
        @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
            let at = recognizer.location(in: self), delta = recognizer.translation(in: self)
            switch recognizer.state {
            case .began:
                input?.began(at.x - delta.x)
                input?.moved(at.x, delta.x, delta.y)
            case .changed: input?.moved(at.x, delta.x, delta.y)
            case .ended, .failed, .cancelled: input?.ended(at.x, delta.x, delta.y, recognizer.state != .ended)
            default: break
            }
        }
    }
}

private struct WaveRailDrawing: View, Animatable {
    let peaks: [CGFloat], color: Color
    var progress: CGFloat, morph: CGFloat, origin: CGFloat
    var animatableData: CGFloat { get { morph } set { morph = newValue } }
    var body: some View {
        Canvas { context, size in
            let width = max(1, size.width - 12), cy = size.height / 2
            let p = min(1, max(0, progress))
            let m = peaks.isEmpty ? 0 : min(1, max(0, morph))
            let x = 6 + width * p
            if m < 1 {
                let rail = CGRect(x: 6, y: cy - 1.5, width: width, height: 3)
                context.fill(Path(roundedRect: rail, cornerRadius: 1.5), with: .color(color.opacity(Double(1-m) * 0.30)))
                context.fill(Path(CGRect(x: 6, y: cy - 1.5, width: width * p, height: 3)), with: .color(color.opacity(Double(1-m))))
            }
            if m > 0 {
                let stride = width / CGFloat(max(peaks.count, 1)), count = CGFloat(peaks.count)
                for (i, peak) in peaks.enumerated() {
                    let at = CGFloat(i) / count
                    let local = min(1, max(0, m * 1.35 - abs(at - origin) * 0.35))
                    let h = 3 + local * (4 + 30 * peak)
                    let bar = CGRect(x: 6 + CGFloat(i) * stride, y: cy - h/2, width: max(1, stride * 0.65), height: h)
                    context.fill(Path(bar), with: .color(color.opacity(Double(m) * (at <= p ? 1 : 0.4))))
                }
            }
            let dot = 10 - 7*m, h = 10 + m*29
            context.fill(Path(roundedRect: CGRect(x: x-dot/2, y: cy-h/2, width: dot, height: h), cornerRadius: dot/2),
                         with: .color(color))
        }
    }
}

/// Never download the full stream to draw the timeline. Audius exposes public,
/// precomputed peaks; Telegram files are already staged and use the player's DSP.
private enum WavePeaks {
    private struct Response: Decodable {
        struct Values: Decodable { let peaks: [Float] }
        let data: Values
    }

    static func load(track: WaveCandidate, file: URL?) async -> [CGFloat] {
        if let file, file.isFileURL {
            let worker = Task.detached(priority: .utility) { () -> [CGFloat] in
                guard let values = try? AudioWaveform.samples(file, key: "wave|" + track.id) else { return [] }
                return bins(values)
            }
            return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        }
        guard case .audius(let item) = track.backend, item.canStream,
              OnlineMusicCatalog.validID(item.remoteID),
              let base = URL(string: "https://api.audius.co/v1/tracks") else { return [] }
        let url = base.appendingPathComponent(item.remoteID).appendingPathComponent("waveform")
        do {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await client.bytes(for: request)
            defer { bytes.task.cancel() }
            let limit = 192 * 1024
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  response.url == url, http.expectedContentLength <= Int64(limit) else { return [] }
            var data = Data()
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < limit else { return [] }
                data.append(byte)
            }
            let peaks = try JSONDecoder().decode(Response.self, from: data).data.peaks
            guard peaks.count <= 16_384 else { return [] }
            return bins(peaks)
        } catch { return [] }
    }

    private static let client: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    static func bins(_ values: [Float]) -> [CGFloat] {
        guard !values.isEmpty, values.allSatisfy(\.isFinite) else { return [] }
        let count = min(72, values.count)
        var bins = Array(repeating: Float(0), count: count)
        for (i, v) in values.enumerated() {
            let k = min(count - 1, i * count / values.count)
            bins[k] = max(bins[k], abs(v))
        }
        let high = max(0.0001, bins.max() ?? 1)
        return bins.map { CGFloat(sqrt($0 / high)) }
    }
}
