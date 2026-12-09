import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import CryptoKit
import Combine

// MARK: - Vion single-file interchange
// V1: payload + SHA-256. V2: payload + SEC1 public key + raw P-256
// signature + SHA-256. Signature covers the exact payload and public key.
// No decompression or untrusted filesystem paths.
enum VionError:LocalizedError {
    case invalid(String)
    var errorDescription:String? {switch self {case .invalid(let reason):return reason}}
}
struct VionManifest:Codable {
    var version=2
    var title:String
    var artist:String
    var fingerprint:String
    var duration:Double
    var bpm:Double?
    var audioExtension:String
    var audioBytes:Int
    var coverBytes:Int
    var lyrics:String
    var charts:[EditableMap]
    var theme:SavedGameTheme?
    var lyricsEdited:Bool?
}
struct VionPackage {
    let manifest:VionManifest
    let audio:Data
    let cover:Data?
    var signerFingerprint:String?=nil
    static let maxAudio=100*1024*1024, maxCover=8*1024*1024, maxManifest=24*1024*1024
    static let maxFile=maxAudio+maxCover+maxManifest+12+VionSignatureWire.publicKeyBytes+VionSignatureWire.signatureBytes+VionSignatureWire.checksumBytes
    static func hex<D:DataProtocol>(_ data:D)->String {
        SHA256.hash(data:data).map{String(format:"%02x",Int($0))}.joined()
    }
    static func boundedRead(_ url:URL,limit:Int)throws->Data {
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        guard size>=0,size<=limit else{throw VionError.invalid("File is too large.")}
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count<=limit else{throw VionError.invalid("File is too large.")}
        return bytes
    }
    static func validMap(_ map:EditableMap,duration:Double,fingerprint:String)->Bool {
        guard map.version==1,map.fingerprint==fingerprint,
            map.duration.isFinite,abs(map.duration-duration)<0.1,
            let mode=Difficulty(rawValue:map.mode),
            (1...30000).contains(map.notes.count),
            map.provenance?.valid != false,
            VionTempoGrid.valid(map.tempo ?? [],duration:duration) else{return false}
        guard map.notes.allSatisfy({n in
            n.time.isFinite && n.hold.isFinite && n.time>=0 && n.hold>=0 &&
            n.time+n.hold<=duration+0.001 && (0...3).contains(n.lane) &&
            n.bends.count<=64 && n.pathOffsets.count>=2 &&
            n.pathOffsets.allSatisfy{$0.isFinite && (0...3).contains(Double(n.lane)+$0)}
        }) else{return false}
        return ChartReport.inspect(map.normalized(for:mode),duration:duration,mode:mode,
                                   analysis:MusicAnalysis(events:[],bpm:nil)).valid
    }
    func validate(checkAudio:Bool)throws {
        let m=manifest
        guard (m.version==1 || m.version==2),m.duration.isFinite,m.duration>0,m.duration<=86400,
            !m.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
            m.title.utf8.count<=1024,m.artist.utf8.count<=1024,m.lyrics.utf8.count<=1_000_000,
            m.bpm.map({$0.isFinite && $0>0 && $0<=1000}) ?? true,
            (1...10).contains(m.audioExtension.utf8.count),
            m.audioExtension.utf8.allSatisfy({(48...57).contains($0) || (97...122).contains($0)}),
            m.audioBytes==audio.count,(1...Self.maxAudio).contains(audio.count),
            m.coverBytes==(cover?.count ?? 0),m.coverBytes<=Self.maxCover,
            m.fingerprint==Self.hex(audio),m.theme?.valid != false,
            (1...4).contains(m.charts.count),
            Set(m.charts.map(\.mode)).count==m.charts.count,
            m.charts.allSatisfy({Self.validMap($0,duration:m.duration,fingerprint:m.fingerprint)})
        else{throw VionError.invalid("Invalid Vion metadata, chart or audio checksum.")}
        if checkAudio {
            let player=try AVAudioPlayer(data:audio)
            guard abs(player.duration-m.duration)<0.15 else{throw VionError.invalid("Audio duration does not match the chart.")}
        }
    }
    func encoded()throws->Data {
        try validate(checkAudio:false)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let header=try encoder.encode(manifest)
        guard header.count<=Self.maxManifest else{throw VionError.invalid("Manifest is too large.")}
        guard manifest.version==2 else{throw VionError.invalid("New exports must use signed Vion v2.")}
        var data=VionSignatureWire.signedMagic
        var length=UInt32(header.count).bigEndian
        withUnsafeBytes(of:&length){data.append(contentsOf:$0)}
        data.append(header);data.append(audio);if let cover=cover{data.append(cover)}
        return try VionDeviceSigner.sign(data)
    }
    static func read(_ url:URL)throws->Self {
        let data=try boundedRead(url,limit:maxFile)
        let envelope=try VionSignatureWire.verifyEnvelope(data)
        let end=envelope.payloadEnd
        let count=data[8..<12].reduce(0){($0<<8)|Int($1)}
        guard count>0,count<=maxManifest,count<=end-12 else{throw VionError.invalid("Invalid manifest size.")}
        let m=try JSONDecoder().decode(VionManifest.self,from:data.subdata(in:12..<(12+count)))
        guard m.version==(envelope.signerFingerprint == nil ? 1:2) else{throw VionError.invalid("Header and manifest version do not match.")}
        let audioStart=12+count
        guard (1...maxAudio).contains(m.audioBytes),(0...maxCover).contains(m.coverBytes),
            m.audioBytes<=end-audioStart,m.coverBytes==end-audioStart-m.audioBytes
        else{throw VionError.invalid("Invalid component sizes.")}
        let coverStart=audioStart+m.audioBytes
        let result=Self(manifest:m,audio:data.subdata(in:audioStart..<coverStart),
                        cover:m.coverBytes>0 ? data.subdata(in:coverStart..<end):nil,signerFingerprint:envelope.signerFingerprint)
        try result.validate(checkAudio:true)
        return result
    }
    static func export(track:SavedTrack,audioURL:URL,coverURL:URL?,maps:[EditableMap],
                       lyrics:String,lyricsEdited:Bool,theme:SavedGameTheme?)throws->URL {
        let audio=try boundedRead(audioURL,limit:maxAudio)
        let cover=try coverURL.map{try boundedRead($0,limit:maxCover)}
        let rawExt=audioURL.pathExtension.lowercased()
        let ext=rawExt.isEmpty ? "m4a":rawExt
        let valid=maps.filter{validMap($0,duration:track.duration,fingerprint:track.fingerprint)}
        guard valid.count==maps.count,!valid.isEmpty else{throw VionError.invalid("One or more charts are invalid. Fix them before exporting.")}
        let manifest=VionManifest(title:track.displayTitle,artist:track.artist,fingerprint:track.fingerprint,
            duration:track.duration,bpm:track.bpm,audioExtension:ext,audioBytes:audio.count,
            coverBytes:cover?.count ?? 0,lyrics:lyrics,charts:valid,theme:theme,lyricsEdited:lyricsEdited)
        let data=try Self(manifest:manifest,audio:audio,cover:cover).encoded()
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("VionExports",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        // Keep recently shared files alive while another app is receiving them.
        for url in (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
            if let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate,
               Date().timeIntervalSince(date)>86400 {try? FileManager.default.removeItem(at:url)}
        }
        let folder=directory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let name=String(track.displayTitle.unicodeScalars.map{CharacterSet.alphanumerics.contains($0) || $0==" " || $0=="-" ? String($0):"_"}.joined().prefix(80))
        let url=folder.appendingPathComponent(name.isEmpty ? "Track":name).appendingPathExtension("vion")
        try data.write(to:url,options:.atomic)
        return url
    }
}

private struct VionDraft:Codable {
    var map:EditableMap
    var lyrics:String
    var lyricsEdited:Bool
}
private enum VionDraftStore {
    static let queue=DispatchQueue(label:"MagicTiles.VionDraft",qos:.utility)
    static func key(_ map:EditableMap,engine:ChartEngine)->String {
        "VionDraft-"+map.fingerprint+"-"+engine.rawValue+"-"+map.mode
    }
    static func read(_ key:String)->VionDraft? {
        guard let url=try? LocalProgressStore.url(key),let data=try? VionPackage.boundedRead(url,limit:VionPackage.maxManifest) else{return nil}
        return try? JSONDecoder().decode(VionDraft.self,from:data)
    }
    static func write(_ value:VionDraft,key:String,completion:@escaping (Bool)->Void) {
        queue.async {
            let success:Bool
            do{let data=try JSONEncoder().encode(value);try data.write(to:LocalProgressStore.url(key),options:.atomic);success=true}
            catch{success=false}
            DispatchQueue.main.async{completion(success)}
        }
    }
    static func remove(_ key:String) {
        queue.async{if let url=try? LocalProgressStore.url(key){try? FileManager.default.removeItem(at:url)}}
    }
}
private enum VionWaveform {
    static let cache=NSCache<NSString,NSArray>()
    static func samples(_ url:URL,key:String)throws->[Float] {
        if let hit=cache.object(forKey:key as NSString) as? [NSNumber]{return hit.map(\.floatValue)}
        let file=try AVAudioFile(forReading:url),count=512
        guard file.length>0,let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096) else{return []}
        var bins=[Float](repeating:0,count:count),offset:Int64=0
        while offset<file.length {
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(4096,file.length-offset)))
            let frames=Int(buffer.frameLength)
            guard frames>0,let channels=buffer.floatChannelData else{break}
            for i in stride(from:0,to:frames,by:8) {
                let bin=min(count-1,Int(Double(offset+Int64(i))/Double(file.length)*Double(count)))
                for c in 0..<Int(buffer.format.channelCount){bins[bin]=max(bins[bin],abs(channels[c][i]))}
            }
            offset+=Int64(frames)
        }
        let peak=max(0.001,bins.max() ?? 1)
        bins=bins.map{min(1,$0/peak)}
        cache.countLimit=16;cache.setObject(bins.map{NSNumber(value:$0)} as NSArray,forKey:key as NSString)
        return bins
    }
}

private enum VionTool:String,CaseIterable,Identifiable {
    case select="Select",tap="Tap",hold="Hold",pair="Double tap",slide="Slide",zig="Zigzag"
    case pairHold="Double hold",pairSlide="Double slide",pairZig="Double zigzag"
    case stream="Stream",burst="Burst",erase="Erase"
    var id:String{rawValue}
    var icon:String {
        switch self {
        case .select:return "cursorarrow"
        case .tap:return "rectangle.fill"
        case .hold:return "rectangle.portrait.fill"
        case .pair:return "rectangle.split.2x1.fill"
        case .slide:return "arrow.up.right"
        case .zig:return "waveform.path"
        case .pairHold:return "rectangle.split.2x1"
        case .pairSlide:return "arrow.up.right.square"
        case .pairZig:return "waveform.path.ecg"
        case .stream:return "chart.bar.xaxis"
        case .burst:return "square.grid.2x2"
        case .erase:return "eraser"
        }
    }
    var paired:Bool{self == .pair || self == .pairHold || self == .pairSlide || self == .pairZig}
    var sustained:Bool{[.hold,.slide,.zig,.pairHold,.pairSlide,.pairZig].contains(self)}
    var diagonal:Bool{self == .slide || self == .pairSlide}
    var zigzag:Bool{self == .zig || self == .pairZig}
    static func kind(_ n:Note)->Self {
        if n.isSlide {return n.pathOffsets.count>2 ? (n.chord ? .pairZig:.zig):(n.chord ? .pairSlide:.slide)}
        if n.hold>0{return n.chord ? .pairHold:.hold}
        return n.chord ? .pair:.tap
    }
}
private struct VionChange {
    let before:[Note]
    let after:[Note]
    var oldTempo:[VionTempoPoint]?=nil
    var newTempo:[VionTempoPoint]?=nil
    var oldOrigin:VionProvenance?=nil
    var newOrigin:VionProvenance?=nil
}
private struct VionDrag {
    let startTime:Double
    let original:[Note]
    var preview:[Note]
    let resize:Bool
    var initiallySelected:Bool=false
}
private enum VionTokens {
    static let spacing:CGFloat=8
    static let radius:CGFloat=8
    static let panelRadius:CGFloat=12
    static let target:CGFloat=44
    static let ruler:CGFloat=48
}
struct MapEditor:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft:[Note]
    @State private var origin:VionProvenance
    @State private var tempo:[VionTempoPoint]
    @State private var lyrics:String
    @State private var lyricsEdited=false
    @State private var nextID:Int
    @State private var time=0.0
    @State private var span=4.0
    @State private var snap=8
    @State private var tab=0
    @State private var tool=VionTool.select
    @State private var selected=Set<Int>()
    @State private var multi=false
    @State private var drag:VionDrag?
    @State private var undo:[VionChange]=[]
    @State private var redo:[VionChange]=[]
    @State private var clipboard:[Note]=[]
    @State private var report:ChartReport?
    @State private var revision=0
    @State private var dirty=false
    @State private var message=""
    @State private var draftStatus="Saved"
    @State private var importing=false
    @State private var importLyrics=false
    @State private var exporting=false
    @State private var document=MapFile()
    @State private var preview:AVAudioPlayer?
    @State private var playing=false
    @State private var rate=1.0
    @State private var waveform:[Float]=[]
    @State private var includeTheme=false
    @State private var exportSigner:String?
    @State private var confirmingSigner=false
    @State private var confirmedFingerprint=""
    @State private var trustRevision=0
    @State private var comparisonResult:String?
    @State private var comparing=false
    @State private var shareURL:URL?
    @State private var buildingFile=false
    @State private var tempoSheet=false
    @State private var snapOpen=false
    @State private var rateOpen=false
    @State private var tempoInput="120"
    @State private var bendInput=""
    @State private var resetAlert=false
    @State private var blankAlert=false
    @State private var pinchStartTime:Double?
    @State private var pinchStartSpan:Double?
    @State private var autosave:Task<Void,Never>?
    private let draftKey:String
    private let baselineLyrics:String
    init(game:Game) {
        self.game=game
        let current=game.studioMap
        let initialLyrics=game.studioTrack?.displayLyrics ?? ""
        let key=VionDraftStore.key(current,engine:game.chartEngine)
        draftKey=key;baselineLyrics=initialLyrics
        let recovered=VionDraftStore.read(key).flatMap{value -> VionDraft? in
            guard value.map.fingerprint==current.fingerprint,value.map.mode==current.mode,
                  abs(value.map.duration-current.duration)<0.1,value.map.notes.count<=30000,
                  value.map.notes.allSatisfy({$0.time.isFinite && $0.hold.isFinite && (0...3).contains($0.lane) && $0.pathOffsets.count>=2 && $0.pathOffsets.count<=64 && $0.pathOffsets.allSatisfy{$0.isFinite}}),
                  VionTempoGrid.valid(value.map.tempo ?? [],duration:current.duration) else{return nil}
            return value
        }
        let map=recovered?.map ?? current
        let notes=map.normalized(for:game.difficulty)
        _draft=State(initialValue:notes);_nextID=State(initialValue:notes.count)
        _origin=State(initialValue:map.provenance ?? .unknown)
        _tempo=State(initialValue:map.tempo ?? [])
        _lyrics=State(initialValue:recovered?.lyrics ?? initialLyrics)
        _lyricsEdited=State(initialValue:recovered?.lyricsEdited ?? game.studioTrack?.vionLyricsEdited ?? false)
        _includeTheme=State(initialValue:game.studioTrack?.vionTheme != nil)
        _dirty=State(initialValue:recovered != nil)
        _draftStatus=State(initialValue:recovered != nil ? "Draft recovered":"Saved")
    }
    private var accent:Color{SpectrumStyle.enabled ? SpectrumStyle.accent(ThemeStyle.current.accent):ThemeStyle.current.accent}
    private var bpm:Double{VionTempoGrid.segment(at:time,points:tempo,fallback:game.detectedBPM ?? 120).bpm}
    private var duration:Double{max(0.01,game.duration)}
    private var visibleSpan:Double{min(8,max(1,span))}
    private var map:EditableMap {
        EditableMap(engine:game.chartEngine.rawValue,provenance:origin,tempo:tempo.isEmpty ? nil:tempo,
                    fingerprint:game.currentFingerprint,mode:game.difficulty.rawValue,duration:game.duration,notes:draft)
    }
    private var selectedNotes:[Note]{draft.filter{selected.contains($0.id)}}
    private var valid:Bool{report?.valid == true}
    private var changedMap:Bool{origin.origin=="manual" || origin.wasEdited==true || game.customActive || !undo.isEmpty}
    private var motion:Animation?{reduced ? nil:.spring(response:0.28,dampingFraction:0.82)}
    private var labelTime:String{Self.timestamp(time)}
    static func timestamp(_ seconds:Double)->String {
        let ms=Int((max(0,seconds)*1000).rounded())
        return String(format:"%02d:%02d.%03d",ms/60000,(ms/1000)%60,ms%1000)
    }
    var body:some View {
        VStack(spacing:8) {
            header
            if SpectrumStyle.enabled{
                SpectrumSegments(labels:["Chart","Lyrics","Vion"],icons:[],selected:tab,accent:accent,height:48){tab=$0}.padding(.horizontal,12)
            }else{
                Picker("Studio",selection:$tab){Text("Chart").tag(0);Text("Lyrics").tag(1);Text("Vion").tag(2)}
                    .pickerStyle(.segmented).padding(.horizontal,12)
            }
            if tab==0 {chartPage}
            else if tab==1 {lyricsPage}
            else {exportPage}
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3).padding(.horizontal,12)}
        }
        .padding(.vertical,8).frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(SpectrumStyle.enabled ? SpectrumStyle.base:ThemeStyle.current.screen).tint(accent)
        .onReceive(Timer.publish(every:1.0/60,on:.main,in:.common).autoconnect()){_ in
            if playing,let p=preview {
                if p.isPlaying{time=p.currentTime}else{playing=false}
            }
        }
        .task(id:revision){
            let snapshot=map,mode=game.difficulty
            do{try await Task.sleep(nanoseconds:140_000_000)}catch{return}
            let result=await Task.detached(priority:.userInitiated){
                ChartReport.inspect(snapshot.normalized(for:mode),duration:snapshot.duration,mode:mode,
                                    analysis:MusicAnalysis(events:[],bpm:nil))
            }.value
            if !Task.isCancelled{report=result}
        }
        .task {
            if let track=game.studioTrack,let url=game.audioURL(for:track.id) {
                let samples=await Task.detached(priority:.utility){try? VionWaveform.samples(url,key:track.fingerprint)}.value
                if !Task.isCancelled{waveform=samples ?? []}
            }
        }
        .onChange(of:tab){_ in stopPreview()}
        .onChange(of:lyrics){value in
            if value != baselineLyrics{lyricsEdited=true}
            scheduleDraft()
        }
        .onChange(of:scenePhase){phase in if phase != .active{stopPreview();flushDraft()}}
        .onDisappear{stopPreview();flushDraft()}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.data]){result in importLegacy(result)}
        .fileImporter(isPresented:$importLyrics,allowedContentTypes:[.plainText,.data]){result in
            do{let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
                let bytes=try VionPackage.boundedRead(url,limit:1_000_000)
                guard let text=String(data:bytes,encoding:.utf8) else{throw VionError.invalid("Lyrics must be UTF-8.")}
                lyrics=text;lyricsEdited=true
            }catch{message=error.localizedDescription}
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"MagicTiles.mtmap"){result in
            switch result{case .success:message="Legacy chart exported";case .failure(let e):message=e.localizedDescription}
        }
        .sheet(isPresented:$tempoSheet){
            if SpectrumStyle.enabled{spectrumTempoPage}else{
            NavigationStack{Form{
                Section("Tempo at "+labelTime){TextField("BPM",text:$tempoInput).keyboardType(.decimalPad)
                    Button("Add or replace tempo marker"){setTempo();tempoSheet=false}}
                Section("Tempo markers"){ForEach(tempo.indices,id:\.self){i in HStack{Text(Self.timestamp(tempo[i].time));Spacer();Text(String(format:"%.2f BPM",tempo[i].bpm))
                    Button(role:.destructive){var updated=tempo;updated.remove(at:i);changeTempo(updated)}label:{Image(systemName:"trash")}}}}
            }.navigationTitle("Tempo").toolbar{ToolbarItem(placement:.cancellationAction){Button("Done"){tempoSheet=false}}}}
            }
        }
        .alert("Confirm author fingerprint",isPresented:$confirmingSigner){
            TextField("64 hex characters",text:$confirmedFingerprint).autocapitalization(.none).disableAutocorrection(true)
            Button("Trust key"){
                if let signer=game.studioTrack?.vionSignerFingerprint,
                    VionSignerTrust.trust(signer,confirmed:confirmedFingerprint){
                    trustRevision+=1;message="Author key trusted on this device."
                }else{message="Fingerprint does not match. Key was not trusted."}
                confirmedFingerprint=""
            }
            Button("Cancel",role:.cancel){confirmedFingerprint=""}
        }message:{Text("Get the full fingerprint from the author through a separate trusted channel. Do not copy it from the received file to confirm itself.")}
        .alert("Create a blank chart?",isPresented:$blankAlert){
            Button("Create",role:.destructive){
                let previous=origin
                let manual=VionProvenance(origin:"manual",engine:nil,wasEdited:false,editCount:0)
                commit(.init(before:draft,after:[],oldTempo:tempo,newTempo:tempo,oldOrigin:previous,newOrigin:manual))
                selected=[];message="Blank chart created. Add tiles before saving."
            }
            Button("Cancel",role:.cancel){}
        }message:{Text("The current draft is replaced; Undo restores it. Your library is unchanged until Save.")}
        .alert("Restore original chart?",isPresented:$resetAlert){
            Button("Restore",role:.destructive){
                game.resetCustomMap();draft=game.originalMap;origin = .generated(game.chartEngine);tempo=[];nextID=draft.count
                undo=[];redo=[];selected=[];revision+=1;scheduleDraft()
            }
            Button("Cancel",role:.cancel){}
        }message:{Text("The saved custom chart for this difficulty will be removed.")}
    }
    private var header:some View {
        HStack(spacing:8){
            Button{stopPreview();flushDraft();dismiss()}label:{Image(systemName:"chevron.left").font(.system(size:20,weight:.semibold)).frame(width:44,height:44)}.accessibilityLabel("Close Studio")
            VStack(alignment:.leading,spacing:4){
                Text(SpectrumStyle.enabled ? "VION STUDIO":"Studio").font(.custom("AvenirNext-Heavy",size:24)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                Text(game.title+" · "+game.difficulty.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength:4)
            if SpectrumStyle.enabled{
                Button{save()}label:{Text("SAVE").font(.subheadline.weight(.heavy)).italic().frame(width:66,height:44).foregroundStyle(SpectrumStyle.ink(accent)).background(SpectrumSlant(left:0,right:0.2).fill(accent))}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(!dirty || !valid).opacity(dirty && valid ? 1:0.4)
            }else{Button("Save"){save()}.font(.subheadline.bold()).buttonStyle(.borderedProminent).controlSize(.large).disabled(!dirty || !valid)}
        }.padding(.horizontal,12)
    }
    private var spectrumTempoPage:some View{
        VStack(spacing:0){
            SpectrumPageHeader(title:"TEMPO",accent:accent,back:{tempoSheet=false})
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    Text("TEMPO AT "+labelTime).font(.headline.weight(.heavy)).italic()
                    VStack(alignment:.leading,spacing:6){
                        Text("BPM").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                        TextField("BPM",text:$tempoInput).keyboardType(.decimalPad).frame(minHeight:44)
                    }.padding(12).background(SpectrumStyle.surface)
                    Button{setTempo();tempoSheet=false}label:{SpectrumReadyLabel(title:"ADD OR REPLACE MARKER",accent:accent,animateOnAppear:false)}
                        .buttonStyle(MenuMotionButtonStyle())
                        .disabled(!(Double(tempoInput.replacingOccurrences(of:",",with:".")).map{(20...400).contains($0)} ?? false))
                    Text("TEMPO MARKERS").font(.headline.weight(.heavy)).italic()
                    ForEach(tempo.indices,id:\.self){i in
                        HStack{
                            Text(Self.timestamp(tempo[i].time)).font(.caption.monospacedDigit())
                            Spacer()
                            Text(String(format:"%.2f BPM",tempo[i].bpm)).font(.subheadline.bold())
                            Button(role:.destructive){var updated=tempo;updated.remove(at:i);changeTempo(updated)}label:{SpectrumIcon(symbol:"trash",size:18).frame(width:44,height:44)}
                                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Delete tempo marker")
                        }.padding(.leading,12).background(SpectrumStyle.surface)
                    }
                    if tempo.isEmpty{Text("No custom tempo markers.").font(.caption).foregroundStyle(.secondary)}
                    Button{tempoSheet=false}label:{SpectrumReadyLabel(title:"DONE",accent:accent,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
                }.padding(16)
            }
        }.background(SpectrumStyle.base.ignoresSafeArea())
    }
    private var chartPage:some View {
        VStack(spacing:8){
            transport
            waveformView
            HStack(spacing:4){
                if SpectrumStyle.enabled{
                    Button{withAnimation(motion){snapOpen.toggle();rateOpen=false}}label:{
                        HStack(spacing:4){SpectrumIcon(symbol:"grid",size:16);Text(snap==0 ? "Free":"1/\(snap)").font(.caption.bold());SpectrumIcon(symbol:"chevron.down",size:12)}
                            .padding(.horizontal,8).frame(minHeight:44).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                }else{Menu{
                    ForEach([4,8,16,32,0],id:\.self){v in Button(v==0 ? "Free":"1/\(v)"){snap=v}}
                }label:{Label(snap==0 ? "Free":"1/\(snap)",systemImage:"grid").font(.subheadline).frame(minHeight:44)}}
                Button{tempoInput=String(format:"%.1f",bpm);tempoSheet=true}label:{Text(String(format:"%.0f BPM",bpm)).font(.caption.bold()).frame(minHeight:44)}
                Spacer()
                icon("arrow.uturn.backward","Undo"){undoChange()}.disabled(undo.isEmpty).keyboardShortcut("z",modifiers:.command)
                icon("arrow.uturn.forward","Redo"){redoChange()}.disabled(redo.isEmpty).keyboardShortcut("z",modifiers:[.command,.shift])
                Menu{
                    Button("Zoom in"){span=max(1,span/1.5)}
                    Button("Zoom out"){span=min(8,span*1.5)}
                    Button("Reset zoom"){span=4}
                    Divider()
                    Button("Import legacy chart"){importing=true}
                    Button("Export legacy chart"){exportLegacy()}
                    Button("Blank chart",role:.destructive){blankAlert=true}
                    Button("Restore original chart",role:.destructive){resetAlert=true}
                }label:{Image(systemName:"ellipsis.circle").font(.system(size:20)).frame(width:44,height:44)}
                .accessibilityLabel("More chart actions")
            }.padding(.horizontal,12)
            if SpectrumStyle.enabled && snapOpen{
                SpectrumChoiceList(options:["1/4","1/8","1/16","1/32","Free"],selected:[4,8,16,32,0].firstIndex(of:snap) ?? 1,accent:accent){i in
                    withAnimation(motion){snap=[4,8,16,32,0][i];snapOpen=false}
                }.padding(.horizontal,12)
            }
            if horizontalSize == .regular {
                HStack(spacing:12){board; if !selected.isEmpty{inspector.frame(width:280)}}
            }else{
                board
                if !selected.isEmpty{inspector.transition(.move(edge:.bottom).combined(with:.opacity))}
            }
            HStack(spacing:8){
                Image(systemName:valid ? "checkmark.circle.fill":"exclamationmark.triangle")
                    .foregroundStyle(valid ? Color.green:Color.orange)
                Text(report == nil ? "Checking chart":valid ? "Playable":report?.issues.first ?? "Check chart").font(.caption).lineLimit(1)
                Spacer()
                Text("\(draft.count) tiles").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(draftStatus).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal,12)
            toolBar
        }.frame(maxHeight:.infinity)
    }
    private var transport:some View {
        VStack(spacing:4){
        transportRow
        if SpectrumStyle.enabled && rateOpen{
            SpectrumChoiceList(options:["0.5×","0.75×","1×"],selected:[0.5,0.75,1.0].firstIndex(of:rate) ?? 2,accent:accent){i in
                let v=[0.5,0.75,1.0][i];rate=v;preview?.rate=Float(v)
                withAnimation(motion){rateOpen=false}
            }.padding(.horizontal,12).transition(.opacity)
        }
        }
    }
    private var transportRow:some View{
        HStack(spacing:8){
            Button{togglePreview()}label:{
                Image(systemName:playing ? "pause.fill":"play.fill").font(.system(size:18,weight:.semibold)).frame(width:44,height:44)
                    .foregroundStyle(SpectrumStyle.enabled ? SpectrumStyle.ink(accent):accent)
                    .background{
                        if SpectrumStyle.enabled{SpectrumSlant(left:0,right:0.18).fill(accent)}
                        else{RoundedRectangle(cornerRadius:8).fill(accent.opacity(0.20))}
                    }
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(playing ? "Pause audio":"Play audio")
            VStack(alignment:.leading,spacing:2){Text(labelTime).font(.headline.monospacedDigit());Text(Self.timestamp(game.duration)).font(.caption2).foregroundStyle(.secondary)}
            Spacer()
            if SpectrumStyle.enabled{
                Button{withAnimation(motion){rateOpen.toggle();snapOpen=false}}label:{
                    HStack(spacing:3){Text(String(format:"%.2g×",rate)).font(.caption.bold());SpectrumIcon(symbol:"chevron.down",size:12)}
                        .padding(.horizontal,6).frame(minHeight:44).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle())
            }else{Menu{ForEach([0.5,0.75,1.0],id:\.self){v in Button(String(format:"%.2g×",v)){rate=v;preview?.rate=Float(v)}}}
            label:{Text(String(format:"%.2g×",rate)).font(.subheadline.bold()).frame(minWidth:44,minHeight:44)}}
            icon("backward.end","Back 50 milliseconds"){seek(time-0.05)}
            icon("forward.end","Forward 50 milliseconds"){seek(time+0.05)}
        }.padding(.horizontal,12)
    }
    private var waveformView:some View {
        GeometryReader{geo in
            Canvas{ctx,size in
                let width=size.width,mid=size.height/2
                for (i,p) in waveform.enumerated() {
                    let x=CGFloat(i)/CGFloat(max(1,waveform.count))*width,h=max(1,CGFloat(p)*mid)
                    ctx.fill(Path(CGRect(x:x,y:mid-h,width:max(1,width/CGFloat(max(1,waveform.count))-0.5),height:h*2)),with:.color(Double(i)/Double(max(1,waveform.count))<=time/duration ? accent:.secondary.opacity(0.55)))
                }
                let x=CGFloat(time/duration)*width
                ctx.fill(Path(CGRect(x:x,y:0,width:2,height:size.height)),with:.color(.white))
            }.background(SpectrumStyle.enabled ? SpectrumStyle.surface:ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:8))
                .gesture(DragGesture(minimumDistance:0).onChanged{seek(Double($0.location.x/max(1,geo.size.width))*duration)})
                .accessibilityLabel("Song waveform").accessibilityValue(labelTime)
                .accessibilityAdjustableAction{direction in
                    switch direction{case .increment:seek(time+1);case .decrement:seek(time-1);@unknown default:break}
                }
        }.frame(height:44).padding(.horizontal,12)
    }
    private var board:some View {
        GeometryReader{geo in
            let size=geo.size
            zoomableBoard(size)
                .accessibilityLabel("Four lane chart").accessibilityValue("\(labelTime), \(selected.count) selected")
                .accessibilityAdjustableAction{direction in switch direction{case .increment:seek(time+0.25);case .decrement:seek(time-0.25);@unknown default:break}}
                .accessibilityAction(named:Text("Select next tile")){selectNext()}
                .accessibilityAction(named:Text("Add tile at playhead")){if tool == .select || tool == .erase{choose(.tap)};add(at:time,lane:0)}
                .accessibilityAction(named:Text("Delete selected tiles")){deleteSelection()}
        }.frame(minHeight:160,maxHeight:.infinity).padding(.horizontal,12)
    }
    private func baseBoard(_ size:CGSize)->some View {
        Canvas{ctx,sz in drawBoard(ctx,sz)}
            .background(SpectrumStyle.enabled ? SpectrumStyle.surface:ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:8))
            .clipShape(RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:8))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged{updateDrag($0,size:size)}.onEnded{endDrag($0,size:size)})
            .contextMenu{
                Button("Copy",action:copySelection).disabled(selected.isEmpty)
                Button("Paste at playhead",action:paste).disabled(clipboard.isEmpty)
                Button("Mirror",action:mirror).disabled(selected.isEmpty)
                Button("Delete",role:.destructive,action:deleteSelection).disabled(selected.isEmpty)
            }
    }
    @ViewBuilder private func zoomableBoard(_ size:CGSize)->some View {
        if #available(iOS 17.0, *) {
            baseBoard(size).simultaneousGesture(MagnifyGesture()
                .onChanged{value in updatePinch(Double(value.magnification),anchor:Double(value.startAnchor.y))}
                .onEnded{_ in pinchStartTime=nil;pinchStartSpan=nil;drag=nil})
        }else{
            baseBoard(size).simultaneousGesture(MagnificationGesture()
                .onChanged{value in updatePinch(Double(value),anchor:TileRules.hitY)}
                .onEnded{_ in pinchStartTime=nil;pinchStartSpan=nil;drag=nil})
        }
    }
    private func updatePinch(_ factor:Double,anchor:Double){
        if pinchStartSpan==nil{stopPreview();pinchStartTime=time;pinchStartSpan=span;drag=nil}
        guard let initial=pinchStartSpan,let clock=pinchStartTime else{return}
        let newSpan=min(8,max(1,initial/max(0.1,factor)))
        span=newSpan;seek(clock+(TileRules.hitY-anchor)*(initial-newSpan))
    }
    private func y(_ t:Double,_ size:CGSize)->CGFloat {
        size.height*CGFloat(TileRules.hitY)-CGFloat((t-time)/visibleSpan)*size.height
    }
    private func timeAt(_ y:CGFloat,_ size:CGSize)->Double {
        time+Double((size.height*CGFloat(TileRules.hitY)-y)/max(1,size.height))*visibleSpan
    }
    private func laneWidth(_ size:CGSize)->CGFloat{max(1,(size.width-VionTokens.ruler)/4)}
    private func rect(_ n:Note,_ size:CGSize)->CGRect {
        let scale=size.height/CGFloat(visibleSpan),w=laneWidth(size)
        let base=max(10,CGFloat(n.height/max(0.01,n.scrollSpeed))*scale),center=y(n.time,size)
        return CGRect(x:VionTokens.ruler+CGFloat(n.lane)*w+1,y:center-base/2-CGFloat(n.hold)*scale,
                      width:max(1,w-2),height:base+CGFloat(n.hold)*scale)
    }
    private func drawBoard(_ ctx:GraphicsContext,_ size:CGSize){
        let w=laneWidth(size),left=VionTokens.ruler
        for lane in 0...4{
            let x=left+CGFloat(lane)*w
            ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.secondary.opacity(0.35)))
        }
        let low=max(0,timeAt(size.height,size)),high=min(duration,timeAt(0,size))
        let division=snap==0 ? 8:snap
        let segments=[VionTempoPoint(time:0,bpm:VionTempoGrid.segment(at:0,points:tempo,fallback:game.detectedBPM ?? 120).bpm)]+tempo.filter{$0.time>0}
        for (i,p) in segments.enumerated() {
            let end=i+1<segments.count ? segments[i+1].time:duration
            guard end>=low,p.time<=high else{continue}
            let step=240/p.bpm/Double(division)
            let first=max(0,Int(ceil((low-p.time)/step-0.00001)))
            let last=min(first+512,Int(floor((min(high,end)-p.time)/step+0.00001)))
            guard last>=first else{continue}
            for k in first...last {
                let major=k%max(1,division/4)==0,t=p.time+Double(k)*step
                if !major && size.height*CGFloat(step/visibleSpan)<8{continue}
                let yy=y(t,size)
                ctx.fill(Path(CGRect(x:left,y:yy,width:max(1,size.width-left),height:1)),with:.color(.secondary.opacity(major ? 0.38:0.14)))
                if major && size.height*CGFloat((60/p.bpm)/visibleSpan)>18 {
                    ctx.draw(Text(String(format:"%.2f",t)).font(.system(size:9,design:.monospaced)).foregroundColor(.secondary),
                             at:CGPoint(x:left-4,y:yy),anchor:.trailing)
                }
            }
        }
        let moving=Set(drag?.original.map(\.id) ?? [])
        let visible=TileRules.visible(draft,at:time).filter{!moving.contains($0.id)}+(drag?.preview ?? [])
        for n in visible {
            let r=rect(n,size)
            guard r.maxY>=0,r.minY<=size.height else{continue}
            if n.isSlide {RhythmPolish.slide(context:ctx,rect:r,note:n,done:false,hold:nil,screenHeight:size.height)}
            else{RhythmPolish.tile(context:ctx,rect:r,done:false,long:n.hold>0)}
            if n.chord{RhythmPolish.chordAccent(context:ctx,rect:r,pressed:false)}
            if selected.contains(n.id) {
                if n.isSlide{
                    var path=Path()
                    for (i,offset) in n.pathOffsets.enumerated(){
                        let p=CGPoint(x:r.midX+CGFloat(offset)*r.width,y:r.maxY-r.height*CGFloat(i)/CGFloat(n.pathOffsets.count-1))
                        if i==0{path.move(to:p)}else{path.addLine(to:p)}
                        ctx.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.white))
                    }
                    ctx.stroke(path,with:.color(accent),lineWidth:3)
                }else{ctx.stroke(Path(r.insetBy(dx:1,dy:1)),with:.color(accent),lineWidth:3)}
                if n.hold>0{
                    let x=r.midX+CGFloat(n.pathOffsets.last ?? 0)*r.width
                    ctx.fill(Path(roundedRect:CGRect(x:x-14,y:r.minY-4,width:28,height:8),cornerRadius:4),with:.color(.white))
                }
            }
        }
        let yy=size.height*CGFloat(TileRules.hitY)
        ctx.fill(Path(CGRect(x:left,y:yy,width:max(1,size.width-left),height:2)),with:.color(accent))
        ctx.draw(Text(labelTime).font(.system(size:8,weight:.semibold,design:.monospaced)).foregroundColor(accent),at:CGPoint(x:left-2,y:yy-8),anchor:.trailing)
    }
    private func hit(_ point:CGPoint,size:CGSize)->Note? {
        TileRules.visible(draft,at:time).reversed().first{n in
            let r=rect(n,size)
            guard point.y>=r.minY-6,point.y<=r.maxY+6 else{return false}
            let f=Double(min(1,max(0,(r.maxY-point.y)/max(1,r.height))))
            let x=r.midX+CGFloat(TileRules.pathOffset(n,fraction:f))*r.width
            return abs(point.x-x)<=r.width/2
        }
    }
    private func group(_ note:Note)->Set<Int> {
        note.chord ? Set(draft.filter{$0.chord && abs($0.time-note.time)<0.000001}.map(\.id)):[note.id]
    }
    private func updateDrag(_ value:DragGesture.Value,size:CGSize){
        guard pinchStartSpan==nil else{return}
        if tool != .select {
            if drag==nil {stopPreview();drag=VionDrag(startTime:time,original:[],preview:[],resize:false)}
            if let d=drag,abs(value.translation.height)>4{seek(d.startTime+Double(value.translation.height/max(1,size.height))*visibleSpan)}
            return
        }
        if drag==nil {
            stopPreview()
            if let n=hit(value.startLocation,size:size) {
                let previouslySelected=selected.contains(n.id)
                if !previouslySelected {
                    if multi{selected.formUnion(group(n))}else{selected=group(n)}
                    haptic()
                }
                let original=selectedNotes
                let resize=n.hold>0 && abs(value.startLocation.y-rect(n,size).minY)<12 && original.allSatisfy{$0.hold>0}
                drag=VionDrag(startTime:time,original:original,preview:original,resize:resize,initiallySelected:previouslySelected)
            }else{drag=VionDrag(startTime:time,original:[],preview:[],resize:false)}
        }
        guard var current=drag else{return}
        let dy=Double(value.translation.height/max(1,size.height))*visibleSpan
        if current.original.isEmpty {
            if abs(value.translation.height)>4{seek(current.startTime+dy)}
            return
        }
        guard hypot(value.translation.width,value.translation.height)>4 else{return}
        if current.resize {
            let maxDelta=current.original.map{duration-$0.time-$0.hold}.min() ?? 0
            let minDelta=current.original.map{0.12-$0.hold}.max() ?? 0
            let delta=min(maxDelta,max(minDelta,-dy))
            current.preview=current.original.map{n in var copy=n;copy.hold+=delta;return copy}
        }else{
            let first=current.original.map(\.time).min() ?? time,last=current.original.map{$0.time+$0.hold}.max() ?? time
            let desired=snapped(first-dy)-first,dt=min(duration-last,max(-first,desired))
            let minLane=current.original.flatMap{n in n.pathOffsets.map{Double(n.lane)+$0}}.min() ?? 0
            let maxLane=current.original.flatMap{n in n.pathOffsets.map{Double(n.lane)+$0}}.max() ?? 3
            let dx=Int((value.translation.width/laneWidth(size)).rounded())
            let dl=min(Int(floor(3-maxLane)),max(Int(ceil(-minLane)),dx))
            current.preview=current.original.map{relocate($0,time:$0.time+dt,lane:$0.lane+dl)}
        }
        drag=current
    }
    private func endDrag(_ value:DragGesture.Value,size:CGSize){
        let moved=hypot(value.translation.width,value.translation.height)>4
        defer{drag=nil}
        guard pinchStartSpan==nil else{return}
        if tool == .select {
            if moved,let current=drag,!current.original.isEmpty {
                if zip(current.original,current.preview).contains(where:{$0.0.time != $0.1.time || $0.0.lane != $0.1.lane || $0.0.hold != $0.1.hold}){
                    commit(.init(before:current.original,after:current.preview))
                }
            }else if !moved {
                if let n=hit(value.location,size:size) {
                    // A second tap in multi-select removes the group.
                    let ids=group(n)
                    if multi && ids.isSubset(of:selected) && drag?.initiallySelected == true{
                        selected.subtract(ids)
                    }else if multi{selected.formUnion(ids)}
                    else{selected=ids}
                    bendInput=n.pathOffsets.map{String(format:"%.2g",$0)}.joined(separator:", ")
                }else{withAnimation(motion){selected=[]}}
            }
            return
        }
        guard !moved,value.location.x>=VionTokens.ruler else{return}
        if tool == .erase {
            if let n=hit(value.location,size:size){let ids=group(n);commit(.init(before:draft.filter{ids.contains($0.id)},after:[]));selected=[]}
        }else{
            if let n=hit(value.location,size:size){selected=group(n);bendInput=n.pathOffsets.map{String(format:"%.2g",$0)}.joined(separator:", ");choose(.select);return}
            let lane=min(3,max(0,Int((value.location.x-VionTokens.ruler)/laneWidth(size))))
            add(at:timeAt(value.location.y,size),lane:lane)
        }
    }
    private func relocate(_ n:Note,time:Double,lane:Int)->Note {
        Note(id:n.id,time:time,lane:lane,hold:n.hold,chord:n.chord,slide:n.slide,scrollSpeed:n.scrollSpeed,bends:n.bends,height:n.height)
    }
    private func snapped(_ value:Double)->Double {
        min(duration,max(0,VionTempoGrid.snap(value,division:snap,points:tempo,fallback:game.detectedBPM ?? 120)))
    }
    private func newNote(_ time:Double,_ lane:Int,hold:Double=0,chord:Bool=false,bends:[Double]=[])->Note {
        defer{nextID+=1}
        return Note(id:nextID,time:time,lane:lane,hold:hold,chord:chord,scrollSpeed:game.difficulty.scrollSpeed,bends:bends,height:TileRules.tileHeight)
    }
    private func add(at raw:Double,lane:Int){
        guard tool != .erase,tool != .select,draft.count<29990 else{return}
        stopPreview()
        let at=snapped(raw),lanes=tool.paired ? [lane%2,lane%2+2]:[lane]
        let direction:Double=lanes.last==3 ? -1:1
        let bends:[Double]=tool.zigzag ? [0,direction,0,direction]:tool.diagonal ? [0,direction]:[]
        var added:[Note]=[]
        if tool == .stream || tool == .burst {
            let step=240/bpm/Double(snap==0 ? 16:snap),gap=max(step,game.difficulty.minimumGap+0.001)
            let spacing=ceil(gap/step)*step
            for i in 0..<(tool == .stream ? 8:4) where at+Double(i)*spacing<duration {
                added.append(newNote(at+Double(i)*spacing,(lane+i)%4))
            }
        }else{
            let hold=tool.sustained ? min(tool.zigzag ? 0.9:0.6,duration-at):0
            guard at<duration,(!tool.sustained || hold>=0.12) else{return}
            for l in lanes{added.append(newNote(at,l,hold:hold,chord:tool.paired,bends:bends))}
        }
        guard !added.isEmpty else{return}
        commit(.init(before:[],after:added));selected=Set(added.map(\.id))
        bendInput=bends.map{String(format:"%.2g",$0)}.joined(separator:", ")
    }
    private var toolBar:some View{
        HStack(spacing:4){
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:4){ForEach([VionTool.select,.tap,.hold,.pair,.slide,.zig,.erase]){item in toolButton(item)}}
            }
            Menu {
                ForEach([VionTool.pairHold,.pairSlide,.pairZig,.stream,.burst]){item in Button{choose(item)}label:{Label(item.rawValue,systemImage:item.icon)}}
                Divider()
                Button{multi.toggle();choose(.select)}label:{Label(multi ? "Single selection":"Multiple selection",systemImage:"selection.pin.in.out")}
                Button{copySelection()}label:{Label("Copy",systemImage:"doc.on.doc")}.disabled(selected.isEmpty)
                Button{paste()}label:{Label("Paste at playhead",systemImage:"doc.on.clipboard")}.disabled(clipboard.isEmpty)
                Button{mirror()}label:{Label("Mirror",systemImage:"arrow.left.and.right")}.disabled(selected.isEmpty)
                Button(role:.destructive){deleteSelection()}label:{Label("Delete",systemImage:"trash")}.disabled(selected.isEmpty)
            }label:{VStack(spacing:4){Image(systemName:[VionTool.pairHold,.pairSlide,.pairZig,.stream,.burst].contains(tool) ? tool.icon:"ellipsis").font(.system(size:20));Text([VionTool.pairHold,.pairSlide,.pairZig,.stream,.burst].contains(tool) ? tool.rawValue:"More").font(.caption2).lineLimit(1)}.frame(minWidth:48,minHeight:52)}
            .accessibilityLabel("All tools and selection actions")
        }.padding(.horizontal,12).padding(.top,4)
    }
    private func choose(_ item:VionTool){withAnimation(motion){tool=item};haptic()}
    private func toolButton(_ item:VionTool)->some View {
        Button{choose(item)}label:{
            VStack(spacing:4){Image(systemName:item.icon).font(.system(size:20));Text(item.rawValue).font(.caption2).lineLimit(1)}
                .frame(minWidth:56,minHeight:52)
                .background(tool==item ? accent.opacity(0.23):Color.clear,in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:8))
                .overlay(alignment:.bottom){if tool==item{Capsule().fill(accent).frame(width:24,height:2)}}
        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(tool==item ? .isSelected:[])
    }
    private var inspector:some View {
        VStack(alignment:.leading,spacing:4){
            HStack{
                Text(selected.count==1 ? selectedNotes.first.map{VionTool.kind($0).rawValue} ?? "Selection":"\(selected.count) tiles").font(.subheadline.bold())
                Spacer()
                Button{multi.toggle()}label:{Image(systemName:multi ? "checkmark.square.fill":"checkmark.square").frame(width:44,height:44)}.accessibilityLabel("Multiple selection")
                icon("chevron.down","Close inspector"){withAnimation(motion){selected=[]}}
            }
            if let n=selectedNotes.first{
                HStack{
                    Text(Self.timestamp(n.time)).font(.caption.monospacedDigit())
                    Spacer();Text("Lane \(n.lane+1)").font(.caption)
                    if n.hold>0{Spacer();Text(String(format:"%.2f s",n.hold)).font(.caption.monospacedDigit())}
                }.foregroundStyle(.secondary)
                if selectedNotes.allSatisfy({$0.hold>0}) {
                    HStack{
                        Text("Length").font(.caption)
                        icon("minus","Shorten"){resizeSelection(-0.05)}
                        icon("plus","Lengthen"){resizeSelection(0.05)}
                        Spacer()
                        if n.isSlide{
                            Menu("Path"){
                                Button("Add bend"){changeBends(append:true)}
                                Button("Remove bend"){changeBends(append:false)}
                                Button("Reverse path"){mirror()}
                            }
                        }
                    }
                    if n.isSlide {
                        HStack{
                            TextField("Offsets: 0, 1, 0",text:$bendInput).font(.caption).textFieldStyle(.roundedBorder)
                            Button("Apply"){applyBendInput()}.frame(minHeight:44)
                        }
                    }
                }
            }
            HStack{
                icon("doc.on.doc","Copy selection"){copySelection()}.keyboardShortcut("c",modifiers:.command)
                icon("doc.on.clipboard","Paste at playhead"){paste()}.disabled(clipboard.isEmpty).keyboardShortcut("v",modifiers:.command)
                icon("arrow.left.and.right","Mirror selection"){mirror()}
                Spacer()
                icon("trash","Delete selection"){deleteSelection()}.foregroundStyle(.red)
            }
        }.padding(.horizontal,12).padding(.vertical,4).background(SpectrumStyle.enabled ? SpectrumStyle.surface:ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:12)).padding(.horizontal,12)
    }
    private func icon(_ symbol:String,_ title:String,action:@escaping ()->Void)->some View {
        Button(action:action){Image(systemName:symbol).font(.system(size:18,weight:.medium)).frame(width:44,height:44)}
            .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(title)
    }
    private func selectNext(){
        if let note=draft.first(where:{$0.time>time+0.0001}){seek(note.time);selected=group(note)}
    }
    private func copySelection(){clipboard=selectedNotes;if !clipboard.isEmpty{message="Copied \(clipboard.count) tiles";haptic()}}
    private func paste(){
        guard !clipboard.isEmpty,draft.count+clipboard.count<=30000 else{return}
        let start=clipboard.map(\.time).min() ?? 0,at=snapped(time)
        guard clipboard.allSatisfy({at+$0.time-start+$0.hold<=duration}) else{message="Selection would exceed the song.";return}
        let copies=clipboard.map{n -> Note in
            defer{nextID+=1}
            return Note(id:nextID,time:at+n.time-start,lane:n.lane,hold:n.hold,chord:n.chord,slide:n.slide,scrollSpeed:n.scrollSpeed,bends:n.bends,height:n.height)
        }
        commit(.init(before:[],after:copies));selected=Set(copies.map(\.id))
    }
    private func deleteSelection(){let before=selectedNotes;guard !before.isEmpty else{return};commit(.init(before:before,after:[]));selected=[]}
    private func mirror(){
        let before=selectedNotes;guard !before.isEmpty else{return}
        let after=before.map{n -> Note in var copy=relocate(n,time:n.time,lane:3-n.lane);copy.slide = -n.slide;copy.bends=n.bends.map{-$0};return copy}
        commit(.init(before:before,after:after))
        bendInput=after.first?.pathOffsets.map{String(format:"%.2g",$0)}.joined(separator:", ") ?? ""
    }
    private func resizeSelection(_ delta:Double){
        let before=selectedNotes;guard !before.isEmpty,before.allSatisfy({$0.hold>0 && $0.hold+delta>=0.12 && $0.time+$0.hold+delta<=duration}) else{return}
        commit(.init(before:before,after:before.map{var n=$0;n.hold+=delta;return n}))
    }
    private func changeBends(append:Bool){
        guard let n=selectedNotes.first,n.isSlide else{return}
        var offsets=n.pathOffsets
        if append,offsets.count<64 {offsets.append(offsets[offsets.count-2])}
        else if !append,offsets.count>2{offsets.removeLast()}else{return}
        bendInput=offsets.map{String(format:"%.2g",$0)}.joined(separator:", ");applyBendInput()
    }
    private func applyBendInput(){
        let parts=bendInput.split(separator:",").map{Double($0.trimmingCharacters(in:.whitespacesAndNewlines))}
        let offsets=parts.compactMap{$0},before=selectedNotes
        guard parts.count==offsets.count,(2...64).contains(offsets.count),offsets.first==0,
              offsets.allSatisfy({$0.isFinite}),offsets.contains(where:{$0 != 0}),
              !before.isEmpty,before.allSatisfy({n in n.hold>0 && offsets.allSatisfy{(0...3).contains(Double(n.lane)+$0)}})
        else{message="Path must start at 0 and remain inside all selected lanes.";return}
        commit(.init(before:before,after:before.map{var n=$0;n.slide=0;n.bends=offsets;return n}))
    }
    private func setTempo(){
        guard let value=Double(tempoInput.replacingOccurrences(of:",",with:".")),(20...400).contains(value) else{message="BPM must be between 20 and 400.";return}
        var updated=tempo.filter{abs($0.time-time)>0.001};updated.append(.init(time:time,bpm:value));updated.sort{$0.time<$1.time}
        changeTempo(updated)
    }
    private func changeTempo(_ updated:[VionTempoPoint]){
        guard VionTempoGrid.valid(updated,duration:duration) else{return}
        commit(.init(before:[],after:[],oldTempo:tempo,newTempo:updated))
    }
    private func replace(_ before:[Note],with after:[Note]){
        let ids=Set(before.map(\.id));draft.removeAll{ids.contains($0.id)};draft.append(contentsOf:after)
        draft.sort{a,b in a.time==b.time ? a.lane<b.lane:a.time<b.time}
    }
    private func commit(_ change:VionChange){
        replace(change.before,with:change.after);if let value=change.newTempo{tempo=value}
        undo.append(change);if undo.count>100{undo.removeFirst()};redo=[]
        if let source=change.newOrigin{origin=source;report=nil;revision+=1;scheduleDraft();haptic()}
        else{markEdited()}
    }
    private func undoChange(){
        guard let change=undo.popLast() else{return}
        replace(change.after,with:change.before);if let value=change.oldTempo{tempo=value};if let source=change.oldOrigin{origin=source}
        redo.append(change);selected=[];markEdited()
    }
    private func redoChange(){
        guard let change=redo.popLast() else{return}
        replace(change.before,with:change.after);if let value=change.newTempo{tempo=value};if let source=change.newOrigin{origin=source}
        undo.append(change);selected=[];markEdited()
    }
    private func markEdited(){origin.recordEdit();report=nil;revision+=1;comparisonResult=nil;shareURL=nil;scheduleDraft();haptic()}
    private func haptic(){if GamePreferences.vibration>0{UISelectionFeedbackGenerator().selectionChanged()}}
    private func seek(_ value:Double){time=min(duration,max(0,value));preview?.currentTime=time}
    private func togglePreview(){
        if playing{stopPreview();return}
        if preview==nil{preview=game.editorPlayer();preview?.enableRate=true;preview?.prepareToPlay()}
        guard let p=preview else{message="Audio unavailable";return}
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
        try? AVAudioSession.sharedInstance().setActive(true)
        p.rate=Float(rate);p.currentTime=time;playing=p.play()
    }
    private func stopPreview(){preview?.pause();playing=false}
    private func scheduleDraft(){
        dirty=true;shareURL=nil;draftStatus="Saving…";autosave?.cancel()
        autosave=Task { @MainActor in
            do{try await Task.sleep(nanoseconds:1_500_000_000)}catch{return}
            if !Task.isCancelled{flushDraft()}
        }
    }
    private func flushDraft(){
        autosave?.cancel();autosave=nil
        guard dirty else{return}
        let value=VionDraft(map:map,lyrics:lyrics,lyricsEdited:lyricsEdited)
        VionDraftStore.write(value,key:draftKey){ok in draftStatus=ok ? "Draft saved":"Draft failed"}
    }
    private func save(){
        stopPreview()
        guard valid else{message="Resolve chart issues before saving.";return}
        if changedMap {
            let result=game.saveCustomMap(map)
            guard result=="Saved" else{message=result;return}
        }
        if let track=game.studioTrack,lyrics != track.displayLyrics {
            let result=game.saveStudioLyrics(track.id,lyrics:lyrics)
            guard result.isEmpty else{message=result;return}
        }
        autosave?.cancel();autosave=nil;dirty=false;VionDraftStore.remove(draftKey)
        draftStatus="Saved";message="Saved to library"
    }
    private var lyricsPage:some View {
        VStack(alignment:.leading,spacing:8){
            transport
            waveformView
            HStack{Text("Timed lyrics").font(.headline);Spacer();Button("Import LRC"){importLyrics=true}.frame(minHeight:44)}
            .padding(.horizontal,12)
            Text("Edit LRC line and enhanced word timestamps. The existing lyric engine reads the original timing syntax.").font(.caption).foregroundStyle(.secondary).padding(.horizontal,12)
            TextEditor(text:$lyrics).font(.system(.body,design:.monospaced)).scrollContentBackground(.hidden)
                .padding(8).background(SpectrumStyle.enabled ? SpectrumStyle.surface:ThemeStyle.current.panel,in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:12)).padding(.horizontal,12)
                .accessibilityLabel("Timed song lyrics")
            HStack{
                Button{lyrics+=(lyrics.isEmpty ? "":"\n")+"["+labelTime+"] "}label:{Label("Line at playhead",systemImage:"plus")}
                Spacer()
                Button{lyrics+="<"+labelTime+">"}label:{Label("Word time",systemImage:"clock")}
            }.font(.subheadline).frame(minHeight:44).padding(.horizontal,12)
        }.frame(maxHeight:.infinity)
    }
    private var exportPage:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                HStack(spacing:12){
                    Image(systemName:"doc.zipper").font(.system(size:32)).foregroundStyle(accent).frame(width:52,height:60)
                    VStack(alignment:.leading,spacing:4){Text(game.title+".vion").font(.headline);Text("Portable track · Vion 2").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                }.padding(SpectrumStyle.enabled ? 12:0).background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.clear)
                Text(SpectrumStyle.enabled ? "PACKAGE CONTENTS":"Includes").font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                Label("Original audio",systemImage:"music.note")
                Label("Available difficulty charts",systemImage:"square.grid.2x2")
                Label("Lyrics and exact timestamps",systemImage:"text.alignleft")
                Label("Artwork, when available",systemImage:"photo")
                Toggle(game.studioTrack?.vionTheme != nil ? "Include imported theme":"Include current theme",isOn:$includeTheme).onChange(of:includeTheme){_ in shareURL=nil}
                if let imported=game.studioTrack?.vionTheme {
                    Button("Save theme: "+imported.name){
                        let current=ThemeStyle.savedThemes
                        if current.contains(where:{$0.colors==imported.colors}){message="Theme already saved";return}
                        let copy=SavedGameTheme(name:imported.name,palette:imported.palette)
                        message=ThemeStyle.updateSavedThemes(current+[copy]) ? "Theme saved in Settings":"Theme library is full"
                    }.frame(minHeight:44)
                }
                Divider()
                Text(SpectrumStyle.enabled ? "CHART ORIGIN":"Chart origin").font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                LabeledContent("Source",value:origin.origin.capitalized)
                LabeledContent("Engine",value:origin.engine ?? "Unknown")
                LabeledContent("Edited",value:origin.wasEdited.map{$0 ? "Yes":"No"} ?? "Unknown")
                LabeledContent("Edits",value:origin.editCount.map{String($0)} ?? "Unknown")
                if origin.imported{Label("Imported · origin is unverified",systemImage:"arrow.down.doc")}
                Button{
                    compareOriginal()
                }label:{
                    Label(comparing ? "Comparing…":"Compare with local \(game.chartEngine.title) chart",systemImage:"waveform.path")
                }.frame(minHeight:44).disabled(comparing || !valid)
                if let comparisonResult=comparisonResult{Text(comparisonResult).font(.caption).foregroundStyle(.secondary)}
                Text("Origin fields are claims, not proof of generation. Imported charts remain custom/unranked.").font(.caption).foregroundStyle(.secondary)
                Divider()
                Text(SpectrumStyle.enabled ? "OFFLINE SIGNATURE":"Offline signature").font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                signatureReceipt
                if let signer=exportSigner,shareURL != nil {
                    Label("New export signed",systemImage:"checkmark.seal")
                    fingerprintView(signer)
                    Text("Send this fingerprint separately so your friend can confirm your key.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Every new export is signed by this installation. A valid signature from an unknown key does not establish authorship or hardware attestation.").font(.caption).foregroundStyle(.secondary)
                if let url=shareURL {
                    if SpectrumStyle.enabled{
                        ShareLink(item:url){SpectrumReadyLabel(title:"SHARE OR SAVE VION",accent:accent,animateOnAppear:true)}.buttonStyle(MenuMotionButtonStyle())
                    }else{ShareLink(item:url){Label("Share or save Vion",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent)}
                }else{
                    Button{buildExport()}label:{
                        if SpectrumStyle.enabled{
                            if buildingFile{HStack{ProgressView();Text("Preparing Vion…").font(.subheadline.bold());Spacer()}.padding(12).frame(height:52).background(SpectrumStyle.surface)}
                            else{SpectrumReadyLabel(title:"PREPARE VION FILE",accent:accent,animateOnAppear:false)}
                        }else{
                            HStack{if buildingFile{ProgressView()}else{Image(systemName:"square.and.arrow.up")};Text(buildingFile ? "Preparing Vion…":"Prepare Vion file")}
                                .frame(maxWidth:.infinity,minHeight:44)
                        }
                    }.buttonStyle(MenuMotionButtonStyle()).disabled(buildingFile || !valid)
                }
                Text("Only share music and artwork you have permission to distribute.").font(.caption).foregroundStyle(.secondary)
            }.padding(16)
        }
    }
    @ViewBuilder private var signatureReceipt:some View {
        let _=trustRevision
        if let track=game.studioTrack,track.vionImported==true {
            if let signer=track.vionSignerFingerprint {
                let trusted=VionSignerTrust.isTrusted(signer)
                Label(trusted ? "Imported signature valid · trusted key":"Imported signature valid · unknown key",
                      systemImage:trusted ? "checkmark.shield":"questionmark.circle")
                fingerprintView(signer)
                if trusted {
                    Button("Forget trusted key",role:.destructive){VionSignerTrust.revoke(signer);trustRevision+=1}.frame(minHeight:44)
                }else{
                    Button("Confirm author key"){confirmedFingerprint="";confirmingSigner=true}.frame(minHeight:44)
                }
                Text("This receipt describes the imported file, not subsequent edits. Re-export signs the new file with your key.").font(.caption).foregroundStyle(.secondary)
            }else{
                Label("Imported unsigned Vion v1",systemImage:"exclamationmark.shield")
            }
        }else{Label("New exports signed locally",systemImage:"lock.shield")}
    }
    private func fingerprintView(_ signer:String)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Public key fingerprint · SHA-256").font(.caption).foregroundStyle(.secondary)
            Text(signer).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
            Button("Copy fingerprint"){UIPasteboard.general.string=signer;message="Fingerprint copied"}.frame(minHeight:44)
        }
    }
    private func compareOriginal(){
        let snapshot=map,reference=game.originalMap,mode=game.difficulty,engine=game.chartEngine.title,rev=revision
        guard !reference.isEmpty else{comparisonResult="No local reference chart available.";return}
        comparing=true
        Task { @MainActor in
            defer{comparing=false}
            let equal=await Task.detached(priority:.utility){
                VionChartComparison.matches(snapshot,reference:reference,mode:mode)
            }.value
            guard rev==revision else{return}
            comparisonResult=equal ? "Tile content matches the current local \(engine) reference. This does not prove its history." :
                "Tile content differs from the current local \(engine) reference. Engine versions may differ."
        }
    }
    private func buildExport(){
        guard let track=game.studioTrack,let url=game.audioURL(for:track.id),valid,!buildingFile else{return}
        stopPreview();buildingFile=true;shareURL=nil;exportSigner=nil
        let maps=game.studioMaps(replacing:map).map{m -> EditableMap in var copy=m;if copy.provenance==nil{copy.provenance = .unknown};return copy}
        let text=lyrics,edited=lyricsEdited,cover=Game.displayCoverURL(track)
        let theme=includeTheme ? (track.vionTheme ?? SavedGameTheme(name:track.displayTitle,palette:ThemeStyle.current)):nil
        Task { @MainActor in
            defer{buildingFile=false}
            do{
                let output=try await Task.detached(priority:.utility){
                    try VionPackage.export(track:track,audioURL:url,coverURL:cover,maps:maps,lyrics:text,lyricsEdited:edited,theme:theme)
                }.value
                exportSigner=await Task.detached(priority:.utility){VionDeviceSigner.existingFingerprint()}.value
                shareURL=output;message="Signed Vion is ready"
            }catch{message=error.localizedDescription}
        }
    }
    private func exportLegacy(){
        do{document=MapFile(data:try JSONEncoder().encode(map));exporting=true}catch{message=error.localizedDescription}
    }
    private func importLegacy(_ result:Result<URL,Error>){
        do{
            let url=try result.get(),access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
            let imported=try JSONDecoder().decode(EditableMap.self,from:VionPackage.boundedRead(url,limit:8_000_000))
            guard VionPackage.validMap(imported,duration:duration,fingerprint:game.currentFingerprint),
                  imported.mode==game.difficulty.rawValue else{throw VionError.invalid("Chart does not match this audio and difficulty.")}
            let incoming=imported.normalized(for:game.difficulty).map{n -> Note in
                defer{nextID+=1}
                return Note(id:nextID,time:n.time,lane:n.lane,hold:n.hold,chord:n.chord,slide:n.slide,scrollSpeed:n.scrollSpeed,bends:n.bends,height:n.height)
            }
            var source=imported.provenance ?? .unknown;source.imported=true
            commit(.init(before:draft,after:incoming,oldTempo:tempo,newTempo:imported.tempo ?? [],oldOrigin:origin,newOrigin:source))
            selected=[];message="Imported chart. Review and save."
        }catch{message=error.localizedDescription}
    }
}

