import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Combine

struct HitEffect {
    let lane: Int
    let noteTime: Double
    let time: Double
    let perfect: Bool
}

final class Game: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var title = "Choose your song"
    @Published var status = "MP3, WAV, M4A"
    @Published var loading = false
    @Published var playing = false
    @Published var paused = false
    @Published var finished = false
    @Published var clock = -2.0
    @Published var score = 0
    @Published var combo = 0
    @Published var best = 0
    @Published var misses = 0
    @Published var feedback = ""
    @Published var notes: [Note] = []
    @Published var removed = Set<Int>()
    @Published var duration = 0.0
    @Published var hitEffect: HitEffect?
    private var player: AVAudioPlayer?
    private var startAt = Date()
    private var preRoll = true
    private var pauseAt = Date()
    private var file: URL?
    private var reachedEnd = false
    private var nextMissIndex = 0

    func load(_ url: URL) {
        stop()
        loading = true
        status = "Importing and analyzing audio…"
        let access = url.startAccessingSecurityScopedResource()
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        do {
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
                do { try FileManager.default.copyItem(at: readableURL, to: dst) }
                catch { copyError = error }
            }
            if let error = coordinationError { throw error }
            if let error = copyError { throw error }
        } catch {
            if access { url.stopAccessingSecurityScopedResource() }
            loading = false; status = error.localizedDescription; return
        }
        if access { url.stopAccessingSecurityScopedResource() }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let chart = try Self.analyze(dst)
                DispatchQueue.main.async {
                    do {
                        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                        try AVAudioSession.sharedInstance().setActive(true)
                        let p = try AVAudioPlayer(contentsOf: dst)
                        p.delegate = self
                        p.numberOfLoops = 0
                        p.prepareToPlay()
                        if let old = self.file { try? FileManager.default.removeItem(at: old) }
                        self.file = dst; self.player = p
                        self.duration = p.duration
                        self.notes = TileRules.chart(chart, duration: p.duration)
                        self.title = url.deletingPathExtension().lastPathComponent
                        self.status = "\(Int(p.duration)/60):\(String(format: "%02d", Int(p.duration)%60)) · \(self.notes.count) tiles"
                        self.loading = false
                    } catch {
                        try? FileManager.default.removeItem(at: dst)
                        self.status = "Audio import failed: " + error.localizedDescription; self.loading = false
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: dst)
                DispatchQueue.main.async { self.status = error.localizedDescription; self.loading = false }
            }
        }
    }

    static func analyze(_ url: URL) throws -> [Note] {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = f.processingFormat.sampleRate
        let size = AVAudioFrameCount(max(1, Int(rate * 0.02)))
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: size) else { throw CocoaError(.fileReadCorruptFile) }
        var envelope: [Double] = []
        while f.framePosition < f.length {
            try f.read(into: b, frameCount: size)
            let count = Int(b.frameLength)
            guard count > 0 else { break }
            guard let channels = b.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
            var sum = 0.0
            let channelCount = Int(b.format.channelCount)
            for c in 0..<channelCount {
                for i in stride(from: 0, to: count, by: 4) {
                    let x = Double(channels[c][i]); sum += x*x
                }
            }
            envelope.append(sqrt(sum / Double(max(1, ((count + 3)/4)*channelCount))))
        }
        let dt = Double(size)/rate
        let n = envelope.count
        var peaks: [Double] = []
        var previous = -10.0
        if n > 3 {
            var flux = Array(repeating: 0.0, count: n)
            for i in 1..<n { flux[i] = max(0, envelope[i]-envelope[i-1]) }
            for i in 1..<(n-1) {
                let lo = max(0, i-22), hi = min(n-1, i+22)
                let mean = flux[lo...hi].reduce(0,+)/Double(hi-lo+1)
                let t = Double(i)*dt
                if t >= 0.25 && t-previous >= 0.20 && flux[i] > max(0.004, mean*2.15) && flux[i] >= flux[i-1] && flux[i] >= flux[i+1] {
                    peaks.append(t); previous = t
                }
            }
        }
        let length = Double(envelope.count)*dt
        if peaks.count < max(2, Int(length/4)) {
            peaks = stride(from: 0.4, to: max(0.4, length-0.1), by: 0.55).map { $0 }
        }
        var last = -1
        return peaks.enumerated().map { i, t in
            var lane = (i * 3 + i / 3 + 1) % 4
            if lane == last { lane = (lane + 1) % 4 }
            last = lane
            return Note(id: i, time: t, lane: lane)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.player === player, self.playing else { return }
            if flag {
                self.reachedEnd = true
                self.clock = self.duration
                self.finish()
            } else {
                self.paused = true
                self.feedback = "Playback interrupted"
            }
        }
    }

    func start() {
        guard player != nil, !notes.isEmpty else { return }
        player?.stop(); player?.currentTime = 0
        removed = []; score = 0; combo = 0; misses = 0; feedback = ""; clock = -2
        reachedEnd = false; nextMissIndex = 0; hitEffect = nil
        preRoll = true; startAt = Date().addingTimeInterval(2)
        finished = false; paused = false; playing = true
    }
    func stop() { player?.stop(); playing = false; paused = false; finished = false }
    func togglePause() {
        guard playing else { return }
        if paused {
            if preRoll { startAt = startAt.addingTimeInterval(Date().timeIntervalSince(pauseAt)) }
            else {
                try? AVAudioSession.sharedInstance().setActive(true)
                guard player?.play() == true else { feedback = "Tap to resume audio"; return }
            }
            paused = false
        } else {
            pauseAt = Date(); player?.pause(); paused = true
        }
    }
    func tick() {
        guard playing, !paused, let p = player else { return }
        if preRoll {
            clock = Date().timeIntervalSince(startAt)
            if clock >= 0 {
                p.currentTime = 0
                preRoll = false
                clock = 0
                if !p.play() { paused = true; feedback = "Tap to resume audio" }
            }
        } else {
            if reachedEnd { return }
            // isPlaying can also be false after an interruption. Only the
            // successful completion delegate ends the song.
            if !p.isPlaying {
                if clock < duration - 0.3 {
                    paused = true
                    feedback = "Tap to resume audio"
                }
                return
            }
            clock = p.currentTime
        }
        while nextMissIndex < notes.count && notes[nextMissIndex].time < clock - 0.30 {
            let note = notes[nextMissIndex]
            nextMissIndex += 1
            if !removed.contains(note.id) {
                removed.insert(note.id)
                combo = 0; misses += 1; feedback = "MISS"
            }
        }
    }
    func finish() {
        misses += notes.filter { !removed.contains($0.id) }.count
        removed = Set(notes.map { $0.id })
        player?.stop(); playing = false; paused = false; finished = true
        best = max(best, score)
    }
    func hit(_ lane: Int) {
        guard playing, !paused else { return }
        let candidates = notes.filter { $0.lane == lane && !removed.contains($0.id) && $0.time-clock < 0.42 && $0.time-clock > -0.30 }
        guard let note = candidates.min(by: { abs($0.time-clock) < abs($1.time-clock) }) else {
            combo = 0; feedback = "MISS"; misses += 1; return
        }
        removed.insert(note.id)
        let d = abs(note.time-clock)
        combo += 1
        let points = d < 0.065 ? 100 : d < 0.13 ? 75 : 50
        score += points + min(combo, 50)
        feedback = points == 100 ? "PERFECT" : points == 75 ? "GREAT" : "GOOD"
        hitEffect = HitEffect(lane: lane, noteTime: note.time, time: clock, perfect: points == 100)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }
}

struct ContentView: View {
    @StateObject private var game = Game()
    @State private var importing = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var phase
    let timer = Timer.publish(every: 1.0/60, on: .main, in: .common).autoconnect()
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red:0.11,green:0.07,blue:0.27), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if game.playing { playScreen } else { menu }
        }
        .preferredColorScheme(.dark)
        .onReceive(timer) { _ in game.tick() }
        .onChange(of: phase) { value in if value == .background && game.playing && !game.paused { game.togglePause() } }
        .sheet(isPresented: $importing) {
            SongDocumentPicker(onPick: { url in
                game.load(url)
                importing = false
            }, onCancel: { importing = false })
                .ignoresSafeArea()
        }
    }
    var menu: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "pianokeys").font(.system(size: 64, weight: .light)).foregroundStyle(.cyan)
            Text("MAGIC\nTILES").font(.system(size: 62, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineSpacing(-7)
            Text("YOUR MUSIC. YOUR RHYTHM.").font(.system(size: 11, weight: .bold)).tracking(3).foregroundStyle(.cyan)
            Spacer()
            if game.finished {
                VStack(spacing: 8) {
                    Text("SONG COMPLETE").font(.headline).foregroundStyle(.cyan)
                    Text("\(game.score)").font(.system(size: 48, weight: .black, design: .rounded))
                    Text("Misses: \(game.misses) · Best: \(game.best)").font(.subheadline)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Label(game.title, systemImage: "music.note").font(.headline).lineLimit(2)
                if game.loading { ProgressView() }
                Text(game.status).font(.caption).foregroundStyle(.secondary)
                Button { importing = true } label: { Label("Choose audio file", systemImage: "folder").frame(maxWidth: .infinity).padding(15) }
                    .buttonStyle(.bordered).tint(.cyan).disabled(game.loading)
                Button { game.start() } label: { Text("PLAY").font(.headline).frame(maxWidth: .infinity).padding(15) }
                    .buttonStyle(.borderedProminent).tint(.cyan).foregroundStyle(.black).disabled(game.notes.isEmpty || game.loading)
            }.padding(20).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
            Text("Audio stays on your device").font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 18)
        }.padding(24)
    }
    var playScreen: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let h = geo.size.height
            let w = width / 4
            ZStack(alignment: .topLeading) {
                TileBackdrop().frame(width: width, height: h).clipped()
                TileBoard(notes: game.notes, removed: game.removed, clock: game.clock,
                          effect: game.hitEffect, scale: displayScale)
                    .frame(width: width, height: h)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(0..<4) { lane in
                        TouchLane { game.hit(lane) }
                            .frame(width: w, height: h)
                    }
                }.frame(width: width, height: h)
                if let effect = game.hitEffect {
                    let age = game.clock - effect.time
                    if age >= 0 && age < 0.55 {
                        Text(game.feedback)
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .tracking(1)
                            .foregroundStyle(.white)
                            .shadow(color: .cyan, radius: 5)
                            .shadow(color: .purple.opacity(0.7), radius: 10)
                            .opacity(max(0, 1 - age / 0.55))
                            .position(x: width / 2, y: h * 0.30 - CGFloat(age) * 35)
                            .allowsHitTesting(false)
                    }
                }
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 12) {
                        Button { game.togglePause() } label: {
                            Image(systemName: "pause.fill").font(.system(size: 16, weight: .bold))
                                .frame(width: 36, height: 36)
                                .background(.black.opacity(0.16), in: Circle())
                        }
                        Spacer()
                        Button { game.stop() } label: {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .bold))
                                .frame(width: 36, height: 36)
                                .background(.black.opacity(0.16), in: Circle())
                        }
                    }.foregroundStyle(.white)
                    starTrack
                    HStack(spacing: 7) {
                        Image(systemName: "music.note").foregroundStyle(Color(red: 0.93, green: 0.56, blue: 0.15))
                        Text("\(game.score)")
                            .font(.system(size: 23, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0.21, green: 0.02, blue: 0.47))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.white.opacity(0.94), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.65), lineWidth: 2))
                    .shadow(color: .indigo.opacity(0.18), radius: 8, y: 3)
                    .allowsHitTesting(false)
                }
                .padding(.horizontal, 22)
                .padding(.top, max(44, geo.safeAreaInsets.top + 10))
                if game.clock < 0 {
                    Text("READY")
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .blue, radius: 8)
                        .position(x: geo.size.width/2, y: h*0.52)
                        .allowsHitTesting(false)
                }
                if game.paused {
                    Color.black.opacity(0.65)
                    VStack(spacing: 20) {
                        Text("PAUSED").font(.largeTitle.bold())
                        if !game.feedback.isEmpty {
                            Text(game.feedback).font(.caption)
                        }
                        Button("Resume") { game.togglePause() }.buttonStyle(.borderedProminent)
                        Button("Restart") { game.start() }.buttonStyle(.bordered)
                        Button("Quit") { game.stop() }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(width: width, height: h, alignment: .topLeading).clipped()
        }.ignoresSafeArea().statusBarHidden(true)
    }

    var starTrack: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = min(1.0, max(0.0, game.clock / max(0.01, game.duration)))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.48)).frame(height: 5)
                Capsule().fill(Color(red: 1, green: 0.91, blue: 0.39))
                    .frame(width: max(0, width * CGFloat(progress)), height: 5)
                ForEach(0..<6) { i in
                    let fraction = Double(i+1)/6.0
                    Image(systemName: i < 3 ? "star.fill" : "crown.fill")
                        .font(.system(size: 27, weight: .heavy))
                        .foregroundStyle(progress >= fraction ? Color.yellow : Color.white)
                        .shadow(color: .white.opacity(0.75), radius: 4)
                        .position(x: 8 + (width-18)*CGFloat(fraction), y: 17)
                }
                Circle().fill(.white).frame(width: 12, height: 12)
                    .shadow(color: .yellow, radius: 8)
                    .position(x: 5 + (width-10)*CGFloat(progress), y: 17)
            }
        }.frame(height: 34).allowsHitTesting(false)
    }
}

struct TileBoard: View {
    let notes: [Note]
    let removed: Set<Int>
    let clock: Double
    let effect: HitEffect?
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            let h = size.height
            let speed = h * CGFloat(TileRules.scrollSpeed)
            let height = h * CGFloat(TileRules.tileHeight)
            let hitY = h * CGFloat(TileRules.hitY)
            let px = 1 / max(1, scale)
            func edge(_ lane: Int) -> CGFloat {
                (size.width * CGFloat(lane) / 4 * max(1, scale)).rounded() / max(1, scale)
            }
            func tile(_ lane: Int, _ y: CGFloat) -> CGRect {
                CGRect(x: edge(lane) + px, y: y-height/2,
                       width: max(1, edge(lane+1)-edge(lane)-2*px), height: height)
            }
            for note in notes where !removed.contains(note.id) {
                let y = hitY - CGFloat(note.time-clock)*speed
                if y+height/2 < 0 || y-height/2 > h { continue }
                let rect = tile(note.lane, y)
                context.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [Color(red: 0.035, green: 0.045, blue: 0.065), .black, .black]),
                    startPoint: CGPoint(x: rect.midX, y: rect.minY),
                    endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            }
            if let fx = effect {
                let age = clock - fx.time
                if age >= 0 && age < 0.48 {
                    let fade = max(0, 1-age/0.48)
                    let y = hitY - CGFloat(fx.noteTime-fx.time)*speed
                    let rect = tile(fx.lane, y)
                    let tint = fx.perfect ? Color(red: 1, green: 0.92, blue: 0.56) : Color.cyan
                    let column = CGRect(x: edge(fx.lane), y: 0, width: edge(fx.lane+1)-edge(fx.lane), height: h)
                    context.fill(Path(column), with: .linearGradient(
                        Gradient(colors: [.clear, tint.opacity(fade*0.17), .clear]),
                        startPoint: CGPoint(x: column.midX,y:0),
                        endPoint: CGPoint(x: column.midX,y:h)))
                    context.fill(Path(rect), with: .color(tint.opacity(fade*0.45)))
                    context.stroke(Path(rect), with: .color(.white.opacity(fade*0.9)), lineWidth: 1.5)
                    for i in 0..<18 {
                        let angle = Double(i)*2.399963
                        let distance = CGFloat(age) * CGFloat(90 + (i%5)*24)
                        let x = rect.midX + CGFloat(cos(angle))*distance
                        let yy = y + CGFloat(sin(angle))*distance
                        let radius = CGFloat(1.5 + Double(i%4)*0.7) * CGFloat(fade)
                        let dot = CGRect(x:x-radius,y:yy-radius,width:radius*2,height:radius*2)
                        context.fill(Path(ellipseIn: dot), with: .color((i%3 == 0 ? tint : Color.white).opacity(fade)))
                    }
                }
            }
            // Separators are drawn last, uninterrupted by any tile.
            for lane in 1..<4 {
                context.fill(Path(CGRect(x: edge(lane)-px/2, y: 0, width: px, height: h)),
                             with: .color(.white.opacity(0.65)))
            }
        }
    }
}

struct TileBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(colors: [
                    Color(red: 0.30, green: 0.64, blue: 0.94),
                    Color(red: 0.37, green: 0.80, blue: 0.96),
                    Color(red: 0.43, green: 0.43, blue: 0.98),
                    Color(red: 0.71, green: 0.28, blue: 0.97)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(red: 0.65, green: 1, blue: 1).opacity(0.65), .clear],
                               center: .init(x: 0.38, y: 0.48), startRadius: 0, endRadius: w*0.9)
                LinearGradient(colors: [Color.purple.opacity(0.28), .clear, Color.blue.opacity(0.12)],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
                ForEach(0..<5) { i in
                    Rectangle().fill(.white.opacity(i % 2 == 0 ? 0.045 : 0.025))
                        .frame(width: w * 0.35, height: h * 1.5)
                        .rotationEffect(.degrees(-34))
                        .position(x: w * (CGFloat(i) * 0.55 - 0.5), y: h * 0.52)
                }
                ForEach(0..<3) { i in
                    Rectangle().strokeBorder(.white.opacity(0.10), lineWidth: 9)
                        .frame(width: w * 0.40, height: w * 0.40)
                        .rotationEffect(.degrees(-34))
                        .position(x: w*(0.68 + CGFloat(i)*0.12), y: h*(0.38 + CGFloat(i)*0.17))
                }
            }
        }.allowsHitTesting(false)
    }
}

struct TouchLane: UIViewRepresentable {
    let onTouch: () -> Void
    func makeUIView(context: Context) -> LaneView {
        let view = LaneView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.onTouch = onTouch
        return view
    }
    func updateUIView(_ uiView: LaneView, context: Context) {
        uiView.onTouch = onTouch
    }
    final class LaneView: UIView {
        var onTouch: (() -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for _ in touches { onTouch?() }
        }
    }
}

struct SongDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Accept files with missing or incorrect audio type metadata, too.
        // AVFoundation validates the actual content after selection.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: SongDocumentPicker
        init(_ parent: SongDocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { parent.onCancel(); return }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct LaneTouch: ViewModifier {
    let action: () -> Void
    @GestureState private var touching = false
    func body(content: Content) -> some View {
        content.gesture(DragGesture(minimumDistance: 0).updating($touching) { _, state, _ in state = true })
            .onChange(of: touching) { value in if value { action() } }
    }
}

@main struct MagicTilesApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
