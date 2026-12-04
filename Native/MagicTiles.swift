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
    let y: Double
    let label: String
}
struct ActiveHold {
    let start: Double
    let end: Double
    let points: Int
    var y: Double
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
    @Published var successful = Set<Int>()
    @Published var waitingForStart = false
    @Published var perfectChain = 0
    @Published var duration = 0.0
    @Published var hitEffect: HitEffect?
    @Published var holds: [Int: ActiveHold] = [:]
    @Published var failed = false
    @Published var failedNote: Int?
    private var fingers: [ObjectIdentifier: Int] = [:]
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
                        p.enableRate = true
                        p.rate = 1.0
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
                // AVAudioPlayer delegate signals the actual end of the original file.
                self.reachedEnd = true
                self.clock = self.duration
                for id in Array(self.holds.keys) { self.completeHold(id) }
                if let missed = self.notes.first(where: { !self.successful.contains($0.id) }) {
                    self.fail(missed.id)
                } else { self.finish() }
            } else {
                self.paused = true
                self.feedback = "Playback interrupted"
            }
        }
    }

    func start() {
        guard player != nil, !notes.isEmpty else { return }
        player?.stop(); player?.currentTime = 0
        removed = []; successful = []; score = 0; combo = 0; perfectChain = 0; misses = 0; feedback = ""; clock = -1.3
        reachedEnd = false; nextMissIndex = 0; hitEffect = nil
        holds = [:]; fingers = [:]; failed = false; failedNote = nil
        preRoll = true; waitingForStart = true
        finished = false; paused = false; playing = true
    }
    func beginRound() {
        guard waitingForStart else { return }
        waitingForStart = false; startAt = Date().addingTimeInterval(1.3)
    }
    func stop() { player?.stop(); playing = false; paused = false; waitingForStart = false; finished = false; failed = false; holds = [:]; fingers = [:] }
    func togglePause() {
        guard playing, !failed else { return }
        if paused {
            if preRoll { startAt = startAt.addingTimeInterval(Date().timeIntervalSince(pauseAt)) }
            else {
                try? AVAudioSession.sharedInstance().setActive(true)
                guard player?.play() == true else { feedback = "Tap to resume audio"; return }
            }
            paused = false
        } else {
            pauseAt = Date(); player?.pause(); paused = true
            for id in Array(holds.keys) { completeHold(id, partial: true) }
            fingers = [:]
        }
    }
    func tick() {
        guard playing, !paused, !failed, !waitingForStart, let p = player else { return }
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
        for id in Array(holds.keys) {
            if let hold = holds[id], notes.indices.contains(id),
               clock >= hold.end || TileRules.top(notes[id],at:clock) >= hold.y {
                completeHold(id)
            }
        }
        // Missing a tile means it actually left the screen, not that it
        // passed an arbitrary timing line. Holding a long tile protects it.
        for note in notes {
            if !successful.contains(note.id) && holds[note.id] == nil && TileRules.expired(note,at:clock) {
                fail(note.id); return
            }
        }
    }

    func fail(_ id: Int?) {
        guard playing, !failed else { return }
        player?.pause()
        failed = true; failedNote = id; misses += 1
        combo = 0; perfectChain = 0; feedback = "MISS"
        holds = [:]; fingers = [:]; best = max(best,score)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    func finish() {
        player?.stop(); playing = false; paused = false; finished = true
        holds = [:]; fingers = [:]
        best = max(best, score)
    }

    func award(_ note: Note, points: Int, y: Double) {
        removed.insert(note.id); successful.insert(note.id)
        combo += 1
        score += points
        perfectChain = points >= 3 ? perfectChain + 1 : 0
        feedback = points >= 3 ? "PERFECT" : points == 2 ? "GREAT" : "COOL"
        hitEffect = HitEffect(lane:note.lane,noteTime:note.time,time:clock,perfect:points >= 3,y:y,label:feedback)
        UIImpactFeedbackGenerator(style:.light).impactOccurred()
    }

    func hit(_ lane: Int, at touchY: Double, finger: ObjectIdentifier) {
        guard playing, !paused, !failed, !waitingForStart else { return }
        // The touch and renderer use the same normalized rectangles.
        // There is no lower-screen-only timing gate.
        let visible = notes.filter {
            $0.lane == lane && TileRules.contains($0,at:clock,y:touchY)
        }
        guard let note = visible.first(where: { !successful.contains($0.id) && holds[$0.id] == nil }) else {
            if visible.isEmpty { fail(nil) }
            return
        }
        let distance = abs(clock-note.time)
        let points = distance < 0.11 ? 3 : distance < 0.26 ? 2 : 1
        if note.hold > 0 {
            let tailTime = clock + max(0.10,(touchY-TileRules.top(note,at:clock))/TileRules.speed)
            holds[note.id] = ActiveHold(start:clock,end:min(duration,tailTime),points:points,y:touchY)
            fingers[finger] = note.id
            feedback = "HOLD"
            hitEffect = HitEffect(lane:lane,noteTime:note.time,time:clock,perfect:true,y:touchY,label:"HOLD")
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
        } else {
            award(note,points:points,y:touchY)
        }
    }

    func move(_ finger: ObjectIdentifier, y: Double) {
        guard playing, !paused, !failed, let id = fingers[finger],
              var hold = holds[id] else { return }
        hold.y = min(1,max(0,y))
        holds[id] = hold
    }

    func completeHold(_ id: Int, partial: Bool = false) {
        guard let hold = holds.removeValue(forKey:id), notes.indices.contains(id) else { return }
        fingers = fingers.filter { $0.value != id }
        let fraction = partial ? min(1,max(0,(clock-hold.start)/max(0.01,hold.end-hold.start))) : 1
        let bonus = Int(Double(max(2,Int(notes[id].hold*4)))*fraction)
        award(notes[id],points:hold.points+bonus,y:hold.y)
        if partial {
            // The note remains a successful, translucent tile. No game-over
            // and no loss of the base points when the player releases early.
            hitEffect = nil
        }
    }

    func release(_ finger: ObjectIdentifier) {
        guard let id = fingers.removeValue(forKey:finger), let hold = holds[id] else { return }
        guard playing, !paused, !failed else { return }
        completeHold(id,partial:clock+0.075 < hold.end)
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
                TileBackdrop(progress: max(0, min(1, game.clock / max(0.01,game.duration))))
                    .frame(width: width, height: h).clipped()
                TileBoard(notes: game.waitingForStart ? [] : game.notes, removed: game.removed,
                          successful: game.successful, clock: game.clock, duration: game.duration,
                          holds: game.holds, failedNote: game.failedNote,
                          effect: game.hitEffect, scale: displayScale)
                    .frame(width: width, height: h)
                    .allowsHitTesting(false)
                TouchBoard(onDown: { lane,y,finger in game.hit(lane,at:y,finger:finger) },
                           onMove: { finger,y in game.move(finger,y:y) },
                           onUp: { finger in game.release(finger) })
                    .frame(width:width,height:h)
                VStack(spacing: 3) {
                    starTrack
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 4) {
                            Image(systemName: "music.note").foregroundStyle(.orange)
                            Text("0").foregroundStyle(.indigo)
                        }
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.white.opacity(0.94), in: Capsule())
                        VStack(spacing: 2) {
                            Text("\(game.score)")
                                .font(.system(size: 38, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                            if let effect = game.hitEffect {
                                let age = game.clock - effect.time
                                if age >= 0 && age < 0.7 {
                                    let color = effect.perfect ? Color(red: 1,green: 0.30,blue: 0.69) : Color(red: 0.07,green: 0.95,blue: 1)
                                    Text(effect.label)
                                        .font(.system(size: 27, weight: .black, design: .rounded))
                                        .foregroundStyle(color)
                                        .shadow(color: .white, radius: 1, x: 1, y: 1)
                                        .shadow(color: .white, radius: 1, x: -1, y: -1)
                                        .shadow(color: color.opacity(0.9), radius: 8)
                                        .opacity(min(1, max(0, (0.7-age)*4)))
                                    if game.perfectChain > 1 {
                                        Text("× \(game.perfectChain)")
                                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                                            .foregroundStyle(.white)
                                            .offset(x: 55)
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, h * 0.055)
                .allowsHitTesting(false)
                if game.waitingForStart {
                    VStack(spacing: 10) {
                        Text(game.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                        Button { game.beginRound() } label: {
                            Text("НАЧАТЬ")
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: w-1, height: h * CGFloat(TileRules.tileHeight))
                                .background(.black)
                        }.buttonStyle(.plain)
                    }
                    .position(x: width * 0.375, y: h * 0.66)
                }
                Button { game.togglePause() } label: {
                    Image(systemName:"pause.fill").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle())
                }.foregroundStyle(.white).position(x:30,y:h*0.025+9)
                Button { game.stop() } label: {
                    Image(systemName:"xmark").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle())
                }.foregroundStyle(.white).position(x:width-30,y:h*0.025+9)
                if game.failed {
                    Color.black.opacity(0.48)
                    VStack(spacing:16) {
                        Text("MISS").font(.system(size:48,weight:.black,design:.rounded)).foregroundStyle(.white)
                        Text("\(game.score)").font(.system(size:36,weight:.heavy,design:.rounded)).foregroundStyle(.yellow)
                        Text("BEST  \(game.best)").font(.headline).foregroundStyle(.white.opacity(0.8))
                        Button { game.start() } label: { Label("RETRY",systemImage:"arrow.clockwise").font(.headline).frame(width:180).padding(14).foregroundStyle(.black).background(.white,in:Capsule()) }.buttonStyle(.plain)
                        Button("QUIT") { game.stop() }.font(.subheadline.bold()).foregroundStyle(.white)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if game.paused {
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
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(progress >= fraction ? Color.yellow : Color.white)
                        .shadow(color: .white.opacity(0.75), radius: 4)
                        .position(x: 8 + (width-18)*CGFloat(fraction), y: 13)
                }
                Circle().fill(.white).frame(width: 12, height: 12)
                    .shadow(color: .yellow, radius: 8)
                    .position(x: 5 + (width-10)*CGFloat(progress), y: 13)
            }
        }.frame(height: 26).allowsHitTesting(false)
    }
}

struct TileBoard: View {
    let notes: [Note]
    let removed: Set<Int>
    let successful: Set<Int>
    let clock: Double
    let duration: Double
    let holds: [Int:ActiveHold]
    let failedNote: Int?
    let effect: HitEffect?
    let scale: CGFloat

    var body: some View {
        Canvas { context,size in
            let h = size.height
            let px = 1/max(1,scale)
            func edge(_ lane:Int)->CGFloat {
                (size.width*CGFloat(lane)/4*max(1,scale)).rounded()/max(1,scale)
            }
            func rect(_ note:Note)->CGRect {
                let top = h*CGFloat(TileRules.top(note,at:clock))
                let bottom = h*CGFloat(TileRules.bottom(note,at:clock))
                return CGRect(x:edge(note.lane),y:top,width:edge(note.lane+1)-edge(note.lane),height:bottom-top)
            }
            // Soft timing highlight, independent of input validation.
            let line = h*CGFloat(TileRules.hitY)
            let band = CGRect(x:0,y:line-8,width:size.width,height:16)
            context.fill(Path(band),with:.linearGradient(Gradient(colors:[.clear,.white.opacity(0.20),.clear]),startPoint:CGPoint(x:0,y:band.minY),endPoint:CGPoint(x:0,y:band.maxY)))
            for note in notes {
                let r = rect(note)
                if r.maxY < 0 || r.minY > h { continue }
                if failedNote == note.id {
                    context.fill(Path(r),with:.color(Color(red:0.93,green:0.10,blue:0.29)))
                    continue
                }
                let done = successful.contains(note.id)
                context.fill(Path(r),with:.color(done && note.hold > 0 ? Color.gray.opacity(0.50) : Color.black.opacity(done ? 0.22 : 1)))
                if note.hold > 0 {
                    let center = r.midX
                    let bottom = r.maxY - min(22,r.height*0.14)
                    let top = r.minY + 12
                    let track = CGRect(x:center-2,y:top,width:4,height:max(1,bottom-top))
                    let idle = done ? Color.white.opacity(0.30) : Color.white.opacity(0.88)
                    context.fill(Path(roundedRect:track,cornerRadius:2),with:.color(idle))
                    let ring = CGRect(x:center-15,y:bottom-15,width:30,height:30)
                    context.stroke(Path(ellipseIn:ring),with:.color(idle),lineWidth:2)
                    if let hold = holds[note.id] {
                        // Cyan ribbon has a rounded head under the real touch.
                        // Its trail extends to the bottom of the scrolling tile.
                        let fingerY = min(r.maxY,max(r.minY,h*CGFloat(hold.y)))
                        let width = r.width * 0.94
                        let radius = width/2
                        let fill = CGRect(x:r.midX-radius,y:fingerY-radius,width:width,
                                          height:max(radius*2,r.maxY-fingerY+radius))
                        var clipped = context
                        clipped.clip(to:Path(r))
                        clipped.fill(Path(roundedRect:fill,cornerRadius:radius),with:.linearGradient(
                            Gradient(colors:[Color(red:0.05,green:0.95,blue:1),Color(red:0.02,green:0.79,blue:0.98),Color(red:0.03,green:0.61,blue:0.96)]),
                            startPoint:CGPoint(x:r.midX,y:fill.minY),endPoint:CGPoint(x:r.midX,y:fill.maxY)))
                        let glowRadius = min(38,r.width*0.48)
                        let glow = CGRect(x:r.midX-glowRadius,y:fingerY-glowRadius,width:glowRadius*2,height:glowRadius*2)
                        clipped.fill(Path(ellipseIn:glow),with:.radialGradient(
                            Gradient(colors:[.white.opacity(0.94),.cyan.opacity(0.75),.clear]),
                            center:CGPoint(x:r.midX,y:fingerY),startRadius:0,endRadius:glowRadius))
                        let ring = CGRect(x:r.midX-10,y:fingerY-10,width:20,height:20)
                        clipped.stroke(Path(ellipseIn:ring),with:.color(.white.opacity(0.85)),lineWidth:1.5)

                    }
                }
            }
            if let fx = effect {
                let age = clock-fx.time
                if age >= 0 && age < 0.50 {
                    let t = age/0.50
                    let fade = pow(1-t,2)
                    let x = (edge(fx.lane)+edge(fx.lane+1))/2
                    let y = h*CGFloat(fx.y)
                    let tint = fx.perfect ? Color(red:1,green:0.78,blue:0.45) : Color(red:0.55,green:0.96,blue:1)
                    let radius = CGFloat(24+52*t)
                    let glow = CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)
                    context.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(fade),tint.opacity(fade*0.65),.clear]),center:CGPoint(x:x,y:y),startRadius:0,endRadius:radius))
                    let ringRadius = CGFloat(13+57*t)
                    let ring = CGRect(x:x-ringRadius,y:y-ringRadius,width:ringRadius*2,height:ringRadius*2)
                    context.stroke(Path(ellipseIn:ring),with:.color(.white.opacity(fade*0.8)),lineWidth:CGFloat(2.5*(1-t)))
                    for i in 0..<12 {
                        let angle = Double(i)*Double.pi/6+0.17
                        let distance = CGFloat(12+sqrt(t)*Double(40+(i%3)*15))
                        let xx = x+CGFloat(cos(angle))*distance
                        let yy = y+CGFloat(sin(angle))*distance
                        let rr = CGFloat(1.5+Double(i%3))*CGFloat(1-t)
                        var star = Path()
                        star.move(to:CGPoint(x:xx,y:yy-rr*2.8))
                        star.addLine(to:CGPoint(x:xx+rr,y:yy-rr))
                        star.addLine(to:CGPoint(x:xx+rr*2.8,y:yy))
                        star.addLine(to:CGPoint(x:xx+rr,y:yy+rr))
                        star.addLine(to:CGPoint(x:xx,y:yy+rr*2.8))
                        star.addLine(to:CGPoint(x:xx-rr,y:yy+rr))
                        star.addLine(to:CGPoint(x:xx-rr*2.8,y:yy))
                        star.addLine(to:CGPoint(x:xx-rr,y:yy-rr))
                        star.closeSubpath()
                        context.fill(star,with:.color((i%3==0 ? tint:.white).opacity(fade)))
                    }
                }
            }
            for lane in 1..<4 {
                context.fill(Path(CGRect(x:edge(lane)-px/2,y:0,width:px,height:h)),with:.color(.white.opacity(0.55)))
            }
        }
    }
}

struct TileBackdrop: View {
    let progress: Double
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
                LinearGradient(colors: [Color.green.opacity(0.83), Color(red:0.06,green:0.88,blue:0.26).opacity(0.85), Color.green.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(min(1,max(0,(progress-0.42)*16)) * (1-min(1,max(0,(progress-0.81)*16))))
                LinearGradient(colors: [.yellow, Color(red:1,green:0.80,blue:0.12), .orange], startPoint: .top, endPoint: .bottom)
                    .opacity(min(1,max(0,(progress-0.81)*16))*0.9)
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

struct TouchBoard: UIViewRepresentable {
    let onDown: (Int,Double,ObjectIdentifier)->Void
    let onMove: (ObjectIdentifier,Double)->Void
    let onUp: (ObjectIdentifier)->Void
    func makeUIView(context:Context)->BoardView {
        let v = BoardView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.onDown = onDown; v.onMove = onMove; v.onUp = onUp
        return v
    }
    func updateUIView(_ uiView:BoardView,context:Context) {
        uiView.onDown = onDown; uiView.onMove = onMove; uiView.onUp = onUp
    }
    final class BoardView:UIView {
        var onDown: ((Int,Double,ObjectIdentifier)->Void)?
        var onMove: ((ObjectIdentifier,Double)->Void)?
        var onUp: ((ObjectIdentifier)->Void)?
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point = touch.location(in:self)
                let lane = min(3,max(0,Int(point.x/max(1,bounds.width)*4)))
                onDown?(lane,Double(point.y/max(1,bounds.height)),ObjectIdentifier(touch))
            }
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches { onMove?(ObjectIdentifier(touch),Double(touch.location(in:self).y/max(1,bounds.height))) }
        }
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches { onUp?(ObjectIdentifier(touch)) }
        }
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches { onUp?(ObjectIdentifier(touch)) }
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
