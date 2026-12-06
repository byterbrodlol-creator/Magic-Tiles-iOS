import SwiftUI
import UIKit
import AVFoundation
import ImageIO

struct TrackMetadata: Codable {
    var title: String?
    var artist: String?
    var album: String?
    var artwork: Bool = false
    var lyrics:String? = nil
    static func readLyrics(_ url:URL)->String{lyrics(in:AVURLAsset(url:url))}
    private static func lyrics(in asset:AVURLAsset)->String {
        // AVFoundation's synchronous metadata access runs only on the
        // existing song preparation queue, including legacy imports.
        if let value=asset.lyrics {
            let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
            if !text.isEmpty{return String(text.prefix(12000))}
        }
        for item in asset.metadata {
            let key=(item.identifier?.rawValue ?? "").lowercased()
            if key.contains("lyrics") || key.contains("lyric") || key.contains("uslt") || key.contains("sylt"){
                if let text=item.stringValue?.trimmingCharacters(in:.whitespacesAndNewlines),!text.isEmpty{
                    return String(text.prefix(12000))
                }
            }
        }
        return ""
    }
    static func read(_ url: URL, cover: URL) -> TrackMetadata {
        let asset = AVURLAsset(url:url)
        let items = asset.commonMetadata
        func value(_ key: AVMetadataIdentifier) -> String? {
            items.first(where:{$0.identifier==key})?.stringValue?.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        var result = TrackMetadata(title:value(.commonIdentifierTitle),artist:value(.commonIdentifierArtist),album:value(.commonIdentifierAlbumName))
        result.lyrics=lyrics(in:asset)
        if let data = items.first(where:{$0.identifier == .commonIdentifierArtwork})?.dataValue,
           let source = CGImageSourceCreateWithData(data as CFData,nil),
           let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[
             kCGImageSourceCreateThumbnailFromImageAlways:true,
             kCGImageSourceThumbnailMaxPixelSize:240,
             kCGImageSourceCreateThumbnailWithTransform:true
           ] as CFDictionary),
           let jpeg = UIImage(cgImage:thumb).jpegData(compressionQuality:0.82) {
            do { try jpeg.write(to:cover,options:.atomic); result.artwork=true } catch {}
        }
        return result
    }
}

enum AudioTiming {
    static var routeKey: String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.map{$0.portType.rawValue+":"+$0.uid}.sorted().joined(separator:"|")
    }
    static var routeName: String {
        let name=AVAudioSession.sharedInstance().currentRoute.outputs.map{$0.portName}.joined(separator:", ")
        return name.isEmpty ? "Current output" : name
    }
    static func offset(for key: String) -> Double {
        UserDefaults.standard.dictionary(forKey:"MagicTiles.TimingProfiles")?[key] as? Double ?? 0
    }
    static func save(_ value: Double, for key: String) {
        var all=UserDefaults.standard.dictionary(forKey:"MagicTiles.TimingProfiles") ?? [:]
        all[key]=min(350,max(-250,value))
        UserDefaults.standard.set(all,forKey:"MagicTiles.TimingProfiles")
    }
    // A prerecorded PCM click track uses the same AVAudioPlayer clock as gameplay.
    static func clickTrack() -> Data {
        let sr=22050, frames=22050*12
        var data=Data()
        func ascii(_ s:String) { data.append(contentsOf:s.utf8) }
        func u16(_ n:UInt16) { var x=n.littleEndian; withUnsafeBytes(of:&x){ data.append(contentsOf:$0) } }
        func u32(_ n:UInt32) { var x=n.littleEndian; withUnsafeBytes(of:&x){ data.append(contentsOf:$0) } }
        ascii("RIFF"); u32(UInt32(36+frames*2)); ascii("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(UInt32(sr)); u32(UInt32(sr*2)); u16(2); u16(16); ascii("data"); u32(UInt32(frames*2))
        for i in 0..<frames {
            let j=i%(sr/2), time=Double(j)/Double(sr)
            let sample = j<sr/25 ? sin(2*Double.pi*1100*time)*exp(-time*110)*0.7 : 0
            u16(UInt16(bitPattern:Int16(sample*32767)))
        }
        return data
    }
}

struct TimingCalibrationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var key = AudioTiming.routeKey
    @State private var route = AudioTiming.routeName
    @State private var offset = AudioTiming.offset(for:AudioTiming.routeKey)
    @State private var player: AVAudioPlayer?
    @State private var start: TimeInterval = 0
    @State private var samples: [Double] = []
    @State private var lastBeat = -1
    @State private var running = false
    @State private var message = "Tap along to the clicks, not the screen."
    @AppStorage("MagicTiles.ShowTiming") private var showTiming=true
    private let timer=Timer.publish(every:0.15,on:.main,in:.common).autoconnect()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    Label(route,systemImage:"headphones").font(.title2.bold())
                    Text("Each audio output has its own saved offset. Positive values delay the tiles to match delayed audio.").font(.subheadline).foregroundStyle(.secondary)
                    Text(String(format:"%+.0f ms",offset)).font(.system(size:50,weight:.heavy,design:.rounded)).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).monospacedDigit()
                    Slider(value:$offset,in:-250...350,step:5).tint(ThemeStyle.accent(GamePreferences.theme)).disabled(running)
                    HStack { Text("Earlier"); Spacer(); Text("Later") }.font(.caption).foregroundStyle(.secondary)
                    Toggle("Show EARLY / LATE",isOn:$showTiming).tint(ThemeStyle.accent(GamePreferences.theme))
                    Divider()
                    Text("RHYTHM CALIBRATION").font(.caption.bold()).tracking(2).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                    Text(message).font(.subheadline)
                    ProgressView(value:Double(samples.count),total:16).tint(ThemeStyle.accent(GamePreferences.theme))
                    Button { running ? tap() : begin() } label: {
                        Text(running ? "TAP · \(samples.count)/16" : "START METRONOME").font(.title3.bold())
                            .frame(maxWidth:.infinity).frame(height:105).foregroundStyle(.black)
                            .background(LinearGradient(colors:[.white,ThemeStyle.accent(GamePreferences.theme)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
                    }.buttonStyle(RippleButtonStyle(radius:22,color:.black))
                    if running { Button("Cancel test") { stop(); message="Test cancelled." } }
                    Button("Reset to 0 ms") { offset=0 }.disabled(running)
                    Button { AudioTiming.save(offset,for:key); dismiss() } label: {
                        Label("Save calibration",systemImage:"checkmark.circle.fill").font(.headline).frame(maxWidth:.infinity).padding(14)
                    }.buttonStyle(.borderedProminent).tint(ThemeStyle.accent(GamePreferences.theme)).disabled(running)
                    Text("The tap test estimates combined audio and response delay; manual adjustment is available.").font(.caption).foregroundStyle(.secondary)
                }.padding(24)
            }.navigationTitle("Audio timing").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } } }
        }.preferredColorScheme(.dark)
        .onAppear { try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.default); try? AVAudioSession.sharedInstance().setActive(true); refreshRoute() }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { _ in
            if AudioTiming.routeKey != key { stop(); refreshRoute(); message="Audio output changed. Start a new test." }
        }
        .onReceive(timer) { _ in
            if running, let p=player, p.deviceCurrentTime-start>11.8 { finish() }
        }
        .onDisappear { stop() }
    }
    private func refreshRoute() { key=AudioTiming.routeKey; route=AudioTiming.routeName; offset=AudioTiming.offset(for:key) }
    private func begin() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
            try AVAudioSession.sharedInstance().setActive(true)
            refreshRoute()
            let p=try AVAudioPlayer(data:AudioTiming.clickTrack())
            p.prepareToPlay()
            samples=[]; lastBeat = -1
            start=p.deviceCurrentTime+0.25
            guard p.play(atTime:start) else { message="Unable to play metronome."; return }
            player=p; running=true; message="Listen to the clicks. Tap once per beat."
        } catch { message=error.localizedDescription }
    }
    private func tap() {
        guard let p=player, running else { return }
        let elapsed=p.deviceCurrentTime-start
        guard elapsed>=0 else { return }
        let beat=Int((elapsed/0.5).rounded())
        guard beat>=2, beat != lastBeat else { return }
        lastBeat=beat
        samples.append((elapsed-Double(beat)*0.5)*1000)
        if samples.count>=16 { finish() }
    }
    private func finish() {
        stop()
        if samples.count>=8, let estimate=TimingRules.median(samples) {
            offset=min(350,max(-250,(estimate/5).rounded()*5))
            message="Estimated offset from \(samples.count) taps. Save or adjust manually."
        } else { message="Not enough taps. Try again." }
    }
    private func stop() { player?.stop(); player=nil; running=false }
}

struct ChartReportView: View {
    let reports: [ChartReport]
    let bpm: Double?
    let attacks: Int
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        VStack(alignment:.leading) { Text(bpm.map{String(format:"%.0f BPM",$0)} ?? "BPM unknown").font(.largeTitle.bold()); Text("\(attacks) detected attacks").foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName:"waveform.path").font(.largeTitle).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                    }.padding(16).background(ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:18))
                    ForEach(reports) { report in
                        VStack(alignment:.leading,spacing:10) {
                            HStack {
                                Text(report.mode).font(.title2.bold())
                                Spacer()
                                Label(report.valid ? "Valid" : "Issues",systemImage:report.valid ? "checkmark.shield.fill" : "exclamationmark.triangle.fill").foregroundStyle(report.valid ? ThemeStyle.complete : ThemeStyle.warning).font(.caption.bold())
                            }
                            Text("\(report.notes) tiles · \(String(format:"%.2f",report.averageNPS)) NPS · peak \(report.peakNPS)/s").font(.subheadline).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                            ProgressView(value:Double(report.notes),total:Double(max(1,reports.map{$0.notes}.max() ?? 1))).tint(ThemeStyle.accent(GamePreferences.theme))
                            HStack { Text("Taps \(report.taps)"); Spacer(); Text("Holds \(report.holds)") }
                            HStack { Text("Diagonals \(report.diagonals)"); Spacer(); Text("Zigzags \(report.zigzags)") }
                            HStack { Text("Pairs \(report.pairs)"); Spacer(); Text("Double holds \(report.doubleHolds)") }
                            Text("Hold rows \(report.holdRows) · Straight \(report.straightHoldRows) · Diagonal \(report.diagonalRows) · Zigzag \(report.zigzagRows)")
                            Text("Double zigzag rows \(report.doubleZigzags) · Straight hold tiles \(report.straightHolds)")
                            HStack(spacing:8){
                                ForEach(report.laneCounts.indices,id:\.self){i in
                                    VStack(alignment:.leading,spacing:3){
                                        Text("Lane \(i+1)").font(.caption2)
                                        ProgressView(value:Double(report.laneCounts[i]),total:Double(max(1,report.laneCounts.max() ?? 1))).tint(ThemeStyle.accent(GamePreferences.theme))
                                        Text("\(report.laneCounts[i])").monospacedDigit()
                                    }.frame(maxWidth:.infinity)
                                }
                            }
                            Text("Left \(report.laneCounts.prefix(2).reduce(0,+)) · Right \(report.laneCounts.suffix(2).reduce(0,+))").foregroundStyle(.secondary)
                            ForEach(report.issues,id:\.self) { Text($0).foregroundStyle(ThemeStyle.miss) }
                            ForEach(report.warnings,id:\.self) { Text($0).foregroundStyle(ThemeStyle.warning) }
                        }.font(.caption).padding(16).background(ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:18))
                    }
                    if let first=reports.first,let last=reports.last,last.notes<=first.notes {
                        Text("Difficulty density is similar for this track. A sparse song may not contain enough distinct attacks.").font(.caption).foregroundStyle(ThemeStyle.warning)
                    }
                    Text("Structural checks validate spacing, lane bounds and pair rules. They cannot guarantee musical accuracy. Hold counts include slides; pair counts count rows.").font(.caption).foregroundStyle(.secondary)
                }.padding(20)
            }.navigationTitle("Chart analysis").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }.preferredColorScheme(.dark)
    }
}
