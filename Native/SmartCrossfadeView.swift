import SwiftUI

private extension FadeCurve {
    var title: String {
        switch self {
        case .linear: return L10n.text("Linear")
        case .equalPower: return L10n.text("Equal power")
        case .sCurve: return L10n.text("S-curve")
        }
    }
}

private extension FadePoint {
    var title: String {
        switch self {
        case .start: return L10n.text("Track start")
        case .middle: return L10n.text("Midpoint")
        case .end: return L10n.text("Track end")
        case .beats: return L10n.text("By beats")
        }
    }
}

private struct FadeCurvePicker: View {
    @Binding var curve: FadeCurve

    var body: some View {
        LabeledContent(L10n.text("Fade curve")) {
            Picker(L10n.text("Fade curve"), selection: $curve) {
                ForEach(FadeCurve.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.menu)
        }.frame(minHeight: 44)
    }
}

private struct FadeSlider: View {
    let title: String
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let display: String
    let accent: Color
    var fineTune = false
    @Environment(\.musicAppearance) private var skin

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(display).monospacedDigit().foregroundStyle(.secondary)
                if fineTune {
                    Stepper(title, value: $value, in: bounds, step: step)
                        .labelsHidden().accessibilityValue(display)
                }
            }
            if bounds.lowerBound < bounds.upperBound {
                Group {
                    if skin.apple {
                        Slider(value: $value, in: bounds, step: step).tint(accent)
                    } else {
                        SpectrumValueSlider(value: $value, bounds: bounds, step: step, accent: accent, label: title)
                    }
                }.accessibilityLabel(title).accessibilityValue(display)
            }
        }
    }
}

extension OfflinePlayerSettings {
    var crossfadeSettings: some View {
        let binding = Binding(get: { player.crossfade }, set: { player.setCrossfade($0) })
        let settings = binding.wrappedValue
        let threshold = settings.silenceDB <= -80 ? L10n.text("Off")
            : L10n.format("%lld dB", Int64(settings.silenceDB.rounded()))
        return VStack(alignment: .leading, spacing: 12) {
            switchRow("Smart Crossfade", value: binding.enabled)
            FadeSlider(title: L10n.text("Duration"), value: binding.duration, bounds: 0...12, step: 0.1,
                       display: L10n.format("%.1f s", settings.duration), accent: accent)
            FadeCurvePicker(curve: binding.curve)
            LabeledContent(L10n.text("Start point")) {
                Picker(L10n.text("Start point"), selection: binding.point) {
                    ForEach(FadePoint.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.menu)
            }.frame(minHeight: 44)
            if settings.point == .start || settings.point == .middle {
                Text(L10n.text("The next track starts at this point. The rest of the current track is skipped after the fade."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if settings.point != .beats {
                switchRow("Sync to BPM when available", value: binding.beatSync)
            }
            FadeSlider(title: L10n.text("Silence threshold"), value: binding.silenceDB, bounds: -80 ... -20, step: 1,
                       display: threshold, accent: accent)
            Text(L10n.text("Skip transitions if the track ends below this level."))
                .font(.footnote).foregroundStyle(.secondary)
        }.tint(accent)
    }
}

/// Present from the owner of the list or player. Menu contents disappear on selection.
@MainActor struct TrackCrossfadeAction: View {
    let player: OfflinePlayback
    let track: SavedTrack
    @Binding var selection: SavedTrack?

    static func available(_ track: SavedTrack, player: OfflinePlayback) -> Bool {
        track.cloud == nil && track.id != player.archiveSong?.id && track.unavailable != true
            && track.duration.isFinite && track.duration >= 0.1
    }

    var body: some View {
        if Self.available(track, player: player) {
            Button { selection = track } label: {
                Label(L10n.text("Smart Crossfade"), systemImage: player.crossfadeOverride(for: track) == nil
                      ? "slider.horizontal.3" : "checkmark.circle.fill")
            }
        }
    }
}

@MainActor struct TrackCrossfadeEditor: View {
    @ObservedObject var player: OfflinePlayback
    let track: SavedTrack
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var mode: TrackCrossfade.Mode?
    @State private var curve: FadeCurve
    // Use tenths throughout the editor to keep both sliders and steppers in sync.
    private let ticks: Double
    @State private var start: Double
    @State private var span: Double
    private var end: Double { min(ticks, start + span) }

    init(player: OfflinePlayback, track: SavedTrack, accent: Color) {
        self.player = player
        self.track = track
        self.accent = accent
        let edit = player.crossfadeOverride(for: track)
        let length = max(1, floor(track.duration * 10))
        let width = min(120, max(1, (player.crossfade.duration * 10).rounded()))
        let first = min(length - 1, max(0, edit.map { ($0.start * 10).rounded() } ?? length - width))
        let last = min(length, first + 120, max(first + 1, edit.map { ($0.end * 10).rounded() } ?? length))
        ticks = length
        _start = State(initialValue: first)
        _span = State(initialValue: last - first)
        _mode = State(initialValue: edit?.mode)
        _curve = State(initialValue: edit?.curve ?? player.crossfade.curve)
    }

    private var usesFade: Bool { mode == .manual || mode == .automatic }

    private var cues: some View {
        // Moving the start near the end clips the overlap temporarily. Moving
        // back restores the chosen duration without losing a tenth per drag.
        let last = Binding(get: { end }, set: { span = min(120, max(1, $0 - start)) })
        return VStack(spacing: 12) {
            FadeSlider(title: L10n.text("Start fade"), value: $start, bounds: 0...(ticks - 1), step: 1,
                       display: L10n.format("%.1f s", start / 10), accent: accent, fineTune: true)
            FadeSlider(title: L10n.text("End fade"), value: last, bounds: (start + 1)...min(ticks, start + 120), step: 1,
                       display: L10n.format("%.1f s", end / 10), accent: accent, fineTune: true)
            LabeledContent(L10n.text("Duration"), value: L10n.format("%.1f s", (end - start) / 10))
                .font(.subheadline.monospacedDigit())
        }
    }

    @ViewBuilder private var inheritedSettings: some View {
        let settings = player.crossfade
        if mode == nil && !settings.enabled {
            LabeledContent(L10n.text("Smart Crossfade"), value: L10n.text("Off"))
        } else {
            LabeledContent(L10n.text("Duration"), value: L10n.format("%.1f s", settings.duration))
            LabeledContent(L10n.text("Start point"), value: settings.point.title)
            if mode == nil { LabeledContent(L10n.text("Fade curve"), value: settings.curve.title) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(track.displayTitle).font(.title2.bold())
                    Text(L10n.artist(track) + " · " + track.timeLabel).foregroundStyle(.secondary)
                    Divider()
                    LabeledContent(L10n.text("This track")) {
                        Picker(L10n.text("This track"), selection: $mode) {
                            Text(L10n.text("Use player settings")).tag(Optional<TrackCrossfade.Mode>.none)
                            Text(L10n.text("Auto")).tag(Optional(TrackCrossfade.Mode.automatic))
                            Text(L10n.text("Manual")).tag(Optional(TrackCrossfade.Mode.manual))
                            Text(L10n.text("Off")).tag(Optional(TrackCrossfade.Mode.off))
                        }.labelsHidden().pickerStyle(.menu)
                    }.frame(minHeight: 44)
                    if mode == .manual { cues }
                    if mode == nil || mode == .automatic { inheritedSettings }
                    if usesFade {
                        FadeCurvePicker(curve: $curve)
                        if !player.crossfade.enabled {
                            Text(L10n.text("Saving turns on Smart Crossfade for the player."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }.padding(20)
            }
            .navigationTitle(L10n.text("Smart Crossfade")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("Save"), action: save)
                }
            }
        }
        .tint(accent)
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.75), .large])
    }

    private func save() {
        let edit = mode.map { TrackCrossfade(mode: $0, start: start / 10, end: end / 10, curve: curve) }
        player.setCrossfadeOverride(edit, for: track)
        if usesFade && !player.crossfade.enabled {
            var settings = player.crossfade
            settings.enabled = true
            player.setCrossfade(settings)
        }
        dismiss()
    }
}
