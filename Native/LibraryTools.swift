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
            VStack(spacing:0){
            if SpectrumStyle.enabled{SpectrumPageHeader(title:"AUDIO TIMING",accent:SpectrumStyle.accent(ThemeStyle.current.accent),back:{dismiss()})}
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    Label(route,systemImage:"headphones").font(.title2.bold())
                    Text("Each audio output has its own saved offset. Positive values delay the tiles to match delayed audio.").font(.subheadline).foregroundStyle(.secondary)
                    if SpectrumStyle.enabled{
                        SpectrumStatsStrip(values:[("AUDIO OFFSET",L10n.format("%+.0f ms", offset))])
                    }else{
                        Text(L10n.format("%+.0f ms", offset)).font(.system(size:50,weight:.heavy,design:.rounded)).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).monospacedDigit()
                    }
                    SpectrumValueSlider(value:$offset,bounds:-250...350,step:5,accent:ThemeStyle.accent(GamePreferences.theme),label:"Audio offset").tint(ThemeStyle.accent(GamePreferences.theme)).disabled(running)
                    HStack { Text("Earlier"); Spacer(); Text("Later") }.font(.caption).foregroundStyle(.secondary)
                    if SpectrumStyle.enabled{Toggle("Show EARLY / LATE",isOn:$showTiming).toggleStyle(SpectrumToggleStyle(accent:SpectrumStyle.accent(ThemeStyle.accent(GamePreferences.theme))))}
                    else{Toggle("Show EARLY / LATE",isOn:$showTiming).tint(ThemeStyle.accent(GamePreferences.theme))}
                    Divider()
                    Text("RHYTHM CALIBRATION").font(.caption.bold()).tracking(2).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                    Text(L10n.notice(message)).font(.subheadline)
                    if SpectrumStyle.enabled{
                        HStack(spacing:3){ForEach(0..<16){i in Rectangle().fill(i<samples.count ? SpectrumStyle.accent(ThemeStyle.current.accent):SpectrumStyle.surface).frame(height:12)}}
                    }else{ProgressView(value:Double(samples.count),total:16).tint(ThemeStyle.accent(GamePreferences.theme))}
                    Button { running ? tap() : begin() } label: {
                        if SpectrumStyle.enabled{
                            let accent=SpectrumStyle.accent(ThemeStyle.current.accent)
                            Text(running ? L10n.format("TAP · %lld/16", Int64(samples.count)):L10n.text("START METRONOME")).font(.title2.weight(.heavy)).italic()
                                .frame(maxWidth:.infinity).frame(height:105).foregroundStyle(SpectrumStyle.ink(accent))
                                .background(SpectrumSlant(left:0,right:0.18).fill(accent))
                        }else{
                            Text(running ? L10n.format("TAP · %lld/16", Int64(samples.count)) : L10n.text("START METRONOME")).font(.title3.bold())
                                .frame(maxWidth:.infinity).frame(height:105).foregroundStyle(.black)
                                .background(LinearGradient(colors:[.white,ThemeStyle.accent(GamePreferences.theme)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
                        }
                    }.buttonStyle(MenuMotionButtonStyle())
                    if SpectrumStyle.enabled{
                        if running{Button{stop();message="Test cancelled."}label:{SpectrumActionLabel(title:"Cancel test",icon:"xmark",accent:SpectrumStyle.accent(ThemeStyle.current.accent))}.buttonStyle(MenuMotionButtonStyle())}
                        Button{offset=0}label:{SpectrumActionLabel(title:"Reset to 0 ms",icon:"arrow.uturn.backward",accent:SpectrumStyle.accent(ThemeStyle.current.accent))}
                            .buttonStyle(MenuMotionButtonStyle()).disabled(running)
                    }else{
                        if running { Button("Cancel test") { stop(); message="Test cancelled." } }
                        Button("Reset to 0 ms") { offset=0 }.disabled(running)
                    }
                    Button { AudioTiming.save(offset,for:key); dismiss() } label: {
                        if SpectrumStyle.enabled{SpectrumReadyLabel(title:"SAVE CALIBRATION",accent:SpectrumStyle.accent(ThemeStyle.current.accent),animateOnAppear:false)}
                        else{Label("Save calibration",systemImage:"checkmark.circle.fill").font(.headline).frame(maxWidth:.infinity).padding(14).background(ThemeStyle.accent(GamePreferences.theme),in:RoundedRectangle(cornerRadius:10)).foregroundStyle(.black)}
                    }.buttonStyle(MenuMotionButtonStyle()).disabled(running).opacity(running ? 0.4:1)
                    Text("The tap test estimates combined audio and response delay; manual adjustment is available.").font(.caption).foregroundStyle(.secondary)
                }.padding(24)
            }.clipped()
            }.background((SpectrumStyle.enabled ? SpectrumStyle.base:ThemeStyle.current.screen).ignoresSafeArea())
                .navigationTitle(SpectrumStyle.enabled ? L10n.text("AUDIO TIMING"):L10n.text("Audio timing")).navigationBarTitleDisplayMode(.inline)
                .toolbar(SpectrumStyle.enabled ? .hidden:.visible,for:.navigationBar)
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
            message=L10n.count("Estimated offset from %lld taps. Save or adjust manually.", samples.count)
        } else { message="Not enough taps. Try again." }
    }
    private func stop() { player?.stop(); player=nil; running=false }
}

struct ChartReportView: View {
    let reports: [ChartReport]
    let bpm: Double?
    let attacks: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected=0
    @State private var details=false
    private var accent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    private var index:Int{max(0,min(selected,reports.count-1))}
    private func heading(_ title:String)->some View{Text(L10n.text(title)).font(.headline.weight(.heavy)).italic().padding(.top,6)}
    private func pattern(_ title:String,_ value:Int,_ kind:Int)->some View{
        HStack(spacing:8){
            Canvas{context,size in
                let w=size.width/4
                for i in 1..<4{var p=Path();p.move(to:CGPoint(x:CGFloat(i)*w,y:0));p.addLine(to:CGPoint(x:CGFloat(i)*w,y:size.height));context.stroke(p,with:.color(.white.opacity(0.18)),lineWidth:1)}
                let h=size.height
                if kind==2 || kind==3{
                    var p=Path();p.move(to:CGPoint(x:w*0.6,y:h-6))
                    if kind==3{p.addLine(to:CGPoint(x:w*3.1,y:h*0.65));p.addLine(to:CGPoint(x:w*0.6,y:h*0.35))}
                    p.addLine(to:CGPoint(x:w*3.1,y:6))
                    context.stroke(p,with:.color(accent),style:StrokeStyle(lineWidth:w*0.7,lineCap:.square,lineJoin:.round))
                }else{
                    let columns=kind>=4 ? [0,2]:[1]
                    let tall=kind==1 || kind==5
                    for column in columns{context.fill(Path(CGRect(x:CGFloat(column)*w+1,y:tall ? 4:h*0.3,width:max(1,w-2),height:tall ? h-8:h*0.42)),with:.color(accent))}
                }
            }.frame(width:36,height:42).background(SpectrumStyle.base).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4){
                Text(L10n.text(title)).font(.system(size:9,weight:.heavy)).foregroundStyle(.secondary).lineLimit(2)
                Text(value.formatted(.number.locale(L10n.locale))).font(.system(size:25,weight:.heavy)).italic().monospacedDigit()
            };Spacer(minLength:0)
        }.padding(10).frame(maxWidth:.infinity,minHeight:65,alignment:.leading).background(SpectrumStyle.surface)
    }
    private func detailRow(_ title:String,_ value:Int)->some View{
        HStack{Text(L10n.text(title)).font(.caption);Spacer();Text(value.formatted(.number.locale(L10n.locale))).font(.subheadline.bold()).monospacedDigit()}.frame(minHeight:34)
    }
    private func reportPanel(_ report:ChartReport)->some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label(report.valid ? L10n.text("VALID CHART"):L10n.text("STRUCTURAL ISSUES"),systemImage:report.valid ? "checkmark.shield.fill":"exclamationmark.triangle.fill")
                    .font(.caption.bold()).foregroundStyle(report.valid ? ThemeStyle.complete:ThemeStyle.miss)
                Spacer();Text(report.mode.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            }.padding(12).background(SpectrumStyle.surface)
            SpectrumStatsStrip(values:[("TILES",report.notes.formatted(.number.locale(L10n.locale))),("AVG NPS",String(format:"%.2f",locale:L10n.locale,report.averageNPS)),("PEAK NPS",String(report.peakNPS))])
            heading("DIFFICULTY DENSITY")
            VStack(spacing:10){
                ForEach(reports){item in
                    HStack(spacing:8){
                        Text(L10n.text(item.mode)).font(.caption.bold()).frame(width:50,alignment:.leading)
                        GeometryReader{geo in
                            Rectangle().fill(.white.opacity(0.07))
                            Rectangle().fill(item.id==report.id ? accent:.white.opacity(0.32))
                                .frame(width:geo.size.width*CGFloat(Double(item.notes)/Double(max(1,reports.map{$0.notes}.max() ?? 1))))
                        }.frame(height:6)
                        Text(item.notes.formatted(.number.locale(L10n.locale))).font(.caption.bold()).monospacedDigit().frame(width:48,alignment:.trailing)
                    }
                }
            }.padding(12).background(SpectrumStyle.surface)
            heading("TILE PATTERNS")
            LazyVGrid(columns:[GridItem(.flexible(),spacing:8),GridItem(.flexible(),spacing:8)],spacing:8){
                pattern("TAPS",report.taps,0);pattern("HOLDS",report.holds,1)
                pattern("DIAGONALS",report.diagonals,2);pattern("ZIGZAGS",report.zigzags,3)
                pattern("PAIRS",report.pairs,4);pattern("DOUBLE HOLDS",report.doubleHolds,5)
            }
            Text("Hold counts include slides. Pair counts count rows.").font(.caption2).foregroundStyle(.secondary)
            heading("LANE DISTRIBUTION")
            VStack(spacing:10){
                HStack(alignment:.bottom,spacing:8){
                    ForEach(report.laneCounts.indices,id:\.self){i in
                        VStack(spacing:5){
                            Text(report.laneCounts[i].formatted(.number.locale(L10n.locale))).font(.system(size:20,weight:.heavy)).italic().monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                            Rectangle().fill(accent).frame(height:CGFloat(Double(report.laneCounts[i])/Double(max(1,report.laneCounts.max() ?? 1)))*65)
                            Text(L10n.format("LANE %lld", Int64(i+1))).font(.caption2.bold()).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).frame(height:112,alignment:.bottom).padding(5).background(SpectrumStyle.base)
                    }
                }
                let left=report.laneCounts.prefix(2).reduce(0,+),right=report.laneCounts.suffix(2).reduce(0,+)
                HStack{Text(L10n.format("LEFT · %lld", Int64(left)));Spacer();Text(L10n.format("RIGHT · %lld", Int64(right)))}.font(.caption.bold())
                GeometryReader{geo in
                    Rectangle().fill(ThemeStyle.current.accentDeep)
                    Rectangle().fill(accent).frame(width:geo.size.width*CGFloat(Double(left)/Double(max(1,left+right))))
                }.frame(height:6)
            }.padding(12).background(SpectrumStyle.surface)
            Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){details.toggle()}}label:{
                HStack{Text("DETAILED PATTERN COUNTS").font(.caption.bold());Spacer();SpectrumIcon(symbol:"chevron.down",size:16).rotationEffect(.degrees(details ? 180:0))}
                    .foregroundStyle(.white).padding(12).frame(minHeight:48).background(SpectrumStyle.surface)
            }.buttonStyle(MenuMotionButtonStyle())
            if details{
                VStack(spacing:2){
                    detailRow("Hold rows",report.holdRows);detailRow("Straight hold rows",report.straightHoldRows)
                    detailRow("Diagonal rows",report.diagonalRows);detailRow("Zigzag rows",report.zigzagRows)
                    detailRow("Double zigzag rows",report.doubleZigzags);detailRow("Straight hold tiles",report.straightHolds)
                }.padding(12).background(SpectrumStyle.surface)
            }
            heading("VALIDATION")
            if report.issues.isEmpty{
                Label("No structural issues detected",systemImage:"checkmark.shield").font(.subheadline.bold()).foregroundStyle(ThemeStyle.complete)
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
            }
            ForEach(report.issues,id:\.self){issue in
                Label(L10n.text(issue),systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(ThemeStyle.miss).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
            }
            ForEach(report.warnings,id:\.self){warning in
                Label(warning,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(ThemeStyle.warning).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
            }
        }
    }
    private var spectrumBody:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:10){
                HStack(spacing:12){
                    Button{dismiss()}label:{SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
                    VStack(alignment:.leading,spacing:5){
                        Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                        Text("CHART ANALYSIS").font(L10n.font("AvenirNext-Heavy", size: 27)).italic()
                    };Spacer(minLength:0)
                }
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:5){
                        Text("DETECTED TEMPO").font(.caption2.bold()).tracking(1).foregroundStyle(accent)
                        Text(bpm.map{L10n.format("%.0f BPM", $0)} ?? L10n.text("BPM unknown")).font(.system(size:38,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.55)
                        Text(L10n.count("%lld detected attacks", attacks)).font(.caption).foregroundStyle(.secondary)
                    };Spacer(minLength:4)
                    SpectrumIcon(symbol:"waveform.path",size:54).foregroundStyle(accent)
                }.padding(16).frame(minHeight:120).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                if !reports.isEmpty{
                    SpectrumSegments(labels:reports.map(\.mode),icons:[],selected:index,accent:accent,height:52){selected=$0}
                    reportPanel(reports[index])
                    if let first=reports.first,let last=reports.last,last.notes<=first.notes{
                        Text("Difficulty density is similar for this track. A sparse song may not contain enough distinct attacks.").font(.caption).foregroundStyle(ThemeStyle.warning)
                    }
                }else{Text("No chart analysis available.").foregroundStyle(.secondary)}
                Text("Structural checks validate spacing, lane bounds and pair rules. They cannot guarantee musical accuracy. Hold counts include slides; pair counts count rows.").font(.caption).foregroundStyle(.secondary)
                Button{dismiss()}label:{SpectrumReadyLabel(title:"DONE",accent:accent,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    @ViewBuilder var body: some View {
        if SpectrumStyle.enabled{spectrumBody}else{legacyBody}
    }
    private var legacyBody:some View{
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        VStack(alignment:.leading) { Text(bpm.map{L10n.format("%.0f BPM", $0)} ?? L10n.text("BPM unknown")).font(.largeTitle.bold()); Text(L10n.count("%lld detected attacks", attacks)).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName:"waveform.path").font(.largeTitle).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                    }.padding(16).background(ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:18))
                    ForEach(reports) { report in
                        VStack(alignment:.leading,spacing:10) {
                            HStack {
                                Text(L10n.text(report.mode)).font(.title2.bold())
                                Spacer()
                                Label(report.valid ? L10n.text("Valid") : L10n.text("Issues"),systemImage:report.valid ? "checkmark.shield.fill" : "exclamationmark.triangle.fill").foregroundStyle(report.valid ? ThemeStyle.complete : ThemeStyle.warning).font(.caption.bold())
                            }
                            Text("\(report.notes) tiles · \(String(format:"%.2f",locale:L10n.locale,report.averageNPS)) NPS · peak \(report.peakNPS)/s").font(.subheadline).foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                            ProgressView(value:Double(report.notes),total:Double(max(1,reports.map{$0.notes}.max() ?? 1))).tint(ThemeStyle.accent(GamePreferences.theme))
                            HStack { Text(L10n.format("Taps %lld", Int64(report.taps))); Spacer(); Text(L10n.format("Holds %lld", Int64(report.holds))) }
                            HStack { Text(L10n.format("Diagonals %lld", Int64(report.diagonals))); Spacer(); Text(L10n.format("Zigzags %lld", Int64(report.zigzags))) }
                            HStack { Text(L10n.format("Pairs %lld", Int64(report.pairs))); Spacer(); Text(L10n.format("Double holds %lld", Int64(report.doubleHolds))) }
                            Text(L10n.format("Hold rows %lld · Straight %lld · Diagonal %lld · Zigzag %lld", Int64(report.holdRows), Int64(report.straightHoldRows), Int64(report.diagonalRows), Int64(report.zigzagRows)))
                            Text(L10n.format("Double zigzag rows %lld · Straight hold tiles %lld", Int64(report.doubleZigzags), Int64(report.straightHolds)))
                            HStack(spacing:8){
                                ForEach(report.laneCounts.indices,id:\.self){i in
                                    VStack(alignment:.leading,spacing:3){
                                        Text(L10n.format("Lane %lld", Int64(i+1))).font(.caption2)
                                        ProgressView(value:Double(report.laneCounts[i]),total:Double(max(1,report.laneCounts.max() ?? 1))).tint(ThemeStyle.accent(GamePreferences.theme))
                                        Text("\(report.laneCounts[i])").monospacedDigit()
                                    }.frame(maxWidth:.infinity)
                                }
                            }
                            Text(L10n.format("Left %lld · Right %lld", Int64(report.laneCounts.prefix(2).reduce(0,+)), Int64(report.laneCounts.suffix(2).reduce(0,+)))).foregroundStyle(.secondary)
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
