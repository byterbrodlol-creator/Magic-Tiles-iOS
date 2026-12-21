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
    var selection: Binding<Set<Int64>>? = nil
    var canChooseMore = false
    var choose: (() -> Void)? = nil
    var refresh: (() -> Void)? = nil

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
                    if selection != nil {
                        if !status.isEmpty {
                            progress(fraction: nil)
                        }
                        if running {
                            secondaryButton("Cancel", action: cancel)
                        } else if rows.isEmpty, let choose {
                            secondaryButton("Retry", action: choose)
                        } else if let refresh {
                            secondaryButton("Album refresh list", action: refresh)
                        }
                    } else if started {
                        progress(fraction: fraction).transition(.opacity)
                        actionRow(canRetry: failed > 0 || (total ?? 0) > rows.count).transition(.opacity)
                        if !running, failed > 0, canChooseMore, let choose {
                            secondaryButton("Album choose tracks", action: choose)
                        }
                    } else {
                        if !status.isEmpty {
                            Text(L10n.notice(status)).font(.caption).foregroundStyle(.secondary)
                        }
                        getAll.transition(.opacity)
                        if let choose {
                            secondaryButton("Album choose tracks", action: choose)
                                .disabled(running)
                                .accessibilityIdentifier("album-choose")
                        }
                    }
                }
                .animation(reduced ? nil : .easeInOut(duration: 0.25), value: started)
            }
            LazyVStack(spacing: 0) {
                ForEach(visibleRows, id: \.presentationID) { row in
                    VStack(spacing: 0) {
                        if let selection, let id = row.messageID, row.state != .saved {
                            AlbumTrackChoice(id: id, selection: selection, accent: tone) {
                                TelegramCover(data: row.cover ?? (kind == .album ? cover : nil),
                                              size: 46, accent: tone)
                                trackLabel(row)
                            }
                            .padding(.vertical, 11)
                        } else {
                            track(row)
                        }
                        Divider()
                    }
                    .transition(.opacity)
                }
            }
            .padding(.top, visibleRows.isEmpty ? 0 : 14)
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
        if started && selection == nil {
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
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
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
            } else if canChooseMore, let choose {
                secondaryButton("Album choose tracks", action: choose)
            } else if let refresh {
                secondaryButton("Album refresh list", action: refresh)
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

    private func trackLabel(_ row: TelegramCollectionRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.title).font(skin.apple ? .subheadline.weight(.medium) : .footnote.bold())
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if !row.artist.isEmpty {
                Text(row.artist).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                trackLabel(row)
            }
            HStack(spacing: 4) {
                ZStack(alignment: .trailing) {
                    if !typeSize.isAccessibilitySize {
                        // Keep the text column unchanged through waiting,
                        // downloading, failure, retry and completion.
                        Text(L10n.text("Downloading")).hidden().accessibilityHidden(true)
                        Text(L10n.text("Waiting")).hidden().accessibilityHidden(true)
                        Text(L10n.text("Saved")).padding(.leading, 18).hidden().accessibilityHidden(true)
                        Text(L10n.text("Retry")).hidden().accessibilityHidden(true)
                    }
                    if failed && !running {
                        Button { retry(row.id) } label: {
                            Text(L10n.text("Retry")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .foregroundStyle(tone)
                        .accessibilityLabel(L10n.text("Retry") + " " + row.title)
                    } else {
                        HStack(spacing: 4) {
                            if saved { TelegramVectorIcon(glyph: .check, size: 14) }
                            Text(row.stateLabel).accessibilityValue(row.progressValue)
                        }
                    }
                }.font(.caption2.bold()).textCase(skin.apple ? nil : .uppercase)
            }.foregroundStyle(failed ? errorColor : saved ? tone : Color.secondary)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: failed ? .contain : .combine)
    }
}

/// One full-width hit area for each song in either album browser.
struct AlbumTrackChoice<Label: View>: View {
    let id: Int64
    @Binding var selection: Set<Int64>
    let accent: Color
    @ViewBuilder let label: () -> Label
    @Environment(\.musicAppearance) private var skin

    var body: some View {
        let selected = selection.contains(id)
        Button {
            if selected { selection.remove(id) } else { selection.insert(id) }
        } label: {
            HStack(spacing: 10) {
                label()
                let symbol = skin.apple ? "circle" : "square"
                Image(systemName: selected ? "checkmark.\(symbol).fill" : symbol)
                    .font(.title2).foregroundStyle(selected ? (skin.apple ? MusicAppearance.tint : accent) : Color.secondary)
                    .frame(width: 32, height: 44)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("album-choice-\(id)")
    }
}

/// Keep the action reachable at the end of long albums, above the mini player.
struct AlbumSelectionBar: View {
    @Binding var selection: Set<Int64>
    let available: [Int64]
    let accent: Color
    var limit: Int? = nil
    let download: () -> Void
    @Environment(\.musicAppearance) private var skin
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tone = skin.apple ? MusicAppearance.tint : accent
        let allSelected = selection.count == available.count || available.count > (limit ?? Int.max)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button(L10n.text(allSelected ? "Clear" : "Album select all")) {
                selection = allSelected ? [] : Set(available)
            }
            .padding(.horizontal, 8).frame(minHeight: 44).foregroundStyle(tone)
            .disabled(allSelected && selection.isEmpty)
            Button(action: download) {
                Text(L10n.count("Album download selected", selection.count))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(skin.apple ? Color.white : SpectrumStyle.ink(tone))
                    .background {
                        if skin.apple { RoundedRectangle(cornerRadius: skin.glass ? 23 : 11).fill(tone) }
                        else { SpectrumSlant(left: 0, right: 0.26).fill(tone) }
                    }
            }
            .accessibilityIdentifier("album-download-selected")
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.48 : 1)
        }
        .font(.subheadline.weight(skin.apple ? .semibold : .heavy))
        .textCase(skin.apple ? nil : .uppercase)
        .buttonStyle(.plain)
        .padding(8)
        .musicPanel(skin, radius: skin.glass ? 28 : 15)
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
