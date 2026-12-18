import Foundation
import SwiftUI

/// The same seek rail as the offline player, including the real 44→76 pt
/// expansion. Opening this panel is independent of audio/sample availability.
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
    @State private var preparedID: String?
    private var length: Double { duration.isFinite ? max(0, duration) : 0 }
    private var position: Double { preview ?? (elapsed.isFinite ? min(length, max(0, elapsed)) : 0) }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.32) }
    private var sampleKey: String { "\(track?.id ?? "")|\(file?.lastPathComponent ?? "")" }
    private var visibleBins: [CGFloat] { preparedID == sampleKey ? bins : [] }
    private var message: String {
        if track == nil { return L10n.text("Wave timeline waiting") }
        return L10n.text(failed ? "Wave peaks unavailable" : "Wave loading peaks")
    }
    private var modeBinding: Binding<Bool> {
        Binding(get: { expanded }, set: { value in withAnimation(motion) { expanded = value } })
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(stamp(position)).accessibilityHidden(true)
            OfflineSeekRail(elapsed: elapsed, duration: length, peaks: visibleBins,
                            accent: color, centered: true, expectsSamples: true,
                            idleInk: color, closedHeight: 44, openHeight: 76,
                            expanded: modeBinding, seek: seek, previewChanged: { preview = $0 })
                .id(sampleKey)
                .background(alignment: .center) {
                    if expanded {
                        RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.07))
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .top) {
                    if expanded && visibleBins.isEmpty {
                        Text(message)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .lineLimit(2).minimumScaleFactor(0.8)
                            .padding(.horizontal, 4).padding(.top, 4)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("wave.seek")
                .accessibilityLabel(L10n.text("Offline seek"))
                .accessibilityValue(stamp(position) + " / " + stamp(length))
                .accessibilityHint(expanded && visibleBins.isEmpty ? message : L10n.text("Wave timeline hint"))
                .accessibilityAdjustableAction { direction in
                    guard length > 0 else { return }
                    switch direction {
                    case .increment: seek(min(length, position + 5))
                    case .decrement: seek(max(0, position - 5))
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text(L10n.text("Offline waveform"))) { modeBinding.wrappedValue.toggle() }
            Text(stamp(length)).accessibilityHidden(true)
            Button { modeBinding.wrappedValue.toggle() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(color.opacity(expanded ? 0.16 : 0.06))
                        .frame(width: 34, height: 28)
                    HStack(spacing: 2) {
                        SpectrumIcon(symbol: "waveform", size: 15)
                        SpectrumIcon(symbol: "chevron.down", size: 9)
                            .rotationEffect(.degrees(expanded ? 0 : 180))
                    }
                }.frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(OfflineArtworkPressStyle())
            .accessibilityIdentifier("wave.timeline.toggle")
            .accessibilityLabel(L10n.text("Offline waveform"))
            .accessibilityValue(L10n.text(expanded ? "Expanded" : "Collapsed"))
        }
        .foregroundStyle(color)
        .font(.system(.caption, design: .monospaced, weight: .medium)).monospacedDigit()
        .onChange(of: sampleKey) { _ in
            bins = []; preparedID = nil; failed = false; preview = nil
        }
        .task(id: sampleKey + (expanded ? "|open" : "|closed")) {
            guard expanded, let track, preparedID != sampleKey else { return }
            let key = sampleKey
            failed = false
            let result = await WavePeaks.load(track: track, file: file)
            guard !Task.isCancelled, sampleKey == key else { return }
            bins = result
            failed = result.isEmpty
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
            // Screenshot seed only. Touch/UI tests run under a different mode;
            // this flag must never be treated as evidence of a recognized swipe.
            expanded = ["wave-rail", "wave-rail-empty"].contains(ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] ?? "")
        }
#endif
    }

    private func stamp(_ value: Double) -> String {
        let n = Int(min(360_000, max(0, value)))
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}

/// The downloaded Telegram file supplies real peaks. No second request or
/// network-based waveform service is needed.
private enum WavePeaks {
    static func load(track: WaveCandidate, file: URL?) async -> [CGFloat] {
        guard let file, file.isFileURL else { return [] }
        let worker = Task.detached(priority: .utility) { () -> [CGFloat] in
            guard let values = try? AudioWaveform.samples(file, key: "wave|" + track.id) else { return [] }
            return bins(values)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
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
