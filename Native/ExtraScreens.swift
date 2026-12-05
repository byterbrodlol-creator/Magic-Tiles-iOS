import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Charts

enum GamePreferences {
    static var theme:String { UserDefaults.standard.string(forKey:"MT.theme") ?? "Classic" }
    static var particles:Double { UserDefaults.standard.object(forKey:"MT.particles") as? Double ?? 1 }
    static var rollingScore:Bool { UserDefaults.standard.object(forKey:"MT.rollingScore") as? Bool ?? true }
    static var floatingPoints:Bool { UserDefaults.standard.object(forKey:"MT.floatingPoints") as? Bool ?? true }
    static var flashes:Bool { UserDefaults.standard.object(forKey:"MT.flashes") as? Bool ?? true }
    static var volume:Double { UserDefaults.standard.object(forKey:"MT.volume") as? Double ?? 1 }
    static var vibration:Double { UserDefaults.standard.object(forKey:"MT.vibration") as? Double ?? 1 }
    static var fps:Int { UserDefaults.standard.integer(forKey:"MT.fps") }
}
struct GameSettings:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    @AppStorage("MT.theme") var theme="Classic"
    @AppStorage("MT.particles") var particles=1.0
    @AppStorage("MT.flashes") var flashes=true
    @AppStorage("MT.rollingScore") var rollingScore=true
    @AppStorage("MT.floatingPoints") var floatingPoints=true
    @AppStorage("MT.volume") var volume=1.0
    @AppStorage("MT.vibration") var vibration=1.0
    @AppStorage("MT.fps") var fps=0
    @AppStorage("MT.cloud") var cloud=false
    @State private var timing=false
    @State private var playlists=false
    var body:some View {
        NavigationStack {
            Form {
                Section("Library and timing") {
                    Button{timing=true}label:{Label("Audio Timing",systemImage:"headphones")}
                    Button{playlists=true}label:{Label("Manage playlists",systemImage:"music.note.list")}
                }
                Section("Appearance") {
                    Picker("Tile theme",selection:$theme) { ForEach(["Classic","Neon","Glass","Minimal"],id:\.self){Text($0).tag($0)} }
                    HStack { ForEach(["Classic","Neon","Glass","Minimal"],id:\.self) { name in
                        VStack {
                            Canvas { ctx,size in
                                let r=CGRect(origin:.zero,size:size)
                                ctx.fill(Path(r),with:.linearGradient(Gradient(colors:ThemeStyle.background(name)),startPoint:.zero,endPoint:CGPoint(x:size.width,y:size.height)))
                                RhythmPolish.tile(context:ctx,rect:CGRect(x:size.width*0.25,y:10,width:size.width*0.5,height:size.height-20),done:false,long:false,theme:name)
                            }.frame(height:70).clipShape(RoundedRectangle(cornerRadius:8))
                            Text(name).font(.caption2)
                        }.onTapGesture{theme=name}
                    } }
                    Picker("Frame rate",selection:$fps) { Text("Auto").tag(0); Text("60 FPS").tag(60); Text("120 FPS").tag(120) }
                    Text("Actual refresh rate depends on display and iOS.").font(.caption).foregroundStyle(.secondary)
                    Text("Particle density \(Int(particles*100))%")
                    Slider(value:$particles,in:0...1,step:0.1)
                    Toggle("Impact flashes",isOn:$flashes)
                    Toggle("Rolling score in gameplay",isOn:$rollingScore)
                    Toggle("Floating hit points",isOn:$floatingPoints)
                    Text("Results keep their number animations.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Audio and haptics") {
                    Text("Music volume \(Int(volume*100))%")
                    Slider(value:$volume,in:0...1)
                    Text("Vibration \(Int(vibration*100))%")
                    Slider(value:$vibration,in:0...1,step:0.1)
                }
                Section("iCloud progress") {
                    Toggle("Sync progress",isOn:$cloud).onChange(of:cloud){ enabled in if enabled { game.syncProgress() } }
                    Button("Sync now"){game.syncProgress()}.disabled(!cloud)
                    Text(game.cloudStatus).font(.caption)
                    Text("Requires iCloud key-value storage entitlement in the signed app. Music files stay local.").font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Settings").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }.tint(ThemeStyle.accent(theme)).sheet(isPresented:$timing){TimingCalibrationView()}.sheet(isPresented:$playlists){PlaylistScreen(game:game)}
    }
}
struct PlaylistScreen:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    @State var name=""
    @State var selected:UUID?
    var body:some View {
        NavigationStack {
            List {
                Section("New playlist") {
                    TextField("Playlist name",text:$name)
                    Button("Create"){let n=name.trimmingCharacters(in:.whitespacesAndNewlines); if !n.isEmpty { selected=game.createPlaylist(n); name="" }}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                Section("Playlists") {
                    ForEach(game.playlists){ list in
                        Button { selected=list.id } label: { HStack{Text(list.name);Spacer();Text("\(list.fingerprints.count)").foregroundStyle(.secondary);if selected==list.id{Image(systemName:"checkmark")}} }
                    }.onDelete{ offsets in for i in offsets.sorted(by:>) { game.removePlaylist(game.playlists[i].id) } }
                }
                if let list=game.playlists.first(where:{$0.id==selected}) {
                    Section(list.name+" · tap to add or remove") {
                        ForEach(game.library){ track in
                            Button {game.togglePlaylistTrack(list.id,track.fingerprint)} label:{
                                HStack{VStack(alignment:.leading){Text(track.displayTitle);Text(track.artist).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:list.fingerprints.contains(track.fingerprint) ? "checkmark.circle.fill":"circle")}
                            }
                        }
                    }
                }
            }.navigationTitle("Playlists").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }
    }
}
struct ResultsDetail:View {
    let record:PlayRecord
    var body:some View {
        VStack(spacing:8) {
            Text(record.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
            Text(record.mode.uppercased()+(record.custom ? " · CUSTOM":"")).font(.caption.bold()).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).padding(.horizontal,12).padding(.vertical,5).background(ThemeStyle.accent(GamePreferences.theme).opacity(0.15),in:RoundedRectangle(cornerRadius:6))
            RollingNumber(value:record.score,size:36,grouped:true,animateEntry:true).foregroundStyle(.yellow)
            Text(String(format:"%.1f%% ACCURACY",record.accuracy)).font(.headline).foregroundStyle(.mint)
            HStack { ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<record.stars:i-3<record.crowns)} }
            HStack { metric("PERFECT",record.perfect,.yellow);metricDivider;metric("GREAT",record.great,.cyan);metricDivider;metric("COOL",record.cool,.mint) }
            Divider()
            HStack { metric("MISS",record.misses,.red);metricDivider;metric("SKIPPED",record.skipped,.orange);metricDivider;metric("MAX COMBO",record.maxCombo,.white) }
            Divider()
            Text(String(format:"%.2f× max speed · %.0f s",record.maxRate,record.seconds)).font(.caption)
            if record.timingCount>0 { Text(String(format:"Mean timing %+.0f ms",record.timingSum/Double(record.timingCount))).font(.caption).foregroundStyle(.secondary) }
        }.padding(16)
    }
    var metricDivider:some View{Rectangle().fill(.white.opacity(0.13)).frame(width:1,height:35)}
    func metric(_ label:String,_ value:Int,_ color:Color)->some View {
        VStack{Text("\(value)").font(.headline.monospacedDigit());Text(label).font(.system(size:9,weight:.bold)).foregroundStyle(color)}.frame(maxWidth:.infinity)
    }
}
struct StatsScreen:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    let records=game.history
                    HStack(spacing:8){
                        summary(String(records.count),"sessions")
                        divider
                        summary(String(game.library.filter{$0.completions>0}.count),"songs cleared")
                        divider
                        summary(String(format:"%.1f h",records.reduce(0){$0+$1.seconds}/3600),"hours played")
                    }.padding(.vertical,16).padding(.horizontal,6).referenceCard()
                    if records.isEmpty { Text("Play a song to collect statistics.").foregroundStyle(.secondary) }
                    else {
                        Text("Recent accuracy").font(.title3.bold())
                        Chart(Array(records.prefix(30)).reversed()) { rec in
                            LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(.white)
                            PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(.white)
                        }.chartYScale(domain:0...100).frame(height:150).padding(14).referenceCard()
                        Text("Judgments").font(.title3.bold())
                        let totals=[("Perfect",records.reduce(0){$0+$1.perfect}),("Great",records.reduce(0){$0+$1.great}),("Cool",records.reduce(0){$0+$1.cool}),("Miss",records.reduce(0){$0+$1.misses})]
                        Chart {
                            ForEach(totals.indices,id:\.self){i in
                                BarMark(x:.value("Rating",totals[i].0),y:.value("Count",totals[i].1)).foregroundStyle(by:.value("Rating",totals[i].0))
                            }
                        }.chartForegroundStyleScale(["Perfect":Color.blue,"Great":Color.green,"Cool":Color.orange,"Miss":Color.purple])
                            .chartLegend(position:.bottom,alignment:.leading)
                            .frame(height:170).padding(14).referenceCard()
                        VStack(spacing:8){
                            ForEach(records.prefix(50)){rec in
                                let track=game.library.first(where:{$0.fingerprint==rec.fingerprint})
                                NavigationLink{
                                    ScrollView{
                                        VStack{ResultsDetail(record:rec).referenceCard();if let track=track{NavigationLink("Song information and statistics"){TrackResultsScreen(game:game,trackID:track.id)}}}.padding()
                                    }.navigationTitle("Results")
                                }label:{
                                    HStack(spacing:12){
                                        if let track=track{SongArtwork(track:track,size:50)}
                                        else{RoundedRectangle(cornerRadius:9).fill(.white.opacity(0.08)).frame(width:50,height:50).overlay{Image(systemName:"music.note").foregroundStyle(.secondary)}}
                                        VStack(alignment:.leading,spacing:4){
                                            Text(track?.displayTitle ?? rec.title).font(.subheadline.bold()).lineLimit(2).foregroundStyle(.white)
                                            Text(rec.date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength:3)
                                        Text(String(format:"%.1f%%",rec.accuracy)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                                        Rectangle().fill(.white.opacity(0.15)).frame(width:1,height:25)
                                        Text(rec.score.formatted()).font(.subheadline.bold()).monospacedDigit().foregroundStyle(.yellow)
                                    }.padding(10).referenceCard()
                                }.buttonStyle(.plain)
                            }
                        }.padding(.top,3)
                    }
                }.padding(16)
            }.background(Color(red:0.045,green:0.045,blue:0.055).ignoresSafeArea())
            .navigationTitle("Statistics").navigationBarTitleDisplayMode(.large)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}.font(.subheadline.bold())}}
        }.tint(ThemeStyle.accent(GamePreferences.theme))
    }
    var divider:some View{Rectangle().fill(.white.opacity(0.16)).frame(width:1,height:35)}
    func summary(_ value:String,_ label:String)->some View{
        VStack(spacing:5){Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75);Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
}
struct MapFile:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)};data=bytes}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct MapEditor:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    @State var draft:[Note]
    @State var time=0.0
    @State var length=0.8
    @State var lane=0
    @State var kind="Tap"
    @State var undo:[[Note]]=[]
    @State var message=""
    @State var importing=false
    @State var exporting=false
    @State var document=MapFile()
    @State var preview:AVAudioPlayer?
    init(game:Game){self.game=game;_draft=State(initialValue:game.notes)}
    var map:EditableMap { EditableMap(fingerprint:game.currentFingerprint,mode:game.difficulty.rawValue,duration:game.duration,notes:draft) }
    var normalized:[Note]{map.normalized(for:game.difficulty)}
    var report:ChartReport{game.inspectMap(normalized)}
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text(game.title).font(.title2.bold())
                    Text(String(format:"%.3f s · %d notes",time,draft.count)).font(.headline.monospacedDigit())
                    Slider(value:$time,in:0...max(0.01,game.duration),step:0.01).onChange(of:time){v in preview?.currentTime=v}
                    HStack{
                        Button("- 50 ms"){time=max(0,time-0.05)}
                        Spacer()
                        Button("Preview audio"){preview?.stop();preview=game.editorPlayer();preview?.currentTime=time;preview?.play()}
                        Spacer()
                        Button("+ 50 ms"){time=min(game.duration,time+0.05)}
                    }.font(.caption)
                    Canvas {ctx,size in
                        let step=size.width/4
                        for i in 1..<4 {ctx.fill(Path(CGRect(x:CGFloat(i)*step,y:0,width:1,height:size.height)),with:.color(.white.opacity(0.3)))}
                        for n in draft where abs(n.time-time)<2 {
                            let y=size.height*0.75-CGFloat(n.time-time)*size.height/2.5
                            let h=max(15,CGFloat(n.hold)*size.height/2.5+15)
                            let rect=CGRect(x:CGFloat(n.lane)*step+1,y:y-h,width:step-2,height:h)
                            if n.isSlide {RhythmPolish.slide(context:ctx,rect:rect,note:n,done:false,hold:nil,screenHeight:size.height)}
                            else {RhythmPolish.tile(context:ctx,rect:rect,done:false,long:n.hold>0)}
                        }
                        ctx.fill(Path(CGRect(x:0,y:size.height*0.75,width:size.width,height:2)),with:.color(.cyan))
                    }.frame(height:235).background(.purple.opacity(0.35),in:RoundedRectangle(cornerRadius:12)).clipped()
                    Picker("Lane",selection:$lane){ForEach(0..<4){Text("\($0+1)").tag($0)}}.pickerStyle(.segmented)
                    Picker("Pattern",selection:$kind){ForEach(["Tap","Hold","Diagonal","Zigzag","Double tap","Double hold","Double zigzag"],id:\.self){Text($0).tag($0)}}
                    if kind != "Tap" && kind != "Double tap" { HStack{Text(String(format:"Length %.2f s",length));Slider(value:$length,in:0.32...2.4,step:0.04)} }
                    HStack{
                        Button("Add"){add()}.buttonStyle(.borderedProminent)
                        Button("Erase row"){checkpoint();draft.removeAll{abs($0.time-time)<0.06}}.buttonStyle(.bordered)
                        Button("Undo"){if let old=undo.popLast(){draft=old}}.disabled(undo.isEmpty)
                    }
                    Text(report.valid ? "Valid chart":"\(report.issues.joined(separator:" · "))").font(.caption).foregroundStyle(report.valid ? .mint:.orange)
                    ForEach(Array(normalized.filter{abs($0.time-time)<1.5}.prefix(40))){n in
                        HStack{
                            Button(String(format:"%.3fs · lane %d",n.time,n.lane+1)){time=n.time;lane=n.lane;length=max(0.32,n.hold)}.font(.caption)
                            Spacer()
                            Button{checkpoint();draft.removeAll{abs($0.time-n.time)<0.000001 && $0.lane==n.lane}}label:{Image(systemName:"trash").foregroundStyle(.red)}
                        }
                    }
                    HStack {Button("Import"){importing=true};Spacer();Button("Export"){do{document=MapFile(data:try JSONEncoder().encode(map));exporting=true}catch{message=error.localizedDescription}};Spacer();Button("Original"){checkpoint();draft=game.originalMap}}
                    Button("Save custom chart"){message=game.saveCustomMap(map);if message=="Saved"{dismiss()}}.buttonStyle(.borderedProminent).disabled(!report.valid)
                    Button("Use original chart"){game.resetCustomMap();dismiss()}.foregroundStyle(.orange)
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }.padding(20)
            }.navigationTitle("Chart editor").toolbar{ToolbarItem(placement:.cancellationAction){Button("Close"){dismiss()}}}
        }.onDisappear{preview?.stop()}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.data]){ result in
            do{let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                let data=try Data(contentsOf:url);guard data.count<8_000_000 else{throw CocoaError(.fileReadTooLarge)}
                let imported=try JSONDecoder().decode(EditableMap.self,from:data)
                guard imported.version==1,imported.fingerprint==game.currentFingerprint,imported.mode==game.difficulty.rawValue,abs(imported.duration-game.duration)<0.1,imported.notes.count<=30000 else{message="Map does not match this audio and difficulty.";return}
                checkpoint();draft=imported.normalized(for:game.difficulty);message="Imported. Check and save."
            }catch{message=error.localizedDescription}
        }.fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"MagicTiles.mtmap"){result in
            switch result{case .success:message="Exported";case .failure(let error):message=error.localizedDescription}
        }
    }
    func checkpoint(){undo.append(draft);if undo.count>20{undo.removeFirst()}}
    func add(){
        checkpoint()
        let paired=kind.hasPrefix("Double")
        let long=kind != "Tap" && kind != "Double tap"
        let lanes=paired ? [lane%2,lane%2+2]:[lane]
        let direction:Double=lanes.last==3 ? -1:1
        let bends:[Double]=kind.contains("zigzag") || kind=="Zigzag" ? [0,direction,0,direction] : kind=="Diagonal" ? [0,direction]:[]
        for l in lanes{draft.append(Note(id:draft.count,time:time,lane:l,hold:long ? length:0,chord:paired,scrollSpeed:game.difficulty.scrollSpeed,bends:bends,height:TileRules.tileHeight))}
    }
}
