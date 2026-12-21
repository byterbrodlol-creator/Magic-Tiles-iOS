import SwiftUI
import Photos
import UniformTypeIdentifiers

struct WeeklyStoryPreview: View {
    let card: WeeklyStoryCard
    let theme: WeeklyTheme
    let motion: Bool
    var presentShareSheet = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var document: StoryPNG?
    @State private var ready = false
    @State private var saving = false
    @State private var saved = false
    @State private var denied = false
    @State private var share = false
    @State private var download = false
    @State private var status = ""

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.height <= 510 && proxy.size.width >= 540
            let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
            layout {
                if !wide { header }
                if let document {
                    Image(uiImage: document.image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: theme.radius))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel([card.range, card.label, card.heading].joined(separator: " · "))
                        .contextMenu { saveButton; shareButton }
                } else if !ready {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(spacing: 10) {
                    if wide { header }
                    if ready {
                        Text(status).font(theme.font(proxy.size.width <= 360 ? 12 : 14))
                            .foregroundStyle(theme.muted).multilineTextAlignment(.center)
                            .frame(maxWidth: 345).accessibilityAddTraits(.isStaticText)
                        if document != nil {
                            shareButton
                            saveButton
                            Button { download = true } label: {
                                action("arrow.down.to.line", "story.download", primary: false)
                            }
                        } else {
                            Button { prepare() } label: {
                                action("arrow.clockwise", "story.retry", primary: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: wide ? proxy.size.width * 0.5 : .infinity)
            }
            .padding(.horizontal, proxy.size.width <= 360 ? 13 : 18)
            .padding(.top, 10).padding(.bottom, wide ? 12 : 17)
            .opacity(ready ? 1 : 0.7).offset(y: ready || !motion ? 0 : 16)
            .animation(motion ? WeeklyPlot.enter(0.23) : nil, value: ready)
        }
        .background {
            if theme.glass {
                LinearGradient(colors: [.storyRGB(0x272332), .storyRGB(0x0a0a13)],
                               startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            } else { theme.base.ignoresSafeArea() }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .buttonStyle(WeeklyPlotPress(motion: motion))
        .task { if !ready { prepare() } }
        .accessibilityAction(.escape) { dismiss() }
        .sheet(isPresented: $share) {
            if let document {
                StoryShareSheet(file: document.url) { success, failed in
                    share = false
                    if success { dismiss() }
                    else if failed { status = L10n.text("story.shareError") }
                }
            }
        }
        .fileExporter(isPresented: $download, document: document, contentType: .png,
                      defaultFilename: document?.url.lastPathComponent) { result in
            switch result {
            case .success: status = L10n.text("story.fileSaved")
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { status = L10n.text("story.fileError") }
            }
        }
    }

    private var header: some View {
        HStack {
            Text(L10n.text(ready && document == nil ? "story.exportError" : "story.saveTitle"))
                .font(theme.font(21, .heavy, display: true)).lineLimit(2).minimumScaleFactor(0.75)
            Spacer()
            Button { dismiss() } label: { StoryCircle(symbol: "xmark", theme: theme) }
                .keyboardShortcut(.cancelAction).accessibilityLabel(L10n.text("story.return"))
        }
    }

    private var shareButton: some View {
        Button { share = true } label: {
            action("square.and.arrow.up", "story.share", primary: true)
        }
    }

    private var saveButton: some View {
        Button {
            if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                openURL(settings)
            } else if let document {
                saving = true
                Task { await save(document) }
            }
        } label: {
            action(saved ? "checkmark" : denied ? "gear" : "photo",
                   saved ? "story.saved" : denied ? "story.settings" : "story.photos", primary: false)
        }.disabled(saving || saved)
    }

    private func action(_ symbol: String, _ key: String, primary: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 17))
            Text(L10n.text(key)).font(theme.font(14, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: 355, minHeight: 48)
        .storyAction(theme, tone: card.tone, primary: primary, onScene: false)
    }

    private func prepare() {
        ready = false
        let image = WeeklyStoryExport.render(card: card, theme: theme)
        let range = card.range.components(separatedBy: .whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isEmpty }.joined(separator: "_")
        let name = "Spectrum_\(range)_" + String(format: "%02d.png", card.index + 1)
        Task {
            do {
                let file = try await StoryPNG.write(image, name: name)
                guard !Task.isCancelled else { return }
                document = file
                status = L10n.text("story.saveNote")
                share = presentShareSheet
            } catch {
                status = L10n.text("story.renderError")
            }
            ready = true
        }
    }

    private func save(_ document: StoryPNG) async {
        defer { saving = false }
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else {
            denied = access == .denied
            status = L10n.text(denied ? "story.denied" : "story.restricted")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = document.url.lastPathComponent
                options.uniformTypeIdentifier = UTType.png.identifier
                request.addResource(with: .photo, data: document.bytes, options: options)
            }
            saved = true
            status = L10n.text("story.saved")
        } catch { status = L10n.text("story.saveError") }
    }
}

private struct StoryShareSheet: UIViewControllerRepresentable {
    let file: URL
    let completion: (Bool, Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let picker = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        picker.completionWithItemsHandler = { _, completed, _, error in
            DispatchQueue.main.async { completion(completed, error != nil) }
        }
        return picker
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class StoryPNG: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let bytes: Data
    let url: URL
    let image: UIImage

    static func write(_ image: UIImage, name: String) async throws -> StoryPNG {
        try await Task.detached(priority: .userInitiated) {
            guard image.cgImage?.width == 1080, image.cgImage?.height == 1920,
                  let bytes = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
            return try StoryPNG(bytes: bytes, image: image, name: name)
        }.value
    }

    init(bytes: Data, image: UIImage, name: String) throws {
        self.bytes = bytes
        self.image = image
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do { try bytes.write(to: url, options: .atomic) }
        catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    convenience init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents, let image = UIImage(data: bytes)
        else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(bytes: bytes, image: image, name: "Spectrum.png")
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct StoryCutCorner: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 10))
        path.addLine(to: CGPoint(x: rect.maxX - 10, y: rect.maxY))
        path.addLine(to: CGPoint(x: 0, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension View {
    @ViewBuilder func storyAction(_ theme: WeeklyTheme, tone: Color, primary: Bool, onScene: Bool) -> some View {
        if theme == .spectrum {
            self.foregroundStyle(primary ? Color.storyRGB(0x111310) : .white)
                .background(primary ? tone : .white.opacity(0.1))
                .clipShape(StoryCutCorner())
        } else if onScene {
            self.foregroundStyle(.white)
                .weeklyMaterial(theme, radius: 22, fill: .white.opacity(0.1), interactive: true)
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
        } else {
            let accent = theme.glass ? theme.accent : Color.storyRGB(0xda1844)
            self.foregroundStyle(theme.glass && primary ? Color.storyRGB(0x111310) : .white)
                .background(primary ? accent : .white.opacity(0.1), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(theme.glass ? 0.25 : 0), lineWidth: 1))
        }
    }
}
