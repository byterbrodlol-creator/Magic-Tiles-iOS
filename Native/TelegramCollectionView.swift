import SwiftUI
import UIKit

/// Shared by Telegram search results and pasted Spotify collections.
@MainActor struct TelegramCollectionView: View {
    let title: String
    let subtitle: String
    let kind: SpotifyCollectionLink.Kind
    let count: Int?
    let cover: Data?
    let sleeve: AnyView?
    let accent: Color
    let started: Bool
    let running: Bool
    let rows: [TelegramCollectionRow]
    let status: String
    let onGetAll: () -> Void
    let retry: (Int?) -> Void
    let openLibrary: () -> Void
    let cancel: () -> Void

    @Environment(\.musicAppearance) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize

    static func artSize(for skin: MusicAppearance) -> CGFloat {
        skin.glass ? 88 : skin.apple ? 78 : 82
    }

    private var tone: Color { skin.apple ? MusicAppearance.tint : accent }
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    var body: some View {
        let saved = rows.lazy.filter { $0.state == .saved }.count
        let failed = rows.lazy.filter { $0.state == .failed }.count
        // The bot may still be sending tracks. Don't report 100% just because
        // everything received so far is saved.
        let total = count ?? (running || rows.isEmpty ? nil : rows.count)
        let visibleRows = started ? rows : []
        let fraction = running && rows.isEmpty ? nil
            : TelegramCollectionRow.transferFraction(rows, saved: saved, total: total)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header(saved: saved, failed: failed, total: total)
                VStack(alignment: .leading, spacing: 14) {
                    if started {
                        progress(fraction: fraction).transition(.opacity)
                        actionRow(canRetry: failed > 0 || (total ?? 0) > rows.count).transition(.opacity)
                    } else {
                        if !status.isEmpty {
                            Text(L10n.notice(status)).font(.caption).foregroundStyle(.secondary)
                        }
                        getAll.transition(.opacity)
                    }
                }
                .animation(reduced ? nil : .easeInOut(duration: 0.25), value: started)
            }
            LazyVStack(spacing: 0) {
                ForEach(visibleRows, id: \.presentationID) { row in
                    VStack(spacing: 0) {
                        track(row)
                        Divider()
                    }
                    .transition(.opacity)
                }
            }
            .padding(.top, visibleRows.isEmpty ? 0 : 14)
            // Files arriving may add rows; progress ticks never animate the layout.
            .animation(reduced ? nil : .easeOut(duration: 0.24), value: visibleRows.map(\.presentationID))
        }
        .padding(skin.apple ? 16 : 14)
        .musicPanel(skin, radius: skin.glass ? 26 : 14)
        .overlay(alignment: .leading) {
            if started && !skin.apple { Rectangle().fill(tone).frame(width: 3) }
        }
        .buttonStyle(.plain)
    }

    private func header(saved: Int, failed: Int, total: Int?) -> some View {
        let artSize = Self.artSize(for: skin)
        let label = L10n.text(kind == .album ? "Album" : "Playlist")
        let detail: String
        if started {
            let savedText = L10n.text("Saved") + " \(saved)" + (total.map { " / \($0)" } ?? "")
            detail = failed > 0 ? savedText + " · " + L10n.text("Failed") + " \(failed)" : savedText
        } else {
            let tracks = total.map { L10n.count("%lld tracks", $0) } ?? ""
            detail = [tracks, subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return layout {
            ZStack {
                TelegramCover(data: cover, size: artSize, accent: tone)
                if let sleeve { sleeve.transition(.opacity) }
            }
            .frame(width: artSize, height: artSize)
            .clipShape(RoundedRectangle(cornerRadius: skin.glass ? 14 : skin.apple ? 9 : 0))
            .animation(reduced ? nil : .easeInOut(duration: 0.26), value: sleeve != nil)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(skin.apple ? label : label.uppercased())
                    .font(.caption.weight(skin.apple ? .semibold : .heavy))
                    .tracking(skin.apple ? 0.3 : 1.3).foregroundStyle(tone)
                Text(title).font(skin.apple ? .title3.bold() : .headline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var getAll: some View {
        Button(action: onGetAll) {
            HStack {
                Text(L10n.text("Get all")).textCase(skin.apple ? nil : .uppercase)
                    .font(.body.weight(skin.apple ? .semibold : .heavy))
                if !skin.apple {
                    Spacer()
                    TelegramVectorIcon(glyph: .arrow).rotationEffect(.degrees(-45))
                }
            }
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity, minHeight: skin.apple ? 46 : 51)
            .foregroundStyle(skin.apple ? Color.white : SpectrumStyle.ink(tone))
            .background {
                if skin.apple { RoundedRectangle(cornerRadius: skin.glass ? 28 : 11).fill(tone) }
                else { SpectrumSlant(left: 0, right: 0.26).fill(tone) }
            }
        }
        .disabled(running)
        .accessibilityLabel(L10n.text("Get all"))
    }

    private func progress(fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if running || fraction != nil {
                SpectrumTransferRail(accent: tone, fraction: fraction)
            }
            HStack(alignment: .firstTextBaseline) {
                // Changing song titles must not move every visible row on each transfer.
                // The title is also in the track list. Keep errors and VoiceOver text intact.
                Text(L10n.notice(status))
                    .lineLimit(running && !typeSize.isAccessibilitySize ? 1 : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let fraction {
                    ZStack(alignment: .trailing) {
                        Text(1.0.formatted(.percent.precision(.fractionLength(0))))
                            .hidden().accessibilityHidden(true)
                        Text((fraction == 1 ? 1 : min(0.99, fraction)).formatted(.percent.precision(.fractionLength(0))))
                    }.monospacedDigit().fixedSize()
                }
            }.font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }

    private func actionRow(canRetry: Bool) -> some View {
        let action: String? = running ? "Cancel" : canRetry ? "Retry failed" : nil
        return layout {
            if let action {
                secondaryButton(action) { if running { cancel() } else { retry(nil) } }
                    .transition(.opacity)
            }
            secondaryButton("Open library", action: openLibrary)
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.22), value: action)
    }

    private func secondaryButton(_ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.text(key)).textCase(skin.apple ? nil : .uppercase)
                .font(.caption.bold()).multilineTextAlignment(.center)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(skin.apple ? tone : Color.primary)
                .background {
                    if skin.apple {
                        RoundedRectangle(cornerRadius: skin.glass ? 21 : 11).fill(.white.opacity(0.1))
                    } else {
                        Rectangle().strokeBorder(.white.opacity(0.3))
                    }
                }
                .contentShape(Rectangle())
        }
    }

    private func track(_ row: TelegramCollectionRow) -> some View {
        let failed = row.state == .failed
        let saved = row.state == .saved
        let errorColor = Color(red: 0.98, green: 0.64, blue: 0.60)
        let colors: [Color] = failed ? [errorColor] : skin.apple ? [tone] : [
            Color(red: 0.90, green: 1, blue: 0.54), tone,
            Color(red: 0.58, green: 0.90, blue: 0.69),
            Color(red: 0.66, green: 0.85, blue: 0.82), tone
        ]
        return layout {
            HStack(spacing: 10) {
                TelegramCover(data: row.cover ?? (kind == .album ? cover : nil), size: 46, accent: tone)
                    .overlay {
                        let border = Rectangle().inset(by: 1.25)
                        border.stroke(Color(white: 0.38), lineWidth: 2.5)
                        border.trim(from: 0, to: row.fraction)
                            .stroke(LinearGradient(colors: colors, startPoint: .topLeading,
                                                   endPoint: .bottomTrailing), lineWidth: 2.5)
                            .animation(reduced ? nil : .linear(duration: 0.28), value: row.fraction)
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(skin.apple ? .subheadline.weight(.medium) : .footnote.bold())
                    if !row.artist.isEmpty { Text(row.artist).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                ZStack(alignment: .trailing) {
                    if !failed && !typeSize.isAccessibilitySize {
                        // Reserve the same trailing column when a download becomes Saved.
                        Text(L10n.text("Downloading")).hidden().accessibilityHidden(true)
                        Text(L10n.text("Saved")).padding(.leading, 18).hidden().accessibilityHidden(true)
                    }
                    HStack(spacing: 4) {
                        if saved { TelegramVectorIcon(glyph: .check, size: 14) }
                        Text(row.stateLabel).accessibilityValue(row.progressValue)
                    }
                }.font(.caption2.bold()).textCase(skin.apple ? nil : .uppercase)
                if failed && !running {
                    Button { retry(row.id) } label: {
                        Text(L10n.text("Retry")).font(.caption.bold())
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(tone)
                    .accessibilityLabel(L10n.text("Retry") + " " + row.title)
                }
            }.foregroundStyle(failed ? errorColor : saved ? tone : Color.secondary)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: failed ? .contain : .combine)
    }
}

private extension TelegramCollectionRow {
    var fraction: CGFloat {
        switch state {
        case .waiting: return 0
        case .downloading(let fraction): return fraction.isFinite ? CGFloat(min(1, max(0, fraction))) : 0
        case .saved, .failed: return 1
        }
    }

    var stateLabel: String {
        switch state {
        case .waiting: return L10n.text("Waiting")
        case .downloading: return L10n.text("Downloading")
        case .saved: return L10n.text("Saved")
        case .failed: return L10n.text("Failed")
        }
    }

    var progressValue: String {
        if case .downloading(let value) = state, value.isFinite {
            return Double(fraction).formatted(.percent.precision(.fractionLength(0)))
        }
        return ""
    }
}

/// Decode once per artwork change, independently of transfer progress updates.
private struct TelegramCover: View {
    let data: Data?
    let size: CGFloat
    let accent: Color
    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            Color.white.opacity(0.09)
            TelegramVectorIcon(glyph: .record, size: size * 0.55).foregroundStyle(accent)
                .opacity(image == nil ? 1 : 0)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .id(ObjectIdentifier(image)).transition(.opacity)
            }
        }
        .frame(width: size, height: size).clipped().accessibilityHidden(true)
        .animation(reduced ? nil : .easeInOut(duration: 0.24), value: image.map { ObjectIdentifier($0) })
        .task(id: data) {
            guard let data else { image = nil; return }
            let thumbnail = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: size, height: size))
            if !Task.isCancelled { image = thumbnail }
        }
    }
}
