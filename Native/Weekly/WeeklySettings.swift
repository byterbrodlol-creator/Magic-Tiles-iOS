import SwiftUI
import UniformTypeIdentifiers

struct WeeklySettings: View {
    let theme: WeeklyTheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var vertical
    @AppStorage(WeeklyPreference.compare) private var compare = true
    @AppStorage(WeeklyPreference.hours) private var hours = false
    @AppStorage(WeeklyPreference.motion) private var motion = true
    @State private var document: WeeklyBackupFile?
    @State private var exporting = false
    @State private var importing = false
    @State private var source: URL?
    @State private var choosing = false
    @State private var replacing = false
    @State private var busy = false
    @State private var status = ""
    private var compact: Bool { vertical == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Weekly music statistics")
            rows {
                preference(.bars, "Weekly compare weeks", $compare)
                separator
                preference(.clock, "Weekly time in hours", $hours)
                separator
                preference(.spark, reduced ? "Weekly system animations off" : "Weekly animations",
                           reduced ? .constant(false) : $motion)
                    .disabled(reduced).opacity(reduced ? 0.6 : 1)
            }
            heading("Weekly history backup")
            rows {
                action("Weekly export ZIP", symbol: "square.and.arrow.up", perform: export)
                separator
                action("Weekly import ZIP", symbol: "square.and.arrow.down") {
                    status = ""
                    importing = true
                }
            }.disabled(busy)
            HStack(alignment: .top) {
                if busy { ProgressView().tint(theme.accent) }
                Text(L10n.text(status.isEmpty ? "Weekly history explanation" : status))
                    .font(.footnote).foregroundStyle(status.isEmpty ? theme.muted : theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 12).padding(.horizontal, theme.apple ? 14 : 0)
        }
        .foregroundStyle(theme.ink)
        .fileExporter(isPresented: $exporting, document: document, contentType: .zip,
                      defaultFilename: "SpectrumStatistics-Backup") { result in
            switch result {
            case .success: message("Weekly backup saved")
            case .failure: message("Weekly backup failed")
            }
        }
        .onChange(of: exporting) { showing in if !showing { document = nil } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): source = url; choosing = true
            case .failure: message("Weekly import failed")
            }
        }
        .confirmationDialog(L10n.text("Weekly import method"), isPresented: $choosing, titleVisibility: .visible) {
            Button(L10n.text("Cloud merge")) { restore(replace: false) }
            Button(L10n.text("Cloud replace"), role: .destructive) { replacing = true }
            Button(L10n.text("Cancel"), role: .cancel) { source = nil }
        } message: { Text(L10n.text("Weekly merge explanation")) }
        .alert(L10n.text("Weekly replace question"), isPresented: $replacing) {
            Button(L10n.text("Cancel"), role: .cancel) { source = nil }
            Button(L10n.text("Cloud replace"), role: .destructive) { restore(replace: true) }
        } message: { Text(L10n.text("Weekly replace warning")) }
    }

    private func heading(_ key: String) -> some View {
        Text(L10n.text(key))
            .font(theme.font(theme.glass ? 17 : theme.apple ? 12 : 11,
                             theme.glass ? .semibold : theme.apple ? .medium : .bold))
            .tracking(theme.glass ? -0.25 : theme.apple ? 0.28 : 1.6)
            .foregroundStyle(theme.glass ? theme.ink : theme.muted)
            .textCase(theme.glass ? nil : .uppercase)
            .padding(.leading, theme.apple ? 14 : 0)
            .padding(.top, compact ? 12 : theme.glass ? 24 : theme.apple ? 30 : 26)
            .padding(.bottom, compact ? 7 : 10).accessibilityAddTraits(.isHeader)
    }

    private func rows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: theme.apple ? 0 : compact ? 5 : 10, content: content)
            .weeklyMaterial(theme, radius: theme.radius, fill: theme.apple ? theme.panel : .clear)
    }

    @ViewBuilder private var separator: some View {
        if theme.apple { Rectangle().fill(theme.line).frame(height: 1).padding(.leading, 56) }
    }

    private func preference(_ icon: WeeklyPreferenceGlyph.Kind, _ key: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            HStack(spacing: compact ? 8 : 13) {
                if !theme.apple { Rectangle().fill(.white).frame(width: 2, height: 31) }
                WeeklyPreferenceGlyph(kind: icon, glass: theme.glass)
                    .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: theme.apple ? .round : .square,
                                               lineJoin: theme.apple ? .round : .miter))
                    .frame(width: theme.apple ? 19 : 22, height: theme.apple ? 19 : 22)
                    .frame(width: theme.apple ? 29 : 22, height: theme.apple ? 29 : 22)
                    .background(theme.apple ? WeeklyPlot.color(icon.rawValue) : .clear,
                                in: RoundedRectangle(cornerRadius: theme.glass ? 10 : 7))
                    .accessibilityHidden(true)
                Text(L10n.text(key)).tracking(-0.24)
                    .font(theme.font(compact ? 14 : theme.apple ? 16 : 15, theme.apple ? .medium : .semibold))
            }
        }
        .toggleStyle(WeeklySwitch(theme: theme, motion: motion && !reduced))
        .padding(.horizontal, compact ? 10 : theme.glass ? 16 : theme.apple ? 14 : 13)
        .frame(minHeight: compact ? 44 : theme.glass ? 60 : theme.apple ? 57 : 56)
        .background(theme.apple ? .clear : theme.panel)
    }

    private func action(_ key: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 13) {
                SpectrumIcon(symbol: symbol, size: 20).frame(width: 29)
                Text(L10n.text(key)).font(.subheadline.weight(.semibold))
                Spacer()
            }.padding(.horizontal, 14).frame(minHeight: compact ? 44 : 56)
                .foregroundStyle(theme.accent).contentShape(Rectangle())
                .background(theme.apple ? .clear : theme.panel)
        }.buttonStyle(WeeklyPlotPress(motion: motion && !reduced))
    }

    private func message(_ key: String) {
        status = key
        UIAccessibility.post(notification: .announcement, argument: L10n.text(key))
    }

    private func export() {
        busy = true
        status = "Weekly preparing backup"
        Task { @MainActor in
            defer { busy = false }
            do {
                document = WeeklyBackupFile(url: try await SpectrumStatistics.shared.exportBackup())
                status = ""
                exporting = true
            } catch { message("Weekly backup failed") }
        }
    }

    private func restore(replace: Bool) {
        guard let source else { return }
        busy = true
        status = "Weekly checking backup"
        Task { @MainActor in
            let scoped = source.startAccessingSecurityScopedResource()
            defer {
                if scoped { source.stopAccessingSecurityScopedResource() }
                busy = false
                self.source = nil
            }
            do {
                try await SpectrumStatistics.shared.importBackup(source, replace: replace)
                message(replace ? "Weekly history replaced" : "Weekly history merged")
            } catch { message("Weekly import failed") }
        }
    }
}

private struct WeeklySwitch: ToggleStyle {
    let theme: WeeklyTheme
    let motion: Bool
    func makeBody(configuration: Configuration) -> some View {
        let apple = theme.apple, glass = theme.glass, on = configuration.isOn
        let track = apple ? (on ? 0x34c759 : 0x3a3a3c) : (on ? 0xffffff : 0x4b4d48)
        return Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: apple ? 24 : 2).fill(WeeklyPlot.color(track))
                    .frame(width: glass ? 54 : apple ? 50 : 44, height: glass ? 29 : apple ? 30 : 25)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: apple ? 20 : 1)
                            .fill(on && !apple ? WeeklyPlot.color(0x161916) : Color.white)
                            .frame(width: glass ? 32 : apple ? 26 : 19, height: glass ? 23 : apple ? 26 : 19)
                            .shadow(color: .black.opacity(apple ? 0.26 : 0), radius: 3, y: 2)
                            .padding(.leading, apple && !glass ? 2 : 3)
                            .offset(x: on ? (glass ? 16 : apple ? 20 : 19) : 0)
                    }.animation(motion ? WeeklyPlot.spring(0.31) : nil, value: on)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityValue(on ? L10n.text("On") : L10n.text("Off"))
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct WeeklyPreferenceGlyph: Shape {
    enum Kind: Int { case bars = 0xf13c5b, clock = 0x626169, spark = 0x9751db }
    let kind: Kind
    let glass: Bool
    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .bars where glass:
            path.addLines([CGPoint(x: 3, y: 17), CGPoint(x: 8, y: 10), CGPoint(x: 14, y: 14), CGPoint(x: 21, y: 4)])
            path.addLines([CGPoint(x: 3, y: 21), CGPoint(x: 21, y: 21)])
        case .bars:
            for n in 0..<3 {
                path.addRect(CGRect(x: 3 + n * 8, y: 9 - n * 3, width: 3, height: 10 + n * 3))
            }
        case .clock:
            path.addEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))
            path.addLines([CGPoint(x: 12, y: 6), CGPoint(x: 12, y: 12), CGPoint(x: 16, y: 14)])
        case .spark:
            path.move(to: CGPoint(x: 10, y: 3))
            path.addCurve(to: CGPoint(x: 19, y: 12.5), control1: CGPoint(x: 10, y: 9), control2: CGPoint(x: 13.5, y: 12.5))
            path.addCurve(to: CGPoint(x: 10, y: 22), control1: CGPoint(x: 13.5, y: 12.5), control2: CGPoint(x: 10, y: 16))
            path.addCurve(to: CGPoint(x: 1, y: 12.5), control1: CGPoint(x: 10, y: 16), control2: CGPoint(x: 6.5, y: 12.5))
            path.addCurve(to: CGPoint(x: 10, y: 3), control1: CGPoint(x: 6.5, y: 12.5), control2: CGPoint(x: 10, y: 9))
            path.addLines([CGPoint(x: 19, y: 1), CGPoint(x: 19, y: 7)])
            path.addLines([CGPoint(x: 16, y: 4), CGPoint(x: 22, y: 4)])
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

private final class WeeklyBackupFile: FileDocument, @unchecked Sendable {
    static let readableContentTypes: [UTType] = [.zip]
    private let url: URL

    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: [])
    }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}
