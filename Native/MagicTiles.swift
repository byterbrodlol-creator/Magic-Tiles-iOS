import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Combine

struct Note: Identifiable {
    let id: Int
    let time: Double
    let lane: Int
}

final class Game: ObservableObject {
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
    private var player: AVAudioPlayer?
    private var startAt = Date()
    private var preRoll = true
    private var pauseAt = Date()
    private var file: URL?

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
                        p.prepareToPlay()
                        if let old = self.file { try? FileManager.default.removeItem(at: old) }
                        self.file = dst; self.player = p
                        self.duration = p.duration
                        self.notes = chart
                        self.title = url.deletingPathExtension().lastPathComponent
                        self.status = "\(chart.count) tiles · ready"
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
        let f = try AVAudioFile(forReading: url)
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
        let length = Double(f.length)/rate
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

    func start() {
        guard player != nil, !notes.isEmpty else { return }
        player?.stop(); player?.currentTime = 0
        removed = []; score = 0; combo = 0; misses = 0; feedback = ""; clock = -2
        preRoll = true; startAt = Date().addingTimeInterval(2)
        finished = false; paused = false; playing = true
    }
    func stop() { player?.stop(); playing = false; paused = false; finished = false }
    func togglePause() {
        guard playing else { return }
        if paused {
            if preRoll { startAt = startAt.addingTimeInterval(Date().timeIntervalSince(pauseAt)) }
            else { player?.play() }
            paused = false
        } else {
            pauseAt = Date(); player?.pause(); paused = true
        }
    }
    func tick() {
        guard playing, !paused, let p = player else { return }
        if preRoll {
            clock = Date().timeIntervalSince(startAt)
            if clock >= 0 { p.currentTime = 0; p.play(); preRoll = false; clock = 0 }
        } else {
            clock = p.currentTime
            if !p.isPlaying { finish(); return }
        }
        for note in notes where note.time < clock-0.19 && !removed.contains(note.id) {
            removed.insert(note.id); combo = 0; misses += 1; feedback = "MISS"
        }
    }
    func finish() {
        player?.stop(); playing = false; paused = false; finished = true
        best = max(best, score)
    }
    func hit(_ lane: Int) {
        guard playing, !paused else { return }
        let candidates = notes.filter { $0.lane == lane && !removed.contains($0.id) && abs($0.time-clock) < 0.24 }
        guard let note = candidates.min(by: { abs($0.time-clock) < abs($1.time-clock) }) else {
            combo = 0; feedback = "MISS"; misses += 1; return
        }
        removed.insert(note.id)
        let d = abs(note.time-clock)
        combo += 1
        let points = d < 0.065 ? 100 : d < 0.13 ? 75 : 50
        score += points + min(combo, 50)
        feedback = points == 100 ? "PERFECT" : points == 75 ? "GREAT" : "GOOD"
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }
}

struct ContentView: View {
    @StateObject private var game = Game()
    @State private var importing = false
    @Environment(\.scenePhase) private var phase
    let timer = Timer.publish(every: 1.0/60, on: .main, in: .common).autoconnect()
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red:0.11,green:0.07,blue:0.27), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if game.playing { playScreen } else { menu }
        }
        .preferredColorScheme(.dark)
        .onReceive(timer) { _ in game.tick() }
        .onChange(of: phase) { value in if value != .active && game.playing && !game.paused { game.togglePause() } }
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
        VStack(spacing: 10) {
            HStack {
                Button { game.togglePause() } label: { Image(systemName: game.paused ? "play.fill" : "pause.fill").font(.title2).frame(width: 48,height: 48) }
                Spacer()
                VStack { Text("\(game.score)").font(.system(size: 35,weight: .black,design: .rounded)); Text("\(game.combo) COMBO").font(.caption.bold()).foregroundStyle(.cyan) }
                Spacer()
                Button { game.stop() } label: { Image(systemName: "xmark").font(.title2).frame(width: 48,height: 48) }
            }.padding(.horizontal)
            ProgressView(value: max(0,min(game.clock,game.duration)), total: max(0.01,game.duration)).tint(.cyan).padding(.horizontal)
            GeometryReader { geo in
                let w = geo.size.width/4
                let h = geo.size.height
                let hitY = h*0.81
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 1) {
                        ForEach(0..<4) { i in Rectangle().fill(i % 2 == 0 ? Color.white.opacity(0.11) : Color.white.opacity(0.07)) }
                    }
                    Rectangle().fill(.cyan.opacity(0.18)).frame(height: 76).position(x:geo.size.width/2,y:hitY)
                    Rectangle().fill(.cyan).frame(height: 2).position(x:geo.size.width/2,y:hitY).shadow(color:.cyan,radius:8)
                    ForEach(game.notes.filter { !game.removed.contains($0.id) && $0.time-game.clock < 2.4 && $0.time-game.clock > -0.3 }) { note in
                        let y = hitY - CGFloat((note.time-game.clock)/1.8)*hitY
                        RoundedRectangle(cornerRadius: 8)
                            .fill(LinearGradient(colors:[Color(red:0.12,green:0.14,blue:0.30),.black],startPoint:.top,endPoint:.bottom))
                            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.cyan.opacity(0.9),lineWidth:1))
                            .overlay(alignment:.bottom) { Capsule().fill(.cyan).frame(height:4).padding(8) }
                            .frame(width:max(1,w-5),height:max(45,h*0.14))
                            .position(x:w*(CGFloat(note.lane)+0.5),y:y)
                    }
                    HStack(spacing:0) {
                        ForEach(0..<4) { lane in
                            Color.clear.contentShape(Rectangle()).modifier(LaneTouch { game.hit(lane) })
                        }
                    }
                    VStack { Text(game.clock < 0 ? "READY" : game.feedback).font(.system(size: 24,weight:.black,design:.rounded)).foregroundStyle(.cyan).shadow(radius:8); Spacer() }.frame(maxWidth:.infinity).padding(.top,30).allowsHitTesting(false)
                    if game.paused {
                        Color.black.opacity(0.72)
                        VStack(spacing:20) {
                            Text("PAUSED").font(.largeTitle.bold())
                            Button("Resume") { game.togglePause() }.buttonStyle(.borderedProminent)
                            Button("Restart") { game.start() }.buttonStyle(.bordered)
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }.clipped()
            }.padding(.horizontal,4)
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
