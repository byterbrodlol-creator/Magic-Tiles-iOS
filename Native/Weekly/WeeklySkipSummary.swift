import SwiftUI

struct WeeklySkipSummary: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let theme: WeeklyTheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(WeeklyPreference.motion) private var motion = true
    @State private var expanded = false
    @State private var order = 0

    private var animated: Bool { motion && !reduced }
    private var rows: [SpectrumSkip] {
        switch order {
        case 1: return week.mostSkipped
        case 2: return week.skips.sorted { $0.average == $1.average ? $0.id < $1.id : $0.average < $1.average }
        default: return week.skips
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(spacing: 10) {
                    metric("Weekly completion", week.count == 0 ? "—" : L10n.format("Weekly completion value", week.completion))
                    if week.skips.isEmpty {
                        Text(L10n.text("Weekly no skips")).foregroundStyle(theme.muted).font(.footnote)
                    } else {
                        metric("Weekly skips", WeeklyText.count(week.skips.reduce(0) { $0 + $1.count }))
                        metric("Weekly first skip", seconds(week.fastest))
                        metric("Weekly average skip", seconds(week.average))
                        WeeklyPlotSegments(labels: [L10n.text("Weekly fastest"), L10n.text("Weekly frequent"),
                                                    L10n.text("Weekly average")],
                                           selection: order, theme: theme, icons: false,
                                           landscape: false, motion: animated) { order = $0 }
                            .padding(.top, 5)
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { item in row(item) }
                        }
                    }
                }.padding(.vertical, 12)
            } label: {
                Text(L10n.text("Weekly skip summary")).font(theme.font(17, .bold, display: true))
                    .textCase(theme.apple ? nil : .uppercase)
                    .frame(minHeight: 48).accessibilityAddTraits(.isHeader)
            }.tint(accent)
        }
        .padding(.horizontal, theme.apple ? 15 : 0)
        .weeklyMaterial(theme, radius: theme.radius, fill: theme.apple ? theme.panel : .clear)
        .padding(.top, theme.apple ? 16 : 23)
        .transaction { if !animated { $0.disablesAnimations = true } }
    }

    private func seconds(_ time: Double) -> String { L10n.format("%.1f s", time) }

    private func metric(_ key: String, _ value: String) -> some View {
        HStack {
            Text(L10n.text(key)).foregroundStyle(theme.muted)
            Spacer()
            Text(verbatim: value).foregroundStyle(theme.ink).fontWeight(.bold).monospacedDigit()
        }.font(.subheadline).accessibilityElement(children: .combine)
    }

    private func row(_ item: SpectrumSkip) -> some View {
        HStack(spacing: 10) {
            WeeklyArt(id: item.trackID).frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: theme.apple ? 6 : 0))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.name).font(.subheadline.weight(.semibold))
                Text(verbatim: item.artist).font(.caption).foregroundStyle(theme.muted)
            }.lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: order == 1 ? "×" + WeeklyText.count(item.count) :
                seconds(order == 2 ? item.average : item.fastest))
                .font(.subheadline.bold()).monospacedDigit().foregroundStyle(accent)
        }
        .frame(minHeight: 55)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name + ", " + item.artist)
        .accessibilityValue(L10n.format("Weekly skip details", Int64(item.count), item.fastest, item.average))
    }
}
