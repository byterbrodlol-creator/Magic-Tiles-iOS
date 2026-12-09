import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct HitEffect {
    let lane: Int
    let noteTime: Double
    let time: Double
    let perfect: Bool
    let y: Double
    let label: String
    var points: Int = 0
    var x: Double? = nil
    var rate: Double = 1
    var timingMS: Double? = nil
    var floatingNote:Note? = nil
}
struct ActiveHold {
    var start: Double
    var end: Double
    let points: Int
    var y: Double
    var x: Double
    var tracked: Double = 0
    var initialFill:Double=0
    var fillFraction:Double=0
    mutating func updateFill(at clock:Double){
        let elapsed=max(0,clock-start)
        let fraction=min(1,elapsed/max(0.01,end-start))
        fillFraction=max(fillFraction,initialFill+(1-initialFill)*fraction)
    }
    var arrowCount: Int = 0
    var timingMS: Double? = nil
}

struct ReleasedHold {
    let hold: ActiveHold
    let fraction: Double
    let time: Double
    let rate: Double
    func fade(at clock: Double) -> Double {
        let t = min(1,max(0,(clock-time)/max(0.01,rate)/0.42))
        return 1-t*t*(3-2*t)
    }
}

struct SavedTrack: Codable, Identifiable {
    let id: UUID
    let title: String
    let filename: String
    let fingerprint: String
    let duration: Double
    var best: Int = 0
    var completions: Int = 0
    var lastPlayed: Date? = nil
    var modeBests: [String:Int]? = nil
    var modeCompletions: [String:Int]? = nil
    var deviceClears:[String:[String:Int]]? = nil
    var lastDifficulty: String? = nil
    var metadata: TrackMetadata? = nil
    var bpm: Double? = nil
    var favorite: Bool? = nil
    var addedAt: Date? = nil
    var userTitle: String? = nil
    var userArtist: String? = nil
    var customCover: Bool? = nil
    var userLyrics:String? = nil
    var vionLyricsEdited:Bool? = nil
    var vionImported:Bool? = nil
    var vionSignerFingerprint:String? = nil
    var vionTheme:SavedGameTheme? = nil
    var displayLyrics:String {userLyrics ?? metadata?.lyrics ?? ""}
    var displayTitle: String { if let value=userTitle, !value.isEmpty{return value};if let value=metadata?.title, !value.isEmpty { return value }; return title }
    var artist: String { if let value=userArtist{return value.isEmpty ? "Unknown artist":value};if let value=metadata?.artist, !value.isEmpty { return value }; return "Unknown artist" }
    func record(for mode: Difficulty,engine:ChartEngine=ChartEngine.saved) -> Int { RecordIdentity.best(modeBests ?? [:],engine:engine,mode:mode) }
    func clears(for mode: Difficulty,engine:ChartEngine=ChartEngine.saved) -> Int {
        (modeCompletions ?? [:]).filter{$0.key.hasPrefix(RecordIdentity.preferredPrefix(modeCompletions ?? [:],engine:engine,mode:mode))}.values.reduce(0,+)
    }
    var legacyBest:Int {
        max((modeBests ?? [:]).filter{!$0.key.contains("|")}.values.max() ?? 0,modeBests == nil ? best:0)
    }
    var timeLabel: String {
        let seconds = Int(duration)
        return "\(seconds/60):\(String(format: "%02d",seconds%60))"
    }
}

final class Game: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var title = "Choose your song"
    @Published var status = "MP3, WAV, M4A"
    @Published var loading = false
    @Published var playing = false
    @Published var paused = false
    @Published private(set) var resumeRemaining:Double=0
    @Published private(set) var stageRemaining:Double=0
    private var stageDeadline:Double?
    private func clearStageTransition(){stageDeadline=nil;stageRemaining=0}
    private var resumeDeadline:Double?
    @Published var finished = false
    @Published var clock = -2.0
    @Published var score = 0
    @Published var combo = 0
    @Published var best = 0
    @Published var feedback = ""
    @Published var notes: [Note] = []
    @Published var removed = Set<Int>()
    @Published var successful = Set<Int>()
    @Published var waitingForStart = false
    @Published var perfectChain = 0
    @Published var duration = 0.0
    @Published var hitEffect: HitEffect?
    @Published var pairEffect: HitEffect?
    @Published private(set) var tileEffects: [HitEffect] = []
    @Published private(set) var medalIndex = 0
    @Published private(set) var medalAt = -100.0
    private var lastMedal = 0
    private(set) var goldenMedalHosts: [Int: CFTimeInterval] = [:]
    private var smoothClock = SmoothSongClock()
    @Published var holds: [Int: ActiveHold] = [:]
    @Published private(set) var releasedHolds: [Int:ReleasedHold] = [:]
    @Published private(set) var shieldRemaining: Double = 0
    private var shieldLastHost: CFTimeInterval = 0
    @Published var failed = false
    @Published var failedNote: Int?
    @Published private(set) var missedTouch: CGPoint?
    private var fingers: [ObjectIdentifier: Int] = [:]
    private var suspendedHolds:[Int:(hold:ActiveHold,clock:Double)]=[:]
    var displayHolds:[Int:ActiveHold]{if suspendedHolds.isEmpty{return holds};return holds.merging(suspendedHolds.mapValues{$0.hold},uniquingKeysWith:{a,_ in a})}
    private func suspendHolds() {
        for (id,hold) in holds {suspendedHolds[id]=(hold,clock)}
        holds=[:];fingers=[:]
    }
    private var player: AVAudioPlayer?
    private var startAt: CFTimeInterval = 0
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    private var preRoll = true
    private var pauseAt: CFTimeInterval = 0
    private var file: URL?
    private var reachedEnd = false
    private var nextMissIndex = 0
    @Published private(set) var lap = 0
    @Published private(set) var playbackRate: Double = 1
    private var clearedStars = false
    private let slideHaptics = UISelectionFeedbackGenerator()
    var medalProgress: Double {
        RunTempo.medalProgress(lap:lap,progress:clock/max(0.01,duration))
    }
    var stageLabel: String {
        if lap == 0 { return "STARS" }
        if lap == 1 { return "CROWNS" }
        return "ENDLESS · \(lap-1)"
    }
    private func applyRate(_ value: Double) {
        playbackRate = value
        player?.rate = Float(value)
    }
    private func resetLap() {
        reachedEnd = false; nextMissIndex = 0; audioEndHost=nil
        missLedger.beginLap()
        removed = []; successful = []; holds = [:]; fingers = [:]; suspendedHolds=[:]; releasedHolds = [:]
        hitEffect = nil; pairEffect = nil; tileEffects = []; failedNote = nil; missedTouch = nil
        preRoll = true
        clock = -1.3*playbackRate-clockCorrection
        startAt = CACurrentMediaTime()+1.3
        player?.stop()
        player?.currentTime = 0
        player?.rate = Float(playbackRate)
        player?.prepareToPlay()
        slideHaptics.prepare()
    }
    private func advanceLap() {
        if lap == 0 && !clearedStars {
            clearedStars = true
            recordResult(completed:true)
            if GamePreferences.vibration>0 {UINotificationFeedbackGenerator().notificationOccurred(.success)}
        } else {
            recordResult(completed:false)
        }
        lap += 1
        applyRate(RunTempo.rate(lap:lap))
        resetLap()
        feedback = stageLabel
        if lap <= 2 {
            showMedal(lap*3)
            let key=lap==1 ? "MT.pauseBeforeCrowns":"MT.pauseBeforeEndless"
            if UserDefaults.standard.object(forKey:key) as? Bool ?? true {
                let now=CACurrentMediaTime()
                stageDeadline=now+3;stageRemaining=3
                startAt=now+3+1.3
            } else {clearStageTransition()}
            sessionHost=nil
        }
    }
    private func showMedal(_ index: Int) {
        guard index > lastMedal, index <= 6 else { return }
        let host = CACurrentMediaTime()
        let previous = lastMedal
        for medal in (previous+1)...index { goldenMedalHosts[medal] = host }
        lastMedal = index; medalIndex = index; medalAt = clock
        let spectrum = UserDefaults.standard.string(forKey:"MT.interfaceStyle") != "Legacy"
        if GamePreferences.vibration > 0 {
            if spectrum && !UIAccessibility.isReduceMotionEnabled {
                // One impact for this awarded milestone, not for each HUD redraw.
                let impact = UIImpactFeedbackGenerator(style:index == 6 ? .heavy : index > 3 ? .medium : .soft)
                impact.prepare()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.22) { [weak self] in
                    guard let self=self, self.playing, !self.failed, !self.paused,
                          self.goldenMedalHosts[index] == host, GamePreferences.vibration > 0,
                          UIApplication.shared.applicationState == .active else { return }
                    impact.impactOccurred(intensity:CGFloat(GamePreferences.vibration))
                }
            } else {
                UIImpactFeedbackGenerator(style:.medium).impactOccurred(intensity:CGFloat(GamePreferences.vibration))
            }
        }
    }
    private func updateSlide(_ note: Note, _ hold: inout ActiveHold) {
        let target = TileRules.xCenter(note,at:clock,y:hold.y)
        guard abs(hold.x-target) <= 0.125,
              TileRules.contains(note,at:clock,y:hold.y) else { return }
        let span = max(0.001,TileRules.bottom(note,at:clock)-TileRules.top(note,at:clock))
        let physical = min(1,max(0,(TileRules.bottom(note,at:clock)-hold.y)/span))
        let progress=min(physical,hold.fillFraction)
        hold.tracked = max(hold.tracked,progress)
        let crossed = SlideCheckpoints.passed(progress,count:note.arrowCount)
        // Each printed arrow emits exactly one pulse, never one per frame.
        while hold.arrowCount < crossed {
            hold.arrowCount += 1
            if GamePreferences.vibration>0 {UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(GamePreferences.vibration))}
            slideHaptics.prepare()
        }
    }
    @Published private(set) var difficulty: Difficulty = .normal
    private var rawChart = MusicAnalysis(events:[],bpm:nil)
    private var motionTimeline:MotionDesignTimeline?
    private var colorTimeline:BeatReactiveColorScores?
    private var motionRequest=UUID()
    var reactiveColorFrame:BeatReactiveColorFrame? {
        guard GamePreferences.beatReactiveColor else{return nil}
        guard clock>=0 else{return .initial}
        return colorTimeline?.frame(at:lyricTime,rate:playbackRate,sensitivity:GamePreferences.colorSensitivity) ?? .initial
    }
    var motionFrame:MotionDesignFrame? {
        guard GamePreferences.beatPulse,clock>=0,
              MotionDesignTimeline.presets.contains(GamePreferences.particlePreset) else{return nil}
        return motionTimeline?.frame(at:lyricTime)
    }
    var beatPulse:Double{
        guard GamePreferences.beatPulse,clock>=0,!rawChart.events.isEmpty else{return 0}
        let events=rawChart.events
        var lo=0,hi=events.count
        while lo<hi {let mid=(lo+hi)/2;if events[mid].time<=clock{lo=mid+1}else{hi=mid}}
        var peak=0.0
        for index in max(0,lo-8)..<lo{
            let event=events[index]
            let age=(clock-event.time)/max(0.01,playbackRate)
            if age<0.24 && event.strength>=0.35 {
                let weight=min(1,event.strength*0.50+event.bass*0.32+event.beatWeight*0.18)
                peak=max(peak,weight*exp(-age*14))
            }
        }
        return peak
    }
    @Published private(set) var chartEngine=ChartEngine.saved
    private var preparedCharts: [String:[Note]] = [:]
    #if canImport(CPhonon)
    private var phononCancellation:PhononCancellation?
    #endif
    var canCancelAnalysis:Bool {
        #if canImport(CPhonon)
        loading && phononCancellation != nil
        #else
        false
        #endif
    }
    func cancelAnalysis(){
        #if canImport(CPhonon)
        phononCancellation?.cancel()
        #endif
    }
    @Published private(set) var chartReports: [ChartReport] = []
    @Published private(set) var detectedAttacks = 0
    private var runOffsetMS = 0.0
    private var audioEndHost: Double?
    private var pendingImports: [(URL,String)] = []
    private var metadataRefreshing = false
    private struct PreparedSong {
        let analysis:MusicAnalysis
        let maps:[String:[Note]]
        let reports:[ChartReport]
        let keys:[String:String]
    }
    private var preparedKeys:[String:String]=[:]
    private var preparedCache:[String:PreparedSong]=[:]
    private var preparedOrder:[String]=[]
    private let preparedLimit=8
    @Published private(set) var history:[PlayRecord] = Game.decode("MT.history",fallback:[])
    @Published private(set) var playlists:[SongPlaylist] = Game.decode("MT.playlists",fallback:[])
    @Published private(set) var lastResult:PlayRecord?
    @Published private(set) var cloudStatus="Local progress is always saved."
    @Published private(set) var customActive=false
    var accountOwner:String?
    var accountRecordSink:((PlayRecord,String?)->Void)?
    private var session:PlayRecord?
    private var missLedger=MissLedger()
    var currentMisses:Int {session?.totalMisses ?? lastResult?.totalMisses ?? 0}
    private func registerMiss(_ id:Int?,shielded:Bool=false){
        guard var record=session else{return}
        if missLedger.register(id,shielded:shielded,record:&record){
            session=record
            if let id=id,notes.indices.contains(id){
                let note=notes[id]
                let y=min(0.88,max(0.18,TileRules.bottom(note,at:clock)))
                let x=TileRules.xCenter(note,at:clock,y:y)
                tileEffects.append(HitEffect(lane:note.lane,noteTime:note.time,time:clock,perfect:false,y:y,label:"MISS",x:min(0.96,max(0.04,x)),rate:playbackRate))
            }
        }
    }
    private var recordThreshold=0
    @Published private(set) var newRecordOnFailure=false
    private var sessionHost:Double?
    private var lastXPInputHost:Double = -.infinity
    private var customMaps:[String:EditableMap] = Game.decode("MT.customMaps",fallback:[:])
    private var cloudBackup:ProgressBackup = Game.decode("MT.cloudBackup",fallback:ProgressBackup())
    private var syncing=false
    static func decode<T:Decodable>(_ key:String,fallback:T)->T {
        LocalProgressStore.read(key,fallback:fallback)
    }
    private func persist<T:Encodable>(_ value:T,_ key:String) {LocalProgressStore.write(value,key:key)}
    private var activeRecordKey=""
    private var runRecordKey=""
    private static let deviceID:String = {
        let key="MT.progress.deviceID"
        if let id=UserDefaults.standard.string(forKey:key){return id}
        let id=UUID().uuidString;UserDefaults.standard.set(id,forKey:key);return id
    }()
    private func refreshBest() {
        guard !customActive,let track=library.first(where:{$0.id==selectedTrackID}) else{best=0;return}
        best=track.modeBests?[activeRecordKey] ?? 0
    }
    private static func recordKey(_ map:[Note],engine:ChartEngine,mode:Difficulty,custom:Bool=false,phononRevision:Int=2)->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let hash=(try? encoder.encode(map)).map{SHA256.hash(data:$0).map{String(format:"%02x",Int($0))}.joined()} ?? "unavailable"
        return RecordIdentity.key(engine,mode,hash:hash,custom:custom,phononRevision:phononRevision)
    }
    private func updateRecordIdentity(){
        activeRecordKey=customActive ? Self.recordKey(notes,engine:chartEngine,mode:difficulty,custom:true) : (preparedKeys[difficulty.rawValue] ?? Self.recordKey(notes,engine:chartEngine,mode:difficulty))
        refreshBest()
    }
    var currentFingerprint:String {library.first(where:{$0.id==selectedTrackID})?.fingerprint ?? ""}
    var originalMap:[Note]{preparedCharts[difficulty.rawValue] ?? []}
    private var mapKey:String {
        currentFingerprint+"|"+difficulty.rawValue+(chartEngine == .phonon ? "|Phonon":"")
    }
    var studioTrack:SavedTrack? {library.first(where:{$0.id==selectedTrackID})}
    var studioMap:EditableMap {
        if customActive,let saved=customMaps[mapKey] {return saved}
        return EditableMap(engine:chartEngine.rawValue,provenance:.generated(chartEngine),fingerprint:currentFingerprint,mode:difficulty.rawValue,duration:duration,notes:notes)
    }
    func studioMaps(replacing draft:EditableMap)->[EditableMap] {
        Difficulty.allCases.compactMap { mode in
            if mode.rawValue==draft.mode{return draft}
            let key=currentFingerprint+"|"+mode.rawValue+(chartEngine == .phonon ? "|Phonon":"")
            if let map=customMaps[key],ChartReport.inspect(map.normalized(for:mode),duration:duration,mode:mode,analysis:rawChart).valid{return map}
            guard let notes=preparedCharts[mode.rawValue],!notes.isEmpty,ChartReport.inspect(notes,duration:duration,mode:mode,analysis:rawChart).valid else{return nil}
            return EditableMap(engine:chartEngine.rawValue,provenance:.generated(chartEngine),fingerprint:currentFingerprint,mode:mode.rawValue,duration:duration,notes:notes)
        }
    }
    func inspectMap(_ map:[Note])->ChartReport{ChartReport.inspect(map,duration:duration,mode:difficulty,analysis:rawChart)}
    func saveCustomMap(_ map:EditableMap)->String {
        guard !playing,!loading,map.fingerprint==currentFingerprint,map.mode==difficulty.rawValue,abs(map.duration-duration)<0.1,map.notes.count<=30000,map.provenance?.valid != false,VionTempoGrid.valid(map.tempo ?? [],duration:duration) else{return "Map does not match selected track."}
        let normalized=map.normalized(for:difficulty)
        let report=inspectMap(normalized)
        guard report.valid else{return report.issues.joined(separator:", ")}
        customMaps[mapKey]=map;persist(customMaps,"MT.customMaps");applyCustomMap();return "Saved"
    }
    func resetCustomMap(){customMaps.removeValue(forKey:mapKey);persist(customMaps,"MT.customMaps");applyCustomMap()}
    private func applyCustomMap(){
        let base=originalMap
        let candidate=customMaps[mapKey]?.normalized(for:difficulty)
        let chosen=candidate.flatMap{inspectMap($0).valid ? $0:nil}
        customActive=chosen != nil;notes=chosen ?? base
        updateRecordIdentity()
        if let i=chartReports.firstIndex(where:{$0.mode==difficulty.rawValue}) {
            if chosen != nil {chartReports[i]=inspectMap(notes)}
            else if let saved=preparedCache[currentFingerprint]?.reports.first(where:{$0.mode==difficulty.rawValue}){chartReports[i]=saved}
            else {chartReports[i]=inspectMap(notes)}
        }
        let engineStatus=chartEngine == .phonon ? "Phonon · "+(rawChart.phonon?.mode ?? "Analysis unavailable"):chartEngine.title
        status="\(notes.count) tiles"+(customActive ? " · Custom map":" · "+engineStatus)
    }
    func editorPlayer()->AVAudioPlayer?{guard let file=file else{return nil};return try? AVAudioPlayer(contentsOf:file)}
    func createPlaylist(_ name:String)->UUID {let item=SongPlaylist(name:name);playlists.append(item);persist(playlists,"MT.playlists");return item.id}
    func removePlaylist(_ id:UUID){playlists.removeAll{$0.id==id};persist(playlists,"MT.playlists")}
    func togglePlaylistTrack(_ id:UUID,_ fingerprint:String){
        guard let i=playlists.firstIndex(where:{$0.id==id})else{return}
        if playlists[i].fingerprints.contains(fingerprint){playlists[i].fingerprints.removeAll{$0==fingerprint}}else{playlists[i].fingerprints.append(fingerprint)}
        persist(playlists,"MT.playlists")
    }
    private func beginSession(){
        var record=PlayRecord(title:title,fingerprint:currentFingerprint,mode:difficulty.rawValue,custom:customActive)
        record.skippedIncludedInMisses=true
        record.xpSeconds=0
        lastXPInputHost = -.infinity
        record.accountID=accountOwner
        record.engine=chartEngine.rawValue;record.chartKey=activeRecordKey;runRecordKey=activeRecordKey
        session=record
        recordThreshold=best;newRecordOnFailure=false
        sessionHost=nil;lastResult=nil
    }
    private func saveSession(finalize:Bool=true){
        guard var record=session else{return}
        record.score=max(record.score,score)
        record.updatedAt=Date()
        record.stars=max(record.stars,lap>=1 ? 3:min(3,Int(max(0,medalProgress)*6)))
        record.crowns=max(record.crowns,lap>=2 ? 3:max(0,min(3,Int(max(0,medalProgress)*6)-3)))
        lastResult=record;session=finalize ? nil:record;sessionHost=nil
        if record.meaningful {
            history.removeAll{$0.id==record.id}
            history.insert(record,at:0)
            persist(history,"MT.history");syncProgress()
            accountRecordSink?(record,record.accountID)
        }
    }
    func syncProgress(){
        guard !syncing,UserDefaults.standard.bool(forKey:"MT.cloud") else{return}
        syncing=true;defer{syncing=false}
        guard FileManager.default.ubiquityIdentityToken != nil else{cloudStatus="iCloud unavailable. Progress saved locally.";return}
        let store=NSUbiquitousKeyValueStore.default
        _=store.synchronize()
        var local=cloudBackup
        for track in library {
            let item=ProgressEntry(best:track.best,completions:track.completions,records:track.modeBests ?? ["Normal":track.best],clears:track.modeCompletions ?? ["Normal":track.completions],lastPlayed:track.lastPlayed,deviceClears:track.deviceClears)
            if var old=local.tracks[track.fingerprint]{old.merge(item);local.tracks[track.fingerprint]=old}else{local.tracks[track.fingerprint]=item}
        }
        local.merge(ProgressBackup(history:history))
        if let data=store.data(forKey:"MT.progress.v1"),let remote=try? JSONDecoder().decode(ProgressBackup.self,from:data){local.merge(remote)}
        for i in library.indices{
            if let value=local.tracks[library[i].fingerprint]{
                library[i].best=value.best;library[i].completions=value.completions
                library[i].modeBests=value.records;library[i].modeCompletions=value.clears;library[i].deviceClears=value.deviceClears
                library[i].lastPlayed=value.lastPlayed
            }
        }
        history=local.history;cloudBackup=local
        persist(history,"MT.history");persist(cloudBackup,"MT.cloudBackup");persistLibrary()
        refreshBest()
        // KVS is quota limited. Preserve the full local history even when upload is too large.
        var upload=local;upload.history=Array(upload.history.prefix(500))
        guard let data=try? JSONEncoder().encode(upload),data.count<850000 else{cloudStatus="Cloud quota reached. Full progress remains local.";return}
        if store.data(forKey:"MT.progress.v1") != data {store.set(data,forKey:"MT.progress.v1")}
        cloudStatus=store.synchronize() ? "Sync requested. Requires a valid iCloud entitlement." : "Cloud not available or pending. Local copy retained."
    }
    var chartPlayable: Bool { !notes.isEmpty && chartReports.first(where:{$0.mode==difficulty.rawValue})?.valid != false }
    var lyricTime:Double{clock+clockCorrection}
    private var clockCorrection: Double { TimingRules.correction(runOffsetMS,rate:playbackRate) }
    // Presentation only: a pending selection never replaces the playable chart.
    @Published private(set) var pendingTrack:SavedTrack?
    @Published private(set) var pendingTitle:String?
    @Published private(set) var pendingArtist:String?
    @Published private(set) var pendingCover:UIImage?
    @Published private(set) var pendingPalette:ThemeStyle.Palette?
    // Every menu surface must use the same preview/committed palette during analysis.
    func menuPalette(for theme:String)->ThemeStyle.Palette {
        if theme == "Adaptive", let preview = pendingPalette { return preview }
        return ThemeStyle.palette(theme)
    }
    @Published private(set) var analysisEngine:ChartEngine?
    private var analysisRequest=UUID()
    @Published private(set) var analysisProgress: Double = 0
    @Published private(set) var detectedBPM: Double? = nil
    func changeDifficulty(_ mode: Difficulty) {
        guard !playing, !loading, difficulty != mode else { return }
        difficulty = mode
        if let id = selectedTrackID, let i = library.firstIndex(where: { $0.id == id }) {
            library[i].lastDifficulty = mode.rawValue
            persistLibrary()
        }
        if player != nil {
            applyCustomMap()
            status = "\(Int(duration)/60):\(String(format:"%02d",Int(duration)%60)) · \(notes.count) tiles"
        }
    }

    @Published private(set) var library: [SavedTrack] = Game.readLibrary()
    @Published private(set) var selectedTrackID: UUID?
    @Published private(set) var artworkRevision=0
    @Published private(set) var backgroundSeed=0
    @Published private(set) var lyricTicker:LyricTimeline?
    private var artworkRequest=UUID()
    private func refreshAdaptiveCover(_ track:SavedTrack){
        let request=UUID();artworkRequest=request
        let url=Self.displayCoverURL(track)
        DispatchQueue.global(qos:.utility).async{
            let palette=ThemeStyle.coverPalette(url)
            DispatchQueue.main.async{
                guard self.artworkRequest==request,self.selectedTrackID==track.id else{return}
                ThemeStyle.adaptivePalette=palette
                self.artworkRevision+=1
            }
        }
    }
    private static let libraryKey = "MagicTiles.SavedTracks.v1"

    private static func readLibrary() -> [SavedTrack] {
        LocalProgressStore.read(libraryKey,fallback:[])
    }
    private func persistLibrary() {
        LocalProgressStore.write(library,key:Self.libraryKey)
    }
    private static func trackFolder() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = root.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func audioURL(for trackID:UUID)->URL? {
        guard let track=library.first(where:{$0.id==trackID}),let folder=try? Self.trackFolder() else{return nil}
        let url=folder.appendingPathComponent(track.filename)
        return FileManager.default.fileExists(atPath:url.path) ? url:nil
    }
    static func coverURL(_ track: SavedTrack) -> URL? {
        (try? trackFolder())?.appendingPathComponent(track.id.uuidString+".jpg")
    }
    static func customCoverURL(_ track:SavedTrack)->URL? {
        (try? trackFolder())?.appendingPathComponent(track.id.uuidString+"-custom.jpg")
    }
    static func displayCoverURL(_ track:SavedTrack)->URL? {
        if track.customCover==true,let url=customCoverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        if let url=coverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        return nil
    }
    func saveStudioLyrics(_ id:UUID,lyrics:String)->String {
        guard let i=library.firstIndex(where:{$0.id==id}),selectedTrackID==id,!loading,!playing else{return "Song is busy."}
        guard lyrics.utf8.count<=1_000_000 else{return "Lyrics exceed the Vion size limit."}
        library[i].userLyrics=lyrics;library[i].vionLyricsEdited=true
        lyricTicker=LyricTimeline(lyrics);persistLibrary();return ""
    }
    func updateSongInfo(_ id:UUID,title:String,artist:String,cover:Data?,restoreCover:Bool,lyrics:String?=nil)->String {
        guard let i=library.firstIndex(where:{$0.id==id}) else{return "Song not found."}
        let clean=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty else{return "Enter a title."}
        if let cover=cover {
            guard let url=Self.customCoverURL(library[i]) else{return "Cannot access artwork folder."}
            do{try cover.write(to:url,options:.atomic);CoverCache.shared.invalidate(url);library[i].customCover=true}catch{return error.localizedDescription}
        }else if restoreCover {
            if let url=Self.customCoverURL(library[i]){try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
            library[i].customCover=false
        }
        library[i].userTitle=clean;library[i].userArtist=artist.trimmingCharacters(in:.whitespacesAndNewlines)
        if let lyrics=lyrics{
            let clean=lyrics.trimmingCharacters(in:.whitespacesAndNewlines)
            library[i].userLyrics=clean.isEmpty ? nil:String(clean.prefix(12000))
        }
        if selectedTrackID==id{self.title=library[i].displayTitle;self.lyricTicker=LyricTimeline(library[i].displayLyrics);refreshAdaptiveCover(library[i])}
        persistLibrary();return ""
    }
    func deleteSong(_ track:SavedTrack)->String {
        guard !loading,!playing,library.contains(where:{$0.id==track.id}) else{return "Song is busy. Try again."}
        do {
            let audio=try Self.trackFolder().appendingPathComponent(track.filename)
            if selectedTrackID==track.id {
                player?.stop();player=nil;file=nil;selectedTrackID=nil;ThemeStyle.adaptivePalette=nil;lyricTicker=nil;notes=[];preparedCharts=[:];chartReports=[];detectedBPM=nil;detectedAttacks=0;duration=0;best=0;customActive=false;title="Choose your song";status="MP3, WAV, M4A"
            }
            if FileManager.default.fileExists(atPath:audio.path){try FileManager.default.removeItem(at:audio)}
            for url in [Self.coverURL(track),Self.customCoverURL(track)].compactMap({$0}) {try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
            let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            let caches=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first
            for base in [root,caches].compactMap({$0}) {
                let cache=base.appendingPathComponent("MusicAnalysis",isDirectory:true)
                if let files=try? FileManager.default.contentsOfDirectory(at:cache,includingPropertiesForKeys:nil){for url in files where url.lastPathComponent.hasSuffix("-"+track.fingerprint+".json"){try? FileManager.default.removeItem(at:url)}}
            }
            preparedCache.removeValue(forKey:track.fingerprint);preparedOrder.removeAll{$0==track.fingerprint}
            for i in playlists.indices{playlists[i].fingerprints.removeAll{$0==track.fingerprint}}
            persist(playlists,"MT.playlists")
            customMaps=customMaps.filter{!$0.key.hasPrefix(track.fingerprint+"|")};persist(customMaps,"MT.customMaps")
            library.removeAll{$0.id==track.id};persistLibrary();return ""
        }catch{return error.localizedDescription}
    }
    func toggleFavorite(_ track: SavedTrack) {
        guard let i=library.firstIndex(where:{$0.id==track.id}) else { return }
        library[i].favorite = !(library[i].favorite ?? false)
        persistLibrary()
    }
    func refreshMetadata() {
        guard !metadataRefreshing else { return }
        let tracks=library.filter{$0.metadata==nil}
        guard !tracks.isEmpty else { return }
        metadataRefreshing=true
        DispatchQueue.global(qos:.utility).async {
            for track in tracks {
                guard let folder=try? Self.trackFolder(),let cover=Self.coverURL(track) else { continue }
                let url=folder.appendingPathComponent(track.filename)
                guard FileManager.default.fileExists(atPath:url.path) else { continue }
                let info=TrackMetadata.read(url,cover:cover)
                DispatchQueue.main.async {
                    if let i=self.library.firstIndex(where:{$0.id==track.id}), self.library[i].metadata==nil {
                        self.library[i].metadata=info
                        self.persistLibrary()
                        if self.selectedTrackID==track.id { self.title=self.library[i].displayTitle;self.lyricTicker=LyricTimeline(self.library[i].displayLyrics);self.refreshAdaptiveCover(self.library[i]) }
                    }
                }
            }
            DispatchQueue.main.async { self.metadataRefreshing=false }
        }
    }
    private static func fingerprint(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024*1024), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", Int($0)) }.joined()
    }
    private func recordResult(completed: Bool) {
        if completed {session?.completed=true}
        guard !customActive else{return}
        best = max(best, score)
        guard let id = selectedTrackID, let i = library.firstIndex(where: { $0.id == id }) else { return }
        guard !runRecordKey.isEmpty else{return}
        let track=library[i]
        var entry=ProgressEntry(best:track.best,completions:track.completions,records:track.modeBests ?? ["Normal":track.best],clears:track.modeCompletions ?? ["Normal":track.completions],lastPlayed:track.lastPlayed,deviceClears:track.deviceClears)
        entry.records[runRecordKey]=max(entry.records[runRecordKey] ?? 0,score)
        if completed{entry.incrementClear(key:runRecordKey,device:Self.deviceID)}
        library[i].modeBests=entry.records;library[i].modeCompletions=entry.clears
        library[i].deviceClears=entry.deviceClears
        library[i].best=max(track.best,score);library[i].completions=entry.completions
        library[i].lastDifficulty = difficulty.rawValue
        library[i].lastPlayed = Date()
        persistLibrary()
        syncProgress()
    }
    func setChartEngine(_ engine:ChartEngine) {
        guard !loading,!playing,engine != chartEngine,ChartEngine.selectable.contains(engine) else{return}
        #if canImport(CPhonon)
        if engine == .phonon || chartEngine == .phonon {
            if let track=library.first(where:{$0.id==selectedTrackID}),let audio=audioURL(for:track.id){
                prepare(audio,existing:track,engineOverride:engine)
                return
            }
        }
        #endif
        chartEngine=engine
        UserDefaults.standard.set(engine.rawValue,forKey:ChartEngine.storageKey)
        preparedCache.removeAll()
        preparedOrder.removeAll()
        guard selectedTrackID != nil,duration>0,!rawChart.events.isEmpty else{return}
        // Rebuild all difficulties from the already decoded analysis.
        // Custom maps remain user-owned and take precedence as before.
        var maps:[String:[Note]]=[:]
        var reports:[ChartReport]=[]
        for mode in Difficulty.allCases {
            let map=TileRules.chart(rawChart,duration:duration,difficulty:mode,engine:engine)
            maps[mode.rawValue]=map
            reports.append(ChartReport.inspect(map,duration:duration,mode:mode,analysis:rawChart))
        }
        preparedKeys=Dictionary(uniqueKeysWithValues:Difficulty.allCases.map{($0.rawValue,Self.recordKey(maps[$0.rawValue] ?? [],engine:engine,mode:$0))})
        preparedCharts=maps;chartReports=reports
        let fingerprint=currentFingerprint
        preparedCache[fingerprint]=PreparedSong(analysis:rawChart,maps:maps,reports:reports,keys:preparedKeys)
        preparedOrder=[fingerprint]
        applyCustomMap()
    }
    func select(_ track: SavedTrack) {
        guard !loading else { return }
        if selectedTrackID == track.id, player != nil, !notes.isEmpty { return }
        do {
            let url = try Self.trackFolder().appendingPathComponent(track.filename)
            guard FileManager.default.fileExists(atPath:url.path) else {
                status = "Audio missing. Import the original file again."; return
            }
            prepare(url, existing: track)
        } catch { status = error.localizedDescription }
    }
    func loadMany(_ urls: [URL]) {
        guard !loading, !urls.isEmpty else { return }
        stop()
        loading=true; analysisProgress=0; status="Copying selected audio files…"
        // File coordination can wait for a remote provider. Do not block touch
        // delivery or the indeterminate progress indicator on the main queue.
        DispatchQueue.global(qos:.userInitiated).async {
            var errors:[String]=[]
            var copied:[(URL,String)]=[]
            for url in urls {
                let access=url.startAccessingSecurityScopedResource()
                defer {if access{url.stopAccessingSecurityScopedResource()}}
                let dst=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                do{
                    var coordinationError:NSError?
                    var copyError:Error?
                    NSFileCoordinator().coordinate(readingItemAt:url,options:[],error:&coordinationError){readable in
                        do{try FileManager.default.copyItem(at:readable,to:dst)}catch{copyError=error}
                    }
                    if let error=coordinationError{throw error}
                    if let error=copyError{throw error}
                    copied.append((dst,url.deletingPathExtension().lastPathComponent))
                }catch{try? FileManager.default.removeItem(at:dst);errors.append(url.lastPathComponent)}
            }
            let imported=copied
            let failures=errors
            DispatchQueue.main.async{
                self.pendingImports.append(contentsOf:imported)
                if self.pendingImports.isEmpty{
                    self.loading=false
                    self.status="Could not import selected files: "+failures.joined(separator:", ")
                }else{self.nextImport()}
            }
        }
    }
    private func nextImport() {
        guard !pendingImports.isEmpty else { loading=false; return }
        let item=pendingImports.removeFirst()
        if item.0.pathExtension.lowercased()=="vion" { importVion(item.0);return }
        prepare(item.0,existing:nil,importedTitle:item.1)
    }
    private func importVion(_ url:URL) {
        loading=true;analysisProgress=0
        status="Verifying Vion package…"
        Task { @MainActor in
            defer {try? FileManager.default.removeItem(at:url);finishLoading()}
            do {
                let folder=try Self.trackFolder()
                let result=try await Task.detached(priority:.userInitiated){try VionPackage.read(url)}.value
                let manifest=result.manifest
                guard !library.contains(where:{$0.fingerprint==manifest.fingerprint}) else {
                    status="This audio is already in your library. Existing maps were not changed.";return
                }
                let id=UUID(),filename=id.uuidString+"."+manifest.audioExtension
                let audio=folder.appendingPathComponent(filename), cover=folder.appendingPathComponent(id.uuidString+"-custom.jpg")
                let hasCover=try await Task.detached(priority:.utility){
                    do {
                        try result.audio.write(to:audio,options:.atomic)
                        if let bytes=result.cover {
                            guard let jpeg=CoverCache.jpeg(bytes) else{throw VionError.invalid("Invalid artwork")}
                            try jpeg.write(to:cover,options:.atomic)
                        }
                        return result.cover != nil
                    }catch {
                        try? FileManager.default.removeItem(at:audio);try? FileManager.default.removeItem(at:cover);throw error
                    }
                }.value
                var track=SavedTrack(id:id,title:manifest.title,filename:filename,fingerprint:manifest.fingerprint,duration:manifest.duration)
                track.userTitle=manifest.title;track.userArtist=manifest.artist
                track.userLyrics=manifest.lyrics;track.vionLyricsEdited=manifest.lyricsEdited;track.vionTheme=manifest.theme
                track.vionImported=true;track.vionSignerFingerprint=result.signerFingerprint
                track.bpm=manifest.bpm;track.customCover=hasCover;track.addedAt=Date()
                track.lastDifficulty=manifest.charts.first(where:{$0.mode==Difficulty.normal.rawValue})?.mode ?? manifest.charts.first?.mode
                for var map in manifest.charts {
                    var origin=map.provenance ?? .unknown;origin.imported=true;map.provenance=origin
                    let key=manifest.fingerprint+"|"+map.mode
                    // Imported charts remain custom/unranked on either engine.
                    customMaps[key]=map;customMaps[key+"|Phonon"]=map
                }
                persist(customMaps,"MT.customMaps")
                library.append(track);persistLibrary()
                status="Vion imported · "+manifest.title+" · "+(result.signerFingerprint == nil ? "Unsigned":"Signature valid · author unverified")
            }catch{status="Vion import failed: "+error.localizedDescription}
        }
    }
    private func finishLoading() {
        analysisRequest=UUID()
        pendingTrack=nil;pendingTitle=nil;pendingArtist=nil;pendingCover=nil;pendingPalette=nil;analysisEngine=nil
        #if canImport(CPhonon)
        phononCancellation=nil
        #endif
        // Keep the loading slot alive across queued imports; do not flash Play.
        if !pendingImports.isEmpty { nextImport() }else{loading=false}
    }
    private func prepare(_ url: URL, existing: SavedTrack?, importedTitle: String? = nil, engineOverride:ChartEngine?=nil) {
        if playing{stop()}else{finished=false;player?.stop()}
        let previousDifficulty=difficulty
        let engine=engineOverride ?? chartEngine
        let request=UUID();analysisRequest=request
        loading = true
        status = "Analyzing rhythm and frequencies…"
        analysisProgress = 0
        pendingTrack=existing;pendingTitle=existing?.displayTitle ?? importedTitle
        pendingArtist=existing?.artist;pendingCover=nil;pendingPalette=nil;analysisEngine=engine
        let cached=engine==chartEngine ? existing.flatMap{preparedCache[$0.fingerprint]}:nil
        #if canImport(CPhonon)
        let token=engine == .phonon ? PhononCancellation():nil
        phononCancellation=token
        #endif
        let librarySnapshot=library
        let legacyProgress:(Double)->Void = {value in
            DispatchQueue.main.async {
                guard self.analysisRequest==request,value.isFinite,value*0.86>=self.analysisProgress else{return}
                self.analysisProgress=max(self.analysisProgress,min(0.86,value*0.86))
                self.status=value<0.25 ? "Reading audio…" : value<0.84 ? "Analyzing musical attacks…" : "Mapping tempo and sustained notes…"
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let tempCover=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
            do {
                // Read artwork and metadata before the expensive analysis; reuse them at commit.
                var metadata=existing?.metadata ?? TrackMetadata.read(url,cover:tempCover)
                let previewURL=existing.flatMap{Self.displayCoverURL($0)} ?? tempCover
                let previewPalette=ThemeStyle.coverPalette(previewURL)
                let previewImage=CoverCache.shared.image(previewURL)
                let previewTitle=existing?.displayTitle ?? metadata.title ?? importedTitle
                let previewArtist=existing?.artist ?? metadata.artist
                DispatchQueue.main.async {
                    guard self.analysisRequest==request else{return}
                    self.pendingTitle=previewTitle;self.pendingArtist=previewArtist
                    self.pendingCover=previewImage;self.pendingPalette=previewPalette
                }
                let fingerprint = try existing?.fingerprint ?? Self.fingerprint(url)
                let chart:MusicAnalysis
                if let cached {chart=cached.analysis}
                else{
                    #if canImport(CPhonon)
                    if let token {
                        chart=try PhononV3.prepare(url,fingerprint:fingerprint,token:token){stage,value in
                            DispatchQueue.main.async {
                                guard self.analysisRequest==request,value.isFinite else{return}
                                self.analysisProgress=max(self.analysisProgress,min(0.85,value*0.85))
                                if self.analysisProgress<=0.85{self.status=stage.rawValue}
                            }
                        }
                    }else{
                        chart=try Self.cachedAnalysis(url,fingerprint:fingerprint,progress:legacyProgress)
                    }
                    #else
                    chart=try Self.cachedAnalysis(url,fingerprint:fingerprint,progress:legacyProgress)
                    #endif
                }
                let envelope=(try? Self.colorEnvelope(url,fingerprint:fingerprint)) ?? ColorLoudnessEnvelope(levels:[])
                let colorScore=BeatReactiveColorScores(analysis:chart,envelope:envelope,phonon:engine == .phonon)
                let preparedPlayer=try AVAudioPlayer(contentsOf:url)
                let measuredDuration=preparedPlayer.duration
                var maps=cached?.maps ?? [:]
                var reports=cached?.reports ?? []
                if cached==nil {
                    for (index,mode) in Difficulty.allCases.enumerated() {
                        let map:[Note]
                        #if canImport(CPhonon)
                        try token?.check()
                        if let events=chart.phonon,engine == .phonon {
                            DispatchQueue.main.async {if self.analysisRequest==request{self.status=PhononStage.patterns.rawValue}}
                            map=PhononAudio.chart(events,fingerprint:fingerprint,duration:measuredDuration,difficulty:mode)
                            DispatchQueue.main.async {if self.analysisRequest==request{self.status=PhononStage.validation.rawValue}}
                        }else{
                            map=TileRules.chart(chart,duration:measuredDuration,difficulty:mode,engine:engine)
                        }
                        #else
                        map=TileRules.chart(chart,duration:measuredDuration,difficulty:mode,engine:engine)
                        #endif
                        let report=ChartReport.inspect(map,duration:measuredDuration,mode:mode,analysis:chart)
                        maps[mode.rawValue]=report.valid || engine != .phonon ? map:[]
                        reports.append(report)
                        DispatchQueue.main.async {
                            guard self.analysisRequest==request else{return}
                            self.analysisProgress=max(self.analysisProgress,min(0.99,0.86+Double(index+1)*0.025))
                            if engine != .phonon {self.status="Checking \(mode.rawValue) chart…"}
                        }
                    }
                }
                preparedPlayer.enableRate=true;preparedPlayer.rate=1
                if existing != nil{preparedPlayer.prepareToPlay()}
                if metadata.lyrics==nil{metadata.lyrics=TrackMetadata.readLyrics(url)}
                let keys=cached?.keys ?? Dictionary(uniqueKeysWithValues:Difficulty.allCases.map{($0.rawValue,Self.recordKey(maps[$0.rawValue] ?? [],engine:engine,mode:$0,phononRevision:chart.phonon?.mode == "Neural separation 3.0" ? 3:2))})
                let artworkTrack=existing ?? librarySnapshot.first(where:{$0.fingerprint==fingerprint})
                let coverURL=artworkTrack.flatMap{Self.displayCoverURL($0)} ?? tempCover
                let coverPalette=ThemeStyle.coverPalette(coverURL)
                _ = CoverCache.shared.image(coverURL)
                let preparedLyrics=LyricTimeline(artworkTrack?.userLyrics ?? metadata.lyrics ?? "")
                DispatchQueue.main.async {
                    var newlyCopied: URL?
                    defer { try? FileManager.default.removeItem(at:tempCover) }
                    defer { if existing == nil { try? FileManager.default.removeItem(at: url) } }
                    guard self.analysisRequest==request else{return}
                    do {
                        #if canImport(CPhonon)
                        try token?.check()
                        #endif
                        let folder = try Self.trackFolder()
                        let duplicate = self.library.first(where: { $0.fingerprint == fingerprint })
                        let id = existing?.id ?? duplicate?.id ?? UUID()
                        let filename = existing?.filename ?? duplicate?.filename ?? (id.uuidString + (url.pathExtension.isEmpty ? "" : "." + url.pathExtension))
                        let dst = folder.appendingPathComponent(filename)
                        if existing == nil, !FileManager.default.fileExists(atPath:dst.path) {
                            try FileManager.default.copyItem(at:url,to:dst)
                            newlyCopied = dst
                        }
                        let p = existing != nil ? preparedPlayer : try AVAudioPlayer(contentsOf:dst)
                        let mode = Difficulty(rawValue: existing?.lastDifficulty ?? duplicate?.lastDifficulty ?? previousDifficulty.rawValue) ?? .normal
                        let notes = maps[mode.rawValue] ?? []
                        let customKey=fingerprint+"|"+mode.rawValue+(engine == .phonon ? "|Phonon":"")
                         let imported=self.customMaps[customKey]?.normalized(for:mode) ?? []
                         guard !notes.isEmpty || ChartReport.inspect(imported,duration:p.duration,mode:mode,analysis:chart).valid else { throw NSError(domain:"MagicTiles.Audio",code:1,userInfo:[NSLocalizedDescriptionKey:"No playable musical attacks detected in this audio file."]) }
                        p.delegate = self
                        p.numberOfLoops = 0
                        p.enableRate = true
                        p.rate = 1
                        var track = existing ?? duplicate ?? SavedTrack(id:id,title:importedTitle ?? "Untitled",filename:filename,fingerprint:fingerprint,duration:p.duration)
                        // Merge current records and favorites rather than overwriting them with a stale snapshot.
                        if let current=self.library.first(where:{$0.id==id}) { track=current }
                        var changed=false
                        if track.metadata==nil {
                            var info=metadata
                            if info.artwork, let cover=Self.coverURL(track), let bytes=try? Data(contentsOf:tempCover) {
                                do { try bytes.write(to:cover,options:.atomic);CoverCache.shared.invalidate(cover) } catch { info.artwork=false }
                            } else { info.artwork=false }
                            track.metadata=info;changed=true
                        }else if track.metadata?.lyrics==nil{
                            track.metadata?.lyrics=metadata.lyrics;changed=true
                        }
                        if track.bpm != chart.bpm {track.bpm=chart.bpm;changed=true}
                        if existing==nil && duplicate==nil {track.addedAt=Date();changed=true}
                        if let i=self.library.firstIndex(where:{$0.id==id}) {if changed{self.library[i]=track}}
                        else{self.library.append(track);changed=true}
                        if changed{self.persistLibrary()}
                        if self.chartEngine != engine{
                            self.chartEngine=engine
                            UserDefaults.standard.set(engine.rawValue,forKey:ChartEngine.storageKey)
                            self.preparedCache.removeAll()
                            self.preparedOrder.removeAll()
                        }
                        self.preparedCache[fingerprint]=PreparedSong(analysis:chart,maps:maps,reports:reports,keys:keys)
                        self.preparedOrder.removeAll{$0==fingerprint};self.preparedOrder.append(fingerprint)
                        if self.preparedOrder.count>self.preparedLimit{let old=self.preparedOrder.removeFirst();self.preparedCache.removeValue(forKey:old)}
                        self.file = dst; self.player = p
                        self.artworkRequest=UUID()
                        self.lyricTicker=preparedLyrics
                        self.backgroundSeed=BackdropVariation.seed(fingerprint)
                        ThemeStyle.adaptivePalette=coverPalette
                        self.selectedTrackID = id
                        self.artworkRevision+=1
                        self.duration = p.duration
                        self.rawChart = chart
                        self.motionRequest=UUID()
                        self.motionTimeline=MotionDesignTimeline(chart)
                        self.colorTimeline=colorScore
                        self.preparedCharts=maps;self.preparedKeys=keys;self.chartReports=reports; self.detectedAttacks=chart.events.count
                        self.detectedBPM = chart.bpm
                        self.difficulty = mode
                        self.title = track.displayTitle
                        self.status = "\(track.timeLabel) · \(notes.count) tiles"
                        self.applyCustomMap()
                        if existing==nil{self.syncProgress()}
                        self.analysisProgress=1
                        self.finishLoading()
                    } catch {
                        if let copied = newlyCopied { try? FileManager.default.removeItem(at:copied) }
                        self.status = error is CancellationError ? "Analysis cancelled.": "Audio import failed: " + error.localizedDescription
                        self.finishLoading()
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at:tempCover)
                if existing == nil { try? FileManager.default.removeItem(at:url) }
                DispatchQueue.main.async {
                    guard self.analysisRequest==request else{return}
                    self.status = error is CancellationError ? "Analysis cancelled.":error.localizedDescription; self.finishLoading()
                }
            }
        }
    }

    // Independent of chart engine and chart caches. Stream actual stereo PCM
    // once, off the main thread; never normalize quiet songs into loud ones.
    private static func colorEnvelope(_ url:URL,fingerprint:String)throws->ColorLoudnessEnvelope {
        let root=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder=root.appendingPathComponent("BeatColor",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let cache=folder.appendingPathComponent("rms-v1-"+fingerprint+".json")
        if let data=try? Data(contentsOf:cache),let values=try? JSONDecoder().decode([Double].self,from:data),
           !values.isEmpty,values.allSatisfy({$0.isFinite && $0>=0}) {return ColorLoudnessEnvelope(levels:values)}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format=file.processingFormat
        guard format.sampleRate.isFinite,format.sampleRate>0,
              let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192) else{throw CocoaError(.fileReadCorruptFile)}
        var rms=ColorRMSAccumulator(sampleRate:format.sampleRate)
        while file.framePosition<file.length {
            try file.read(into:buffer,frameCount:8192)
            let n=Int(buffer.frameLength),channels=Int(format.channelCount)
            guard n>0,channels>0,let data=buffer.floatChannelData else{break}
            for i in 0..<n {
                var power=0.0
                for c in 0..<channels {let v=Double(data[c][i]);power+=v*v}
                rms.add(power:power/Double(channels))
            }
        }
        let values=rms.finish()
        if let data=try? JSONEncoder().encode(values){try? data.write(to:cache,options:.atomic)}
        return ColorLoudnessEnvelope(levels:values)
    }
    private static func cachedAnalysis(_ url: URL, fingerprint: String, progress: @escaping (Double)->Void) throws -> MusicAnalysis {
        let root = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder = root.appendingPathComponent("MusicAnalysis",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let cache = folder.appendingPathComponent("v\(MusicAnalyzer.cacheVersion)-\(fingerprint).json")
        if let data = try? Data(contentsOf:cache), let analysis = try? JSONDecoder().decode(MusicAnalysis.self,from:data) {
            progress(1)
            return analysis
        }
        if let oldRoot=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first {
            let old=oldRoot.appendingPathComponent("MusicAnalysis").appendingPathComponent(cache.lastPathComponent)
            if let data=try? Data(contentsOf:old),let analysis=try? JSONDecoder().decode(MusicAnalysis.self,from:data) {
                do{try data.write(to:cache,options:.atomic);try? FileManager.default.removeItem(at:old)}catch{}
                progress(1);return analysis
            }
        }
        let analysis = try analyze(url,progress:progress)
        if let data = try? JSONEncoder().encode(analysis) { try? data.write(to:cache,options:.atomic) }
        return analysis
    }

    static func analyze(_ url: URL, progress: @escaping (Double)->Void) throws -> MusicAnalysis {
        let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format = file.processingFormat
        let divisor = max(1,Int((format.sampleRate/22050).rounded()))
        let sampleRate = format.sampleRate/Double(divisor)
        let capacity: AVAudioFrameCount = 8192
        guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else { throw CocoaError(.fileReadCorruptFile) }
        // Decode and decimate one small chunk at a time; FFT keeps only
        // its active window and compact per-hop spectral features.
        var accumulator:Float=0
        var accumulated=0
        var previous = -1
        let expected=Int((file.length+Int64(divisor)-1)/Int64(divisor))
        return try MusicAnalyzer.analyzeStreaming(sampleCount:expected,sampleRate:sampleRate,nextChunk:{
            var chunk:[Float]=[]
            while chunk.isEmpty && file.framePosition<file.length {
                try file.read(into:buffer,frameCount:capacity)
                let count=Int(buffer.frameLength)
                guard count>0,let channels=buffer.floatChannelData else{break}
                let channelsCount=Int(format.channelCount)
                for i in 0..<count {
                    var value:Float=0
                    for c in 0..<channelsCount{value+=channels[c][i]}
                    accumulator+=value/Float(max(1,channelsCount));accumulated+=1
                    if accumulated==divisor{chunk.append(accumulator/Float(divisor));accumulator=0;accumulated=0}
                }
            }
            if file.framePosition>=file.length && accumulated>0 {
                chunk.append(accumulator/Float(accumulated));accumulator=0;accumulated=0
            }
            return chunk
        }) {value in
            let percent=Int(value*100)
            if percent != previous {previous=percent;progress(value)}
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.player === player, self.playing, !self.failed, !self.preRoll, !self.reachedEnd else { return }
            if flag {
                // AVAudioPlayer delegate signals the actual end of the original file.
                self.audioEndHost = CACurrentMediaTime()
                if self.clockCorrection<=0 { self.completeAudioEnd() }
            } else {
                if self.multiplayerMode != nil { self.multiplayerAudioInterrupted=true;return }
                self.pauseAt=CACurrentMediaTime();self.suspendHolds();self.paused = true
                self.feedback = "Playback interrupted"
            }
        }
    }

    @Published private(set) var multiplayerMode: MPMode?
    @Published private(set) var multiplayerContinuePending=false
    private var multiplayerContinues=0
    private var multiplayerEvent: ((MPStats)->Void)?
    private var multiplayerState="playing"
    private var multiplayerAudioInterrupted=false
    private var multiplayerPreviousPalette: ThemeStyle.Palette?

    func multiplayerMap(for track: SavedTrack,difficulty mode: Difficulty,engine: ChartEngine)->[Note]? {
        if selectedTrackID==track.id, difficulty==mode, chartEngine==engine, chartPlayable { return notes }
        guard chartEngine==engine else { return nil }
        return preparedCache[track.fingerprint]?.maps[mode.rawValue]
    }

    @MainActor func saveMultiplayerSong(_ item: MPMaterial) async throws {
        guard !library.contains(where:{$0.fingerprint==item.song.audio.sha}) else { return }
        let id=UUID(), filename=id.uuidString+"."+item.song.ext
        let folder=try Self.trackFolder()
        let audio=folder.appendingPathComponent(filename)
        let cover=folder.appendingPathComponent(id.uuidString+".jpg")
        try await Task.detached(priority:.utility) {
            do {
                try FileManager.default.copyItem(at:item.audio,to:audio)
                if let artwork=item.cover { try FileManager.default.copyItem(at:artwork,to:cover) }
            } catch {
                try? FileManager.default.removeItem(at:audio)
                try? FileManager.default.removeItem(at:cover)
                throw error
            }
        }.value
        if library.contains(where:{$0.fingerprint==item.song.audio.sha}) {
            try? FileManager.default.removeItem(at:audio);try? FileManager.default.removeItem(at:cover)
            return
        }
        var track=SavedTrack(id:id,title:item.song.title,filename:filename,fingerprint:item.song.audio.sha,duration:item.song.duration)
        track.userArtist=item.song.artist;track.userLyrics=item.chart.lyrics;track.bpm=item.chart.bpm;track.addedAt=Date()
        library.insert(track,at:0);persistLibrary()
    }

    func startMultiplayer(_ item: MPMaterial,at start: Double,playerID:String,event:@escaping (MPStats)->Void) throws {
        guard let assigned=item.chart.notes(for:playerID),!assigned.isEmpty else{throw MPFileError.invalid}
        let p=try AVAudioPlayer(contentsOf:item.audio)
        try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
        try AVAudioSession.sharedInstance().setActive(true)
        player=p;p.delegate=self;p.enableRate=true;p.volume=Float(GamePreferences.volume)
        duration=item.song.duration;notes=assigned;title=item.song.title
        difficulty=Difficulty(rawValue:item.song.difficulty) ?? .normal
        rawChart=MusicAnalysis(events:assigned.map{MusicEvent(time:$0.time,strength:0.6)},bpm:item.chart.bpm)
        // Do not mistake player-assigned chart notes for the full music.
        motionTimeline=nil;colorTimeline=nil
        let request=UUID();motionRequest=request
        let audioURL=item.audio, fingerprint=item.song.audio.sha
        DispatchQueue.global(qos:.utility).async { [weak self] in
            guard let analysis=try? Self.cachedAnalysis(audioURL,fingerprint:fingerprint,progress:{_ in}) else{return}
            let timeline=MotionDesignTimeline(analysis)
            let envelope=(try? Self.colorEnvelope(audioURL,fingerprint:fingerprint)) ?? ColorLoudnessEnvelope(levels:[])
            let colorScore=BeatReactiveColorScores(analysis:analysis,envelope:envelope,phonon:false)
            DispatchQueue.main.async {
                guard let self=self,self.motionRequest==request,self.multiplayerMode != nil else{return}
                self.motionTimeline=timeline
                self.colorTimeline=colorScore
            }
        }
        detectedBPM=item.chart.bpm
        lyricTicker=LyricTimeline(item.chart.lyrics)
        backgroundSeed=BackdropVariation.seed(item.song.audio.sha)
        multiplayerPreviousPalette=ThemeStyle.adaptivePalette
        ThemeStyle.adaptivePalette=ThemeStyle.coverPalette(item.cover)
        multiplayerMode=item.song.mode;multiplayerEvent=event
        multiplayerContinues=0;multiplayerContinuePending=false;multiplayerState="playing";multiplayerAudioInterrupted=false
        score=0;combo=0;perfectChain=0;best=0
        lap=0;lastMedal=0;medalIndex=0;shieldRemaining=0;goldenMedalHosts.removeAll()
        runOffsetMS=AudioTiming.offset(for:AudioTiming.routeKey)
        applyRate(1);resetLap()
        startAt=start;clock=min(0,CACurrentMediaTime()-start)-clockCorrection
        waitingForStart=false;paused=false;failed=false;finished=false;playing=true
        beginSession()
    }

    func multiplayerStats()->MPStats {
        MPStats(score:score,combo:combo,perfect:session?.perfect ?? 0,great:session?.great ?? 0,
                cool:session?.cool ?? 0,miss:session?.totalMisses ?? 0,
                progress:min(1,max(0,clock/max(duration,0.01))),state:multiplayerState,continues:multiplayerContinues,
                xpSeconds:Int(min(1800,max(0,session?.xpSeconds ?? 0))))
    }

    func continueMultiplayer() {
        guard playing,multiplayerContinuePending,multiplayerMode != .survival,multiplayerMode != .ensemble else { return }
        multiplayerContinuePending=false;multiplayerContinues+=1
        score=max(0,score-50);combo=0;perfectChain=0
        shieldRemaining=2;shieldLastHost=CACurrentMediaTime()
        failedNote=nil;missedTouch=nil;feedback="SHIELD";multiplayerState="playing"
        multiplayerEvent?(multiplayerStats())
    }

    private func endMultiplayer(_ state:String) {
        guard playing,multiplayerMode != nil else { return }
        multiplayerState=state;multiplayerContinuePending=false
        player?.stop();playing=false;waitingForStart=false
        holds=[:];fingers=[:]
        multiplayerEvent?(multiplayerStats())
    }

    func exitMultiplayer() {
        player?.stop();player=nil;session=nil;playing=false;waitingForStart=false;failed=false
        ThemeStyle.adaptivePalette=multiplayerPreviousPalette;multiplayerPreviousPalette=nil
        multiplayerMode=nil;multiplayerContinuePending=false;multiplayerEvent=nil
        motionRequest=UUID();motionTimeline=nil;colorTimeline=nil
    }

    private func completeAudioEnd() {
        guard !reachedEnd else { return }
        reachedEnd=true; audioEndHost=nil; clock=duration
        for id in Array(holds.keys) {
            guard let hold=holds[id],notes.indices.contains(id) else{continue}
            let valid=TileRules.holdContact(notes[id],at:min(clock,hold.end),x:hold.x,y:hold.y)
            completeHold(id,partial:!valid || clock<hold.end)
        }
        if multiplayerMode != nil {
            guard playing else{return}
            if (multiplayerMode == .survival || multiplayerMode == .ensemble) && notes.contains(where:{!successful.contains($0.id)}) {
                fail(notes.first(where:{!successful.contains($0.id)})?.id);return
            }
            for note in notes where !successful.contains(note.id) { skipNote(note.id) }
            endMultiplayer("finished");return
        }
        if shieldRemaining>0 { for note in notes where !successful.contains(note.id) { skipNote(note.id) } }
        if let missed=notes.first(where:{!successful.contains($0.id)}) { fail(missed.id) }
        else { advanceLap() }
    }
    func start() {
        guard !loading, player != nil, chartPlayable else { return }
        cancelResumeCountdown();clearStageTransition()
        if playing {saveSession()}
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
        try? AVAudioSession.sharedInstance().setActive(true)
        runOffsetMS=AudioTiming.offset(for:AudioTiming.routeKey)
        player?.stop()
        lap = 0; clearedStars = false; shieldRemaining = 0; lastMedal = 0; medalIndex = 0; medalAt = -100; goldenMedalHosts.removeAll()
        applyRate(1)
        resetLap()
        haptics.prepare()
        removed = []; successful = []; score = 0; combo = 0; perfectChain = 0; feedback = ""; clock = -1.3-clockCorrection
        reachedEnd = false; nextMissIndex = 0; hitEffect = nil; pairEffect = nil
        holds = [:]; fingers = [:]; suspendedHolds=[:]; failed = false; failedNote = nil
        preRoll = true; waitingForStart = true
        finished = false; paused = false; playing = true
        player?.volume=Float(GamePreferences.volume)
        beginSession()
    }
    func beginRound() {
        guard waitingForStart else { return }
        waitingForStart = false; startAt = CACurrentMediaTime() + 1.3
    }
    func stop() {
        let wasPlaying=playing
        cancelResumeCountdown();clearStageTransition()
        if playing { if !failed && score>0{recordResult(completed:false)};saveSession() }
        player?.stop(); playing = false; paused = false; waitingForStart = false
        finished = false; failed = false; holds = [:]; fingers = [:]; suspendedHolds=[:]; releasedHolds = [:]; shieldRemaining = 0; missedTouch = nil
        if wasPlaying{syncProgress()}
    }
    func cancelResumeCountdown(){
        resumeDeadline=nil;resumeRemaining=0
    }
    func pauseForInterruption(){
        if multiplayerMode != nil {
            if playing && !preRoll { multiplayerAudioInterrupted=true }
            return
        }
        cancelResumeCountdown()
        if playing && !paused && !failed{togglePause()}
    }
    func togglePause() {
        guard playing, !failed, multiplayerMode==nil else { return }
        if paused {
            guard resumeDeadline==nil else{return}
            resumeDeadline=CACurrentMediaTime()+2
            resumeRemaining=2
        }else{
            cancelResumeCountdown()
            lastXPInputHost = -.infinity
            pauseAt=CACurrentMediaTime();player?.pause();paused=true
            suspendHolds()
        }
    }
    private func resumeAfterCountdown(){
        cancelResumeCountdown()
        guard playing,paused,!failed else{return}
        if waitingForStart {
            paused=false;return
        }
        do {
            if preRoll {
                let elapsed=CACurrentMediaTime()-pauseAt
                startAt+=elapsed
                if let deadline=stageDeadline{stageDeadline=deadline+elapsed}
            }
            else if let end=audioEndHost { audioEndHost=end+CACurrentMediaTime()-pauseAt }
            else {
                try? AVAudioSession.sharedInstance().setActive(true)
                guard player?.play() == true else { feedback = "Tap to resume audio"; return }
                smoothClock.reset(audio: player?.currentTime ?? clock, host: CACurrentMediaTime())
            }
            shieldLastHost = CACurrentMediaTime()
            sessionHost=nil
            paused = false
        }
    }
    func tick() {
        if paused,let deadline=resumeDeadline {
            let left=max(0,deadline-CACurrentMediaTime())
            if left<=0 {resumeAfterCountdown()}
            else{resumeRemaining=left}
            return
        }
        guard playing, !paused, !failed, !waitingForStart, let p = player else { return }
        let frameHost = CACurrentMediaTime()
        if let deadline=stageDeadline{
            let left=max(0,deadline-frameHost)
            if left>0{stageRemaining=left;return}
            clearStageTransition();sessionHost=nil
        }
        if let previous=sessionHost, !preRoll {
            let delta=min(0.2,max(0,frameHost-previous))
            session?.seconds += delta
            if p.isPlaying, !multiplayerContinuePending, UIApplication.shared.applicationState == .active,
               frameHost-lastXPInputHost<=4 || !holds.isEmpty {
                let active=(session?.xpSeconds ?? 0)+delta
                session?.xpSeconds=active
            }
        }
        sessionHost=frameHost
        let currentMaxRate=max(session?.maxRate ?? 1,playbackRate)
        session?.maxRate=currentMaxRate
        let wasPreRoll = preRoll
        if preRoll {
            let raw = (frameHost-startAt)*playbackRate
            clock = raw-clockCorrection
            if raw >= 0 {
                let position=multiplayerMode == nil ? 0:max(0,frameHost-startAt)
                if multiplayerMode != nil && position>=duration { completeAudioEnd();return }
                p.currentTime = position
                preRoll = false
                clock = position-clockCorrection
                p.rate = Float(playbackRate)
                if !p.play() {
                    if multiplayerMode != nil { multiplayerAudioInterrupted=true;return }
                    pauseAt=frameHost;suspendHolds();paused=true
                    feedback="Tap to resume audio"
                    return
                }
                smoothClock.reset(audio:position,host:CACurrentMediaTime())
            }
        } else {
            if reachedEnd { return }
            if multiplayerMode != nil && (multiplayerAudioInterrupted || !p.isPlaying) && audioEndHost==nil {
                let position=max(0,frameHost-startAt)
                if position>=duration { completeAudioEnd();return }
                try? AVAudioSession.sharedInstance().setActive(true)
                p.currentTime=position
                guard p.play() else { return }
                multiplayerAudioInterrupted=false
                smoothClock.reset(audio:position,host:frameHost)
            }
            // isPlaying can also be false after an interruption. Only the
            // successful completion delegate ends the song.
            if let end=audioEndHost {
                clock=min(duration,max(clock,duration-clockCorrection+(frameHost-end)*playbackRate))
                if clock>=duration { completeAudioEnd(); return }
            } else if !p.isPlaying {
                if clock < duration - 0.3 {
                    pauseAt=frameHost;suspendHolds();paused = true
                    feedback = "Tap to resume audio"
                }
                return
            } else {
            let host = CACurrentMediaTime()
            clock = min(duration,smoothClock.advance(audio:p.currentTime,host:host,rate:playbackRate)-clockCorrection)
            if lap >= 2 {
                let nextRate = RunTempo.rate(lap:lap,progress:clock/max(0.01,duration))
                if nextRate-playbackRate >= 0.01 {
                    applyRate(nextRate)
                }
            }
            }
        }
        let medal = min(6,Int(floor(medalProgress*6+1e-8)))
        if medal != 3 && medal != 6 { showMedal(medal) }
        if !tileEffects.isEmpty {
            let live = tileEffects.filter { clock-$0.time < $0.rate*0.85 }
            if live.count != tileEffects.count { tileEffects = live }
        }
        // Wall-clock protection, independent of playback speed; pauses and preroll do not consume it.
        let protectedThisFrame = shieldRemaining > 0
        if protectedThisFrame {
            if !wasPreRoll && p.isPlaying {
                shieldRemaining = ShieldRules.remaining(shieldRemaining,elapsed:frameHost-shieldLastHost)
            }
            shieldLastHost = frameHost
        }
        if !releasedHolds.isEmpty {
            let visible = releasedHolds.filter { $0.value.fade(at:clock) > 0 }
            if visible.count != releasedHolds.count { releasedHolds = visible }
        }
        for id in Array(holds.keys) {
            guard var hold = holds[id], notes.indices.contains(id) else { continue }
            let note = notes[id]
            // Even a stationary finger must remain on the moving tile.
            // Test the exact tail deadline, not a later display frame.
            if !TileRules.holdContact(note,at:min(clock,hold.end),x:hold.x,y:hold.y){
                completeHold(id,partial:true)
                continue
            }
            hold.updateFill(at:min(clock,hold.end))
            if note.isSlide {updateSlide(note,&hold)}
            holds[id]=hold
            if clock>=hold.end {completeHold(id)}
        }
        // Missing a tile means it actually left the screen, not that it
        // passed an arbitrary timing line. Holding a long tile protects it.
        while nextMissIndex < notes.count {
            let note = notes[nextMissIndex]
            if successful.contains(note.id) { nextMissIndex += 1; continue }
            if !TileRules.expired(note,at:clock) { break }
            if holds[note.id] != nil { break }
            if protectedThisFrame || multiplayerContinuePending { skipNote(note.id); nextMissIndex += 1; continue }
            fail(note.id); return
        }
    }

    private func skipNote(_ id: Int) {
        if !successful.contains(id){registerMiss(id,shielded:true)}
        removed.insert(id); successful.insert(id)
        holds.removeValue(forKey:id);suspendedHolds.removeValue(forKey:id)
        fingers = fingers.filter { $0.value != id }
    }

    func revive() {
        guard playing, failed, let p = player else { return }
        // Continue resets points, not cumulative run statistics.
        score = 0; combo = 0; perfectChain = 0
        sessionHost=nil;recordThreshold=best;newRecordOnFailure=false
        tileEffects=[]
        if let id = failedNote { skipNote(id) }
        for note in notes where TileRules.expired(note,at:clock) && !successful.contains(note.id) {
            skipNote(note.id)
        }
        failedNote = nil; missedTouch = nil; failed = false; paused = false
        hitEffect = nil; pairEffect = nil
        shieldRemaining = ShieldRules.duration
        shieldLastHost = CACurrentMediaTime()
        feedback = "SHIELD"
        if GamePreferences.vibration>0 {UINotificationFeedbackGenerator().notificationOccurred(.success)}
        if reachedEnd {
            for note in notes where !successful.contains(note.id) { skipNote(note.id) }
            saveSession(finalize:false)
            advanceLap()
            return
        }
        saveSession(finalize:false)
        if preRoll {
            startAt = shieldLastHost-(clock+clockCorrection)/playbackRate
        } else if audioEndHost != nil {
            audioEndHost=shieldLastHost-(clock-duration+clockCorrection)/playbackRate
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            p.rate = Float(playbackRate)
            smoothClock.reset(audio:p.currentTime,host:shieldLastHost)
            clock = p.currentTime-clockCorrection
            if !p.play() {pauseAt=CACurrentMediaTime();suspendHolds();paused=true;feedback="Tap to resume audio"}
        }
    }

    func fail(_ id: Int?, touch: CGPoint? = nil) {
        guard playing, !failed else { return }
        lastXPInputHost = -.infinity
        if let mode=multiplayerMode {
            guard !multiplayerContinuePending else { return }
            combo=0;perfectChain=0;feedback="MISS"
            registerMiss(id)
            if let id { skipNote(id) }
            for held in Array(holds.keys) { skipNote(held) }
            fingers=[:];suspendedHolds=[:]
            if GamePreferences.vibration>0 { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            if mode == .survival || mode == .ensemble { endMultiplayer("eliminated") }
            else {
                multiplayerContinuePending=true;multiplayerState="continue"
                multiplayerEvent?(multiplayerStats())
            }
            return
        }
        player?.pause()
        missedTouch = touch
        failed = true; failedNote = id
        combo = 0; perfectChain = 0; feedback = "MISS"
        registerMiss(id)
        // If a simultaneous pair or several already-expired notes were
        // missed together, count them now, not only after Continue.
        for note in notes where !successful.contains(note.id) && holds[note.id]==nil && (reachedEnd || TileRules.expired(note,at:clock)){
            registerMiss(note.id)
        }
        newRecordOnFailure = !customActive && score>recordThreshold
        holds = [:]; fingers = [:]; suspendedHolds=[:]; recordResult(completed: false)
        saveSession(finalize:false)
        if GamePreferences.vibration>0 {UINotificationFeedbackGenerator().notificationOccurred(.error)}
    }

    func finish() {
        player?.stop(); playing = false; paused = false; finished = true
        holds = [:]; fingers = [:]; suspendedHolds=[:]
        recordResult(completed: true)
        saveSession()
    }

    func award(_ note: Note, points: Int, y: Double, x: Double? = nil, rating: Int? = nil, timingMS: Double? = nil) {
        pairEffect = hitEffect.flatMap { clock-$0.time < 0.13 && $0.lane != note.lane ? $0 : nil }
        removed.insert(note.id); successful.insert(note.id)
        lastXPInputHost=CACurrentMediaTime()
        combo += 1
        score += points
        let quality = rating ?? points
        if quality>=3{session?.perfect += 1}else if quality==2{session?.great += 1}else{session?.cool += 1}
        let currentMaxCombo=max(session?.maxCombo ?? 0,combo)
        session?.maxCombo=currentMaxCombo
        if let ms=timingMS{session?.timingSum += ms;session?.timingCount += 1}
        perfectChain = quality >= 3 ? perfectChain + 1 : 0
        feedback = quality >= 3 ? "PERFECT" : quality == 2 ? "GREAT" : "COOL"
        let fx = HitEffect(lane:note.lane,noteTime:note.time,time:clock,perfect:quality >= 3,y:y,label:feedback,points:points,x:x,rate:playbackRate,timingMS:timingMS,floatingNote:note.hold>0 || note.isSlide ? note:nil)
        hitEffect = fx
        tileEffects.append(fx)
        if tileEffects.count > 24 { tileEffects.removeFirst(tileEffects.count-24) }
        if GamePreferences.vibration>0 {haptics.impactOccurred(intensity:CGFloat(GamePreferences.vibration));haptics.prepare()}
    }

    func hit(_ touchX: Double, at touchY: Double, finger: ObjectIdentifier, timestamp: Double) {
        guard playing, !paused, !failed, !waitingForStart,!multiplayerContinuePending,stageRemaining<=0,
              multiplayerMode==nil || !preRoll else { return }
        // The touch and renderer use the same normalized rectangles.
        // There is no lower-screen-only timing gate.
        let visible = TileRules.visible(notes, at: clock).filter {
            TileRules.contains($0,at:clock,x:touchX,y:touchY)
        }
        guard let note = visible.first(where: { !successful.contains($0.id) && holds[$0.id] == nil }) else {
            if visible.isEmpty && shieldRemaining <= 0 {
                fail(nil,touch:CGPoint(x:CGFloat(min(1,max(0,touchX))),y:CGFloat(min(1,max(0,touchY)))))
            }
            return
        }
        // UITouch timestamps use the same monotonic timebase as CACurrentMediaTime.
        let eventClock=TimingRules.eventClock(clock,delay:CACurrentMediaTime()-timestamp,rate:playbackRate)
        let timing=TimingRules.offsetMilliseconds(clock:eventClock,noteTime:note.time,rate:playbackRate)
        let points=TimingRules.points(clock:eventClock,noteTime:note.time)
        if note.hold > 0 {
            lastXPInputHost=CACurrentMediaTime()
            let tailTime = clock + max(0.10,(touchY-TileRules.top(note,at:clock))/note.scrollSpeed)
            var hold = ActiveHold(start:clock,end:min(duration,tailTime),points:points,y:touchY,x:touchX,timingMS:timing)
            if let saved=suspendedHolds.removeValue(forKey:note.id) {
                hold=saved.hold
                hold.start += max(0,clock-saved.clock)
                // Keep the original tail deadline: dragging/regrabbing cannot shorten the tile.
                hold.y=touchY;hold.x=touchX
                holds[note.id]=hold;fingers[finger]=note.id
                feedback=note.isSlide ? "SLIDE":"HOLD"
                return
            }
            let span=max(0.001,TileRules.bottom(note,at:clock)-TileRules.top(note,at:clock))
            let fraction=min(1,max(0,(TileRules.bottom(note,at:clock)-touchY)/span))
            hold.initialFill=fraction;hold.fillFraction=fraction
            if note.isSlide {
                // Do not replay vibration for arrows already below the initial touch.
                hold.arrowCount = SlideCheckpoints.passed(fraction,count:note.arrowCount)
                hold.tracked = fraction
                slideHaptics.prepare()
            }
            holds[note.id] = hold
            fingers[finger] = note.id
            feedback = !note.isSlide ? "HOLD" : "SLIDE"
            pairEffect = hitEffect.flatMap { clock-$0.time < 0.13 && $0.lane != note.lane ? $0 : nil }
            let fx = HitEffect(lane:note.lane,noteTime:note.time,time:clock,perfect:true,y:touchY,label:feedback,x:touchX,rate:playbackRate,timingMS:timing)
            hitEffect = fx; tileEffects.append(fx)
            if GamePreferences.vibration>0 {haptics.impactOccurred(intensity:CGFloat(GamePreferences.vibration));haptics.prepare()}
        } else {
            award(note,points:points,y:touchY,x:touchX,timingMS:timing)
        }
    }

    func move(_ finger: ObjectIdentifier, x: Double, y: Double) {
        guard playing, !paused, !failed, let id = fingers[finger],
              var hold = holds[id] else { return }
        guard notes.indices.contains(id) else{return}
        // Do not clamp an off-board touch back onto the playing field.
        // Exit is equivalent to lifting this specific finger immediately.
        if clock>=hold.end{
            completeHold(id)
            return
        }
        let note=notes[id]
        guard TileRules.holdContact(note,at:clock,x:x,y:y) else{
            completeHold(id,partial:true)
            return
        }
        hold.y=y;hold.x=x
        if note.isSlide {updateSlide(note,&hold)}
        holds[id]=hold
    }

    func completeHold(_ id: Int, partial: Bool = false) {
        guard let hold = holds.removeValue(forKey:id), notes.indices.contains(id) else { return }
        fingers = fingers.filter { $0.value != id }
        let fraction = partial ? min(1,max(0,(clock-hold.start)/max(0.01,hold.end-hold.start))) : 1
        let accuracy = !notes[id].isSlide ? 1.0 : hold.tracked
        let note = notes[id]
        var snapshot=hold
        snapshot.updateFill(at:clock)
        let fill=partial ? snapshot.fillFraction:1.0
        releasedHolds[id] = ReleasedHold(hold:hold,fraction:fill,time:clock,rate:playbackRate)
        let held=HoldRules.fraction(elapsed:clock-hold.start,required:note.hold)
        let quality=min(held,accuracy)
        let bonus = Int(Double(max(2,Int(note.hold*4)))*min(fraction,held)*accuracy)
        if !HoldRules.qualifies(quality) {
            if multiplayerMode == .ensemble {fail(id);return}
            removed.insert(id);successful.insert(id)
            score+=bonus;combo=0;perfectChain=0
            registerMiss(id)
            feedback="MISS"
            return
        }
        award(note,points:hold.points+bonus,y:hold.y,x:hold.x,rating:hold.points,timingMS:hold.timingMS)
    }

    func cancelTouch(_ finger:ObjectIdentifier) {
        guard fingers[finger] != nil else{return}
        if playing && !paused && !failed {togglePause()}
    }

    func release(_ finger: ObjectIdentifier) {
        guard let id = fingers.removeValue(forKey:finger), let hold = holds[id] else { return }
        guard playing, !paused, !failed else { return }
        completeHold(id,partial:clock+0.075 < hold.end)
    }

}

// Menu-only motion tokens; avoid applying avatar elasticity to ordinary controls.
struct MenuMotionButtonStyle:ButtonStyle {
    var scale:CGFloat=0.965
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View{
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? scale:1)
            .opacity(configuration.isPressed ? 0.90:1)
            .animation(reduced ? nil : (configuration.isPressed ? .easeOut(duration:0.14):.spring(response:0.26,dampingFraction:0.76)),value:configuration.isPressed)
            .contentShape(Rectangle())
    }
}
private struct MenuAnalysisProgress:View {
    let engine:ChartEngine?
    let status:String
    let progress:Double
    let accent:Color
    let canCancel:Bool
    let cancel:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var fraction:Double {progress.isFinite ? min(1,max(0,progress)):0}
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:9){
                if let engine {
                    EngineArtwork(engine:engine).frame(width:29,height:29).clipShape(RoundedRectangle(cornerRadius:6))
                }else{Image(systemName:"music.note").frame(width:29,height:29)}
                VStack(alignment:.leading,spacing:2){
                    Text(status).font(.caption.bold()).lineLimit(2)
                        .contentTransition(.opacity)
                        .animation(reduced ? nil:.easeOut(duration:0.16),value:status)
                    if let engine{Text(engine.title).font(.caption2).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
                if engine != nil{Text("\(Int(fraction*100))%").font(.caption.monospacedDigit()).foregroundStyle(accent)}
                if canCancel{
                    Button(action:cancel){Image(systemName:"xmark").font(.caption.bold()).frame(width:44,height:44)}
                        .buttonStyle(MenuMotionButtonStyle(scale:0.92)).accessibilityLabel("Cancel analysis")
                }
            }.frame(height:44)
            if engine == nil{
                ProgressView().tint(accent).frame(maxWidth:.infinity)
            }else{
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(accent).frame(width:geo.size.width*CGFloat(fraction))
                            .animation(reduced ? nil:.easeOut(duration:0.15),value:fraction)
                    }
                }.frame(height:4)
                    .accessibilityLabel("Analysis progress").accessibilityValue("\(Int(fraction*100)) percent")
            }
        }
    }
}

// The scroll geometry is only needed when the user opens a hero transition.
 // Keep it outside observable view state until that moment.
private final class SpectrumLibraryAnchors {
    var banner:CGRect = .zero
    var artwork:CGRect = .zero
}
struct ContentView: View {
    @StateObject private var soloGame = Game()
    @StateObject private var onlineGame = Game()
    @StateObject private var multiplayer = MultiplayerClient()
    @StateObject private var accounts = AccountStore()
    @StateObject private var social = SocialStore()
    @State private var socialPage:SocialPage?
    @State private var pendingFriendInvite:String?
    @State private var profileSheet=false
    @State private var profileAnchor:CGRect = .zero
    @State private var profileSource:CGRect = .zero
    @State private var profileTransitioning=false
    @State private var profileOpening=false
    @State private var profileFlying=false
    @State private var profileProgress=0.0
    // Native animatable subviews interpolate locally. Do not rebuild the
    // entire profile from a 120 Hz TimelineView.
    @State private var profileEntranceProgress=0.0
    @State private var profileClosing=false
    @State private var profileDestination:CGRect = .zero
    @State private var profilePalette=ThemeStyle.fallbackAdaptive
    @State private var profileThemeRevision=0
    @AppStorage("MT.customThemeRevision") private var customThemeRevision=0
    @State private var profileMotionTask:Task<Void,Never>?
    @State private var profileHaptic=UIImpactFeedbackGenerator(style:.soft)
    private var profilePaletteIdentity:String{
        guard let profile=accounts.profile else{return ""}
        return profile.id+"|"+String(profile.revision)+"|"+(profile.appearance ?? "")
    }
    private func prepareProfilePalette(){
        _ = ProfileMotion.backgroundEpoch
        if let profile=accounts.profile{
            let base=ThemeStyle.profilePalette(symbol:profile.avatar,jpeg:profile.avatarJpeg,accountID:profile.id)
            let appearance=ProfileAppearance.decode(profile.appearance)
            ThemeStyle.profileGameAppearance=appearance
            ThemeStyle.profileGamePalette=ThemeStyle.followingProfile(base,appearance:appearance)
            if let jpeg=profile.avatarJpeg{_ = ProfileAvatarCache.image(jpeg)}
            profilePalette=base
        }else{
            ThemeStyle.profileGameAppearance=nil
            ThemeStyle.profileGamePalette=nil
            profilePalette=ThemeStyle.fallbackAdaptive
        }
        profileThemeRevision += 1
    }
    private func profileDidOpen(){
        profileMotionTask?.cancel();profileMotionTask=nil
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction){
            profileFlying=false;profileTransitioning=false;profileOpening=false
        }
        if GamePreferences.vibration>0{
            profileHaptic.impactOccurred(intensity:CGFloat(GamePreferences.vibration))
        }
    }
    private func showProfile(from rect:CGRect,portal:CGRect?=nil,publicPreview:Bool=false){
        guard !profileSheet else{return}
        profileMotionTask?.cancel()
        profileTransitioning=false
        profileSource=rect;profilePortalSource=portal ?? rect;spectrumPublicProfile=publicPreview;profileDestination = .zero
        if GamePreferences.vibration>0{profileHaptic.prepare()}
        profileProgress=reduced ? 1:0
        profileEntranceProgress=profileProgress
        profileClosing=false
        profileTransitioning = !reduced;profileOpening = !reduced
        profileFlying = !reduced && accounts.profile != nil && !rect.isEmpty
        // Mount the destination at its final layout first. A single linear
        // phase then drives the opaque portal, the hero and all arrivals.
        profileSheet=true
        guard !reduced else{profileDidOpen();return}
        profileMotionTask=Task { @MainActor in
            // Preference delivery starts the reveal as soon as the real
            // destination is laid out. This is a one-frame fallback only.
            try? await Task.sleep(nanoseconds:16_000_000)
            guard !Task.isCancelled,profileOpening else{return}
            if profileDestination.isEmpty{profileFlying=false}
            beginProfileReveal()
        }
    }
    private func beginProfileReveal(){
        guard profileOpening else{return}
        profileOpening=false
        profileMotionTask?.cancel()
        // All reveal components share one model phase; SwiftUI interpolates
        // their local Animatable values rather than rebuilding the screen.
        if #available(iOS 17.0,*) {
            withAnimation(.linear(duration:ProfileMotion.openDuration),completionCriteria:.logicallyComplete){
                profileProgress=1;profileEntranceProgress=1
            } completion:{
                finishProfileMotion(target:1)
            }
        }else{
            withAnimation(.linear(duration:ProfileMotion.openDuration)){
                profileProgress=1;profileEntranceProgress=1
            }
        }
        // Completion callbacks can be interrupted when layout changes.
        // Never keep a modal transition locked indefinitely.
        profileMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:460_000_000)
            guard !Task.isCancelled,profileSheet,profileTransitioning,!profileClosing else{return}
            finishProfileMotion(target:1)
        }
    }
    private func finishProfileMotion(target:Double){
        guard profileSheet,profileTransitioning,!profileOpening,profileProgress==target else{return}
        if target==1 && !profileClosing{profileDidOpen()}
        else if target==0 && profileClosing{resetProfile()}
    }
    private func resetProfile(){
        profileMotionTask?.cancel();profileMotionTask=nil
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction){
            profileSheet=false;profileFlying=false;profileTransitioning=false
            profileOpening=false;profileClosing=false;profileProgress=0;profileEntranceProgress=0
        }
    }
    private func hideProfile(){
        guard profileSheet,!profileClosing else{return}
        profileMotionTask?.cancel()
        if reduced || profileOpening{resetProfile();return}
        profileClosing=true
        profileTransitioning=true
        profileFlying=accounts.profile != nil && !profileSource.isEmpty &&
            !profileDestination.isEmpty && UIScreen.main.bounds.intersects(profileDestination)
        // Retarget the same presentation phase; content arrival is not
        // reversed, so nested labels and cards do not shake on dismissal.
        if #available(iOS 17.0,*) {
            withAnimation(spectrumPublicProfile ? SpectrumStyle.closeMotion:ProfileMotion.motionClose,completionCriteria:.logicallyComplete){
                profileProgress=0
            } completion:{
                finishProfileMotion(target:0)
            }
        }else{
            withAnimation(spectrumPublicProfile ? SpectrumStyle.closeMotion:ProfileMotion.motionClose){profileProgress=0}
        }
        profileMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:spectrumPublicProfile ? 210_000_000:350_000_000)
            guard !Task.isCancelled,profileSheet,profileClosing else{return}
            resetProfile()
        }
    }
    @State private var artworkExpanded=false
    @AppStorage("MT.interfaceStyle") private var interfaceStyle="Spectrum"
    @State private var spectrumTab=1
    @State private var spectrumBanner:CGRect = .zero
    @State private var spectrumArt:CGRect = .zero
    @State private var spectrumLibraryAnchors=SpectrumLibraryAnchors()
    @State private var spectrumDestination:CGRect = .zero
    @State private var spectrumPreview=false
    @State private var spectrumPhase=0.0
    @State private var spectrumClosing=false
    @State private var spectrumFlying=false
    @State private var spectrumMotionTask:Task<Void,Never>?
    @State private var spectrumSweepRevision=0
    @ScaledMetric(relativeTo:.body) private var spectrumBannerHeight:CGFloat=150
    @State private var profilePortalSource:CGRect = .zero
    @State private var spectrumPublicProfile=false
    private var spectrumEnabled:Bool{interfaceStyle != "Legacy"}
    private var spectrumAccent:Color{SpectrumStyle.accent(menuAccent)}
    @Namespace private var difficultyMotion
    @Namespace private var librarySelectionMotion
    @Namespace private var libraryFilterMotion
    private var menuAccent:Color { menuPalette.accent }
    private var displayedTrack:SavedTrack? {
        if game.loading,let pending=game.pendingTrack{
            return game.library.first(where:{$0.id==pending.id}) ?? pending
        }
        if game.loading && game.pendingTitle != nil{return nil}
        return game.library.first(where:{$0.id==game.selectedTrackID})
    }
    private var displayedTitle:String {game.pendingTitle ?? game.title}
    private var menuPalette:ThemeStyle.Palette {
        game.menuPalette(for:theme)
    }
    private var displayedArtist:String {game.pendingTitle != nil ? (game.pendingArtist ?? "") : (displayedTrack?.artist ?? "Import or select a song")}
    private func toggleArtwork(_ expanded:Bool){
        guard !expanded || displayedTrack != nil || game.pendingTitle != nil else{return}
        withAnimation(reduced ? nil : .spring(response:expanded ? 0.42:0.32,dampingFraction:expanded ? 0.88:1,blendDuration:0)){artworkExpanded=expanded}
    }
    @State private var multiplayerOpen=false
    private var game: Game { onlineGame.playing ? onlineGame:soloGame }
    @State private var importing = false
    @State private var reportSheet = false
    @State private var settingsSheet=false
    @State private var statsSheet=false
    @State private var editorSheet=false
    @State private var playlistFilter:UUID?
    @State private var statsTrack:SavedTrack?
    private var spectrumStatisticsOverlay:some View{
        GeometryReader{safe in
            let insets=safe.safeAreaInsets
            ZStack{
                if spectrumEnabled,let track=statsTrack{
                    TrackResultsScreen(game:game,trackID:track.id,onClose:{openTrackStatistics(nil)})
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .padding(insets)
                        .background(SpectrumStyle.base)
                        .transition(reduced ? .identity:.spectrumPageSweep(accent:SpectrumStyle.accent(menuAccent)))
                        .zIndex(30)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .ignoresSafeArea()
        }.allowsHitTesting(spectrumEnabled && statsTrack != nil)
    }
    private func openTrackStatistics(_ track:SavedTrack?){
        withAnimation(spectrumEnabled && !reduced ? .linear(duration:0.58):nil){statsTrack=track}
    }
    @State private var deleteTrack:SavedTrack?
    @State private var playlistTrack:SavedTrack?
    @State private var deleteError=""
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var query = ""
    @State private var filter = "All"
    @State private var sort = "Recent"
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func openSocial(_ page:SocialPage){
        guard !game.playing,!profileTransitioning else{return}
        if accounts.signedIn{social.message="";socialPage=page}
        else if !profileSheet{showProfile(from:profileAnchor)}
    }
    private func inviteFriend(_ id:String){
        guard accounts.signedIn,!game.playing else{return}
        if let room=multiplayer.room{
            guard multiplayer.host,room.phase=="lobby",room.members.count<4 else{social.message="Open your own available room to invite friends.";return}
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:room.code),success:"Invitation sent.")}
        }else{
            guard !multiplayer.active,!multiplayer.busy else{social.message="Wait until your room is connected.";return}
            pendingFriendInvite=id;socialPage=nil;social.message=""
            if profileSheet{hideProfile()}
            multiplayerOpen=true
            multiplayer.enter(server:MultiplayerClient.defaultServer,code:nil)
        }
    }
    private func joinInvitation(_ notice:SocialNotice){
        guard !game.playing,notice.pending,let code=notice.roomCode else{social.message="Invitation expired.";return}
        guard !multiplayer.active,!multiplayer.busy else{social.message="Leave your current room before joining.";return}
        socialPage=nil;social.banner=nil
        if profileSheet{hideProfile()}
        multiplayerOpen=true
        multiplayer.enter(server:MultiplayerClient.defaultServer,code:code,invitation:notice.id)
    }
    private func socialHub(_ page:SocialPage)->some View{
        SocialHub(store:social,accounts:accounts,client:multiplayer,page:page,onInvite:inviteFriend,onJoin:joinInvitation,presentationPalette:multiplayerOpen || profileSheet ? ThemeStyle.followingProfile(profilePalette,appearance:ProfileAppearance.decode(accounts.profile?.appearance)):nil)
    }
    private func respondToBanner(_ notice:SocialNotice,accept:Bool){
        if notice.kind=="invite" && accept{joinInvitation(notice);return}
        social.banner=nil
        Task{
            if notice.kind=="invite"{await social.perform(accounts,"dismiss-invite",SocialPayload(id:notice.id))}
            else{await social.perform(accounts,accept ? "accept":"decline",SocialPayload(target:notice.actor.id))}
        }
    }

    var body: some View {
        ZStack {
            if !game.playing && !multiplayerOpen && spectrumEnabled {
                SpectrumStyle.base.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }else if !game.playing && !multiplayerOpen {
                AmbientMenuBackdrop(palette:menuPalette,paused:profileSheet || socialPage != nil || settingsSheet || editorSheet || artworkExpanded)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.artworkRevision)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingTitle)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingPalette != nil)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:theme)
            }else{
                ThemeStyle.screen(theme).ignoresSafeArea().allowsHitTesting(false)
            }
            if multiplayerOpen && !onlineGame.playing {
                MultiplayerLobby(client:multiplayer,game:soloGame,accounts:accounts,social:social,openFriends:{openSocial(multiplayer.room == nil ? .friends:.invite)},inviteFriend:inviteFriend,openProfile:{showProfile(from:profileAnchor)},close:{withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=false}},profileFlying:profileFlying,profilePresented:profileSheet).transition(.opacity.combined(with:.offset(x:16)))
            } else if game.playing { playScreen.frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 650:.infinity) } else { menu.frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 850:.infinity) }
        }
        .onPreferenceChange(AvatarAnchorKey.self){if !profileSheet && !$0.isEmpty && profileAnchor != $0{profileAnchor=$0}}
        .accessibilityHidden(profileSheet || (spectrumEnabled && statsTrack != nil))
        .allowsHitTesting(!profileSheet && (!spectrumEnabled || statsTrack == nil))
        .overlay{
            if profileSheet{
                ZStack{
                        ProfileView(accounts:accounts,game:soloGame,closeProfile:hideProfile,
                                    transitionInProgress:profileTransitioning,initialPalette:profilePalette,
                                    entranceProgress:profileEntranceProgress,heroInFlight:profileFlying,openFriends:{openSocial(.friends)},publicPreview:spectrumPublicProfile)
                            .onPreferenceChange(ProfileDestinationKey.self){rect in
                                guard !rect.isEmpty,(!profileTransitioning || profileOpening) else{return}
                                if profileDestination != rect{profileDestination=rect}
                                if profileOpening{
                                    Task { @MainActor in
                                        guard profileOpening,profileSheet else{return}
                                        beginProfileReveal()
                                    }
                                }
                            }
                            .modifier(ProfilePortalMask(source:profilePortalSource,progress:profileProgress,closing:profileClosing,rectangular:spectrumPublicProfile))
                            .allowsHitTesting(!profileClosing)
                        if profileFlying,let profile=accounts.profile{
                            ProfileHeroFlight(profile:profile,source:profileSource,
                                              destination:profileDestination.isEmpty ? profileSource:profileDestination,
                                              progress:profileProgress,accent:ProfileAppearance.decode(profile.appearance).simplified.accent(profilePalette),closing:profileClosing)
                                .allowsHitTesting(false).accessibilityHidden(true).transition(.identity)
                        }
                }
                .modifier(ProfileMotionCompletion(target:profileProgress,progress:profileProgress,completed:{
                    if #available(iOS 17.0,*){return}
                    finishProfileMotion(target:profileProgress)
                }))
                .transition(.identity)
                .zIndex(20)
            }
        }
        .overlay(alignment:.top){
            if !game.playing,!profileSheet,socialPage==nil,let notice=social.banner{
                SocialBannerView(notice:notice,accent:ThemeStyle.accent(theme),open:{social.banner=nil;openSocial(.notifications)},close:{social.banner=nil},respond:{respondToBanner(notice,accept:$0)})
                    .transition(.move(edge:.top).combined(with:.opacity)).zIndex(25)
                    .animation(reduced ? nil:.easeOut(duration:0.22),value:social.banner?.id)
            }
        }
        .overlay { spectrumStatisticsOverlay }
        .background {
            if multiplayer.active { MPBridge(client:multiplayer).frame(width:1,height:1).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .preferredColorScheme(.dark)
        .tint(menuAccent)
        .background(FrameClock(running: game.playing && !game.failed && ((!game.paused && !game.waitingForStart) || game.resumeRemaining>0), tick: { game.tick() }).frame(width: 0, height: 0).allowsHitTesting(false))
        .onChange(of: phase) { value in if value != .active {game.pauseForInterruption()}else{accounts.retry()} }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:RunLoop.main)){notification in
            if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification).receive(on:RunLoop.main)){notification in
            if (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
        }
        .sheet(isPresented: $importing) {
            SongDocumentPicker(onPick: { urls in
                game.loadMany(urls)
                importing = false
            }, onCancel: { importing = false })
                .ignoresSafeArea()
        }
        .sheet(isPresented:$reportSheet) { ChartReportView(reports:game.chartReports,bpm:game.detectedBPM,attacks:game.detectedAttacks) }
        .sheet(isPresented:$settingsSheet){GameSettings(game:game)}
        .sheet(isPresented:Binding(get:{statsSheet && !spectrumEnabled},set:{statsSheet=$0})){StatsScreen(game:game)}
        .fullScreenCover(isPresented:Binding(get:{statsSheet && spectrumEnabled},set:{statsSheet=$0})){StatsScreen(game:game)}
        .sheet(item:Binding<SavedTrack?>(get:{spectrumEnabled ? nil:statsTrack},set:{statsTrack=$0})){track in TrackResultsScreen(game:game,trackID:track.id)}
        .sheet(item:$playlistTrack){track in AddSongPlaylist(game:game,track:track)}
        .alert("Delete song?",isPresented:Binding(get:{deleteTrack != nil},set:{if !$0{deleteTrack=nil}}),presenting:deleteTrack){track in
            Button("Delete",role:.destructive){deleteError=game.deleteSong(track);deleteTrack=nil}
            Button("Cancel",role:.cancel){deleteTrack=nil}
        }message:{track in Text("Remove \(track.displayTitle) from this device? Its imported audio, local cover and custom maps will be deleted. Original source file and past results are kept.")}
        .alert("Could not delete",isPresented:Binding(get:{!deleteError.isEmpty},set:{if !$0{deleteError=""}})){Button("OK",role:.cancel){deleteError=""}}message:{Text(deleteError)}
        .onChange(of:game.playlists.map{$0.id}){ids in if let id=playlistFilter,!ids.contains(id){playlistFilter=nil;filter="All"}}
        .fullScreenCover(isPresented:$editorSheet){MapEditor(game:game)}
        .onOpenURL { url in if url.pathExtension.lowercased()=="vion" && !soloGame.loading && !onlineGame.playing {soloGame.loadMany([url])} }
        .sheet(item:Binding<SocialPage?>(get:{spectrumEnabled ? nil:socialPage},set:{socialPage=$0})){page in
            socialHub(page)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item:Binding<SocialPage?>(get:{spectrumEnabled ? socialPage:nil},set:{socialPage=$0})){page in
            socialHub(page)
        }
        .task(id:profilePaletteIdentity){prepareProfilePalette()}
        .onChange(of:customThemeRevision){_ in }
        .onChange(of:profileThemeRevision){_ in }
        .onAppear { multiplayer.game=soloGame;multiplayer.matchGame=onlineGame;multiplayer.accounts=accounts;accounts.start(game:soloGame);soloGame.refreshMetadata();soloGame.syncProgress() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:45_000_000_000)
                if !Task.isCancelled && phase == .active && !game.playing { await accounts.sync() }
            }
        }
        .task(id:(accounts.owner ?? "")+"|"+String(phase == .active)+"|"+String(game.playing)){
            social.bind(accounts.owner)
            guard accounts.signedIn,phase == .active else{return}
            while !Task.isCancelled{
                if game.playing{await social.pulse(accounts)}
                else{await social.refresh(accounts)}
                if Task.isCancelled{return}
                try? await Task.sleep(nanoseconds:game.playing ? 45_000_000_000:15_000_000_000)
            }
        }
        .onChange(of:accounts.owner){value in
            social.bind(value);socialPage=nil;pendingFriendInvite=nil
            if value==nil && multiplayer.active {multiplayer.leave()}
        }
        .onChange(of:game.playing){playing in if playing{socialPage=nil;social.banner=nil;artworkExpanded=false;resetSpectrumPreview()}}
        .onChange(of:game.loading){loading in
            if !loading && game.selectedTrackID==nil && artworkExpanded{toggleArtwork(false)}
            if !loading && game.chartPlayable{spectrumSweepRevision += 1}
        }
        .onChange(of:multiplayer.room?.code){code in
            guard let code,let id=pendingFriendInvite,multiplayer.host else{return}
            pendingFriendInvite=nil
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:code),success:"Invitation sent.")}
        }
        .onChange(of:multiplayer.busy){busy in
            if !busy && !multiplayer.active && pendingFriendInvite != nil{
                pendingFriendInvite=nil;social.message="Could not create an invitation room."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSUbiquitousKeyValueStore.didChangeExternallyNotification)){_ in if !game.playing{game.syncProgress()}}
    }
    var filteredTracks: [SavedTrack] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let tracks=game.library.filter { track in
            let matches=term.isEmpty || [track.displayTitle,track.title,track.artist,track.metadata?.album ?? ""].contains{ $0.localizedCaseInsensitiveContains(term) }
            let inPlaylist=playlistFilter == nil || game.playlists.first(where:{$0.id==playlistFilter})?.fingerprints.contains(track.fingerprint)==true
            return inPlaylist && matches && (playlistFilter != nil || filter=="All" || (filter=="Completed" && track.completions>0) || (filter=="New" && track.completions==0) || (filter=="Favorites" && track.favorite==true))
        }
        switch sort {
        case "Title": return tracks.sorted{$0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending}
        case "Artist": return tracks.sorted{$0.artist.localizedStandardCompare($1.artist) == .orderedAscending}
        case "Best": return tracks.sorted{$0.best>$1.best}
        case "BPM": return tracks.sorted{($0.bpm ?? 0)>($1.bpm ?? 0)}
        case "Duration": return tracks.sorted{$0.duration>$1.duration}
        default: return tracks.sorted{a,b in
            let x=a.lastPlayed ?? a.addedAt ?? .distantPast, y=b.lastPlayed ?? b.addedAt ?? .distantPast
            if x != y{return x>y};return a.id.uuidString<b.id.uuidString
        }
        }
    }
    @ViewBuilder var menu: some View { if spectrumEnabled{spectrumMenu}else{libraryMenu} }


    private var spectrumMenu:some View {
        VStack(spacing:0){
            ZStack{
                if spectrumTab==1{
                    ScrollView(showsIndicators:false){
                        LazyVStack(alignment:.leading,spacing:0){
                            spectrumHeader("RHYTHM",subtitle:"MAGIC TILES / SPECTRUM"){
                                Button{importing=true}label:{SpectrumToolbarIcon(symbol:"plus",accent:.white,size:24)}
                                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Import music")
                            }.padding(.bottom,12)
                            if game.finished{
                                HStack{
                                    SpectrumLabel(title:"SONG COMPLETE",symbol:"trophy.fill").font(.caption.bold()).foregroundStyle(ThemeStyle.medal)
                                    Spacer();RollingNumber(value:game.score,size:25,animateEntry:true)
                                }.padding(10).background(SpectrumStyle.surface).padding(.bottom,12)
                            }
                            spectrumSongBanner.padding(.bottom,12)
                            spectrumSongControls.padding(.bottom,12)
                            spectrumLibrary
                            Text("Audio and records are saved on this device.").font(.caption2).foregroundStyle(.secondary).padding(.top,12)
                        }.padding(16).padding(.bottom,12)
                    }.clipped()
                     .onPreferenceChange(SpectrumBannerAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.banner=$0}}
                     .onPreferenceChange(SpectrumArtworkAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.artwork=$0}}
                }else if spectrumTab==0{
                    spectrumProfileTab
                }else{
                    GameSettings(game:game,embedded:true)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            SpectrumSegments(labels:["Profile","Play","Settings"],icons:["person.crop.circle","gamecontroller","slider.horizontal.3"],selected:spectrumTab,accent:spectrumAccent,height:62){index in
                guard !spectrumPreview else{return}
                spectrumTab=index
            }.padding(.horizontal,8).padding(.vertical,2).background(SpectrumStyle.base)
        }
        .overlay{
            if spectrumPreview {
                spectrumSongOverlay
            }
        }
        .onDisappear{if spectrumPreview{resetSpectrumPreview()}}
    }
    private func spectrumHeader<T:View>(_ title:String,subtitle:String,@ViewBuilder trailing:()->T)->some View {
        HStack{
            VStack(alignment:.leading,spacing:5){
                Text(subtitle).font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
                Text(title).font(.system(size:32,weight:.heavy)).italic().lineLimit(1)
            }
            Spacer(minLength:8);trailing()
        }
    }
    private var spectrumTrackNumber:String{
        guard let id=displayedTrack?.id,let index=game.library.firstIndex(where:{$0.id==id}) else{return "—"}
        return String(format:"%02d",index+1)
    }
    private func spectrumFramedArt(_ size:CGFloat)->some View{
        selectedArtwork(size:max(1,size-6),cornerRadius:0).padding(3)
            .overlay{SpectrumCoverBorder(accent:spectrumAccent,radius:0,paused:profileSheet || settingsSheet || socialPage != nil)}
            .modifier(SpectrumCoverPulse(trigger:displayedTrack?.id))
    }
    private var spectrumSongBanner:some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:8){
                Text("TRACK / "+spectrumTrackNumber).font(.caption2.bold()).tracking(1.3).foregroundStyle(spectrumAccent)
                Text(displayedTitle.uppercased()).font(.system(size:26,weight:.heavy)).italic().lineLimit(3).minimumScaleFactor(0.65)
                    .layoutPriority(1)
                Text(displayedArtist+(displayedTrack.map{" · "+$0.timeLabel} ?? "")).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Button{openSpectrumPreview()}label:{
                spectrumFramedArt(108)
                    .overlay(alignment:.bottomTrailing){SpectrumIcon(symbol:"arrow.up.left.and.arrow.down.right",size:13).padding(6).background(.black.opacity(0.7)).padding(5)}
                    .background(GeometryReader{geo in Color.clear.preference(key:SpectrumArtworkAnchor.self,value:geo.frame(in:.global))}.allowsHitTesting(false))
                    .opacity(spectrumFlying ? 0:1)
            }.buttonStyle(MenuMotionButtonStyle()).disabled(displayedTrack==nil && game.pendingTitle==nil).accessibilityLabel("Expand artwork")
        // A selected track may have a long title or receive metadata while loading.
        // Keep the hero's layout invariant so the library below never shifts with it.
        }.padding(14).frame(height:max(150,spectrumBannerHeight))
         .background{
             SpectrumBannerPaint(palette:menuPalette,number:spectrumTrackNumber,
                                 stripeTrigger:displayedTrack?.id.uuidString ?? game.pendingTitle)
         }
         .overlay{Rectangle().strokeBorder(.white.opacity(0.13)).allowsHitTesting(false)}
         .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))}.allowsHitTesting(false))
    }
    private func spectrumMetric(_ title:String,_ value:String)->some View{
        HStack(spacing:7){
            Rectangle().fill(.black.opacity(0.85)).frame(width:2,height:35)
            VStack(alignment:.leading,spacing:3){
                Text(title).font(.caption2.bold()).tracking(0.5).lineLimit(1)
                Text(value).font(.system(size:24,weight:.heavy)).italic().monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func spectrumMedalCount(_ track:SavedTrack)->(Int,Int){
        let records=game.history.filter{$0.fingerprint==track.fingerprint && !$0.custom}
        return (records.map(\.stars).max() ?? 0,records.map(\.crowns).max() ?? 0)
    }
    private var spectrumSongControls:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:5){
                spectrumMetric("BPM",game.loading ? "—":game.detectedBPM.map{String(Int($0.rounded()))} ?? "—")
                spectrumMetric("BEST",game.loading ? "—":String(game.best))
                spectrumMetric("TILES",game.loading ? "—":String(game.notes.count))
            }.padding(9).foregroundStyle(.black).background(SpectrumSlant(left:0.04,right:0.04).fill(Color(white:0.94)))
            if displayedTrack != nil || game.selectedTrackID != nil {
                let medals=displayedTrack.map{spectrumMedalCount($0)} ?? (0,0)
                SpectrumMedals(stars:medals.0,crowns:medals.1,heading:"BEST MEDALS",size:20)
            }
            HStack{
                Text("DIFFICULTY").font(.caption2.bold()).tracking(1.2).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded()))% speed").font(.caption2).foregroundStyle(.secondary)
            }
            let modes=Array(Difficulty.allCases)
            SpectrumSegments(labels:modes.map(\.rawValue),icons:[],selected:modes.firstIndex(of:game.difficulty) ?? 0,accent:spectrumAccent){index in
                game.changeDifficulty(modes[index])
            }.disabled(game.loading)
            HStack(spacing:8){
                SpectrumPlayControl(loading:game.loading,playable:game.chartPlayable,engine:game.analysisEngine,status:game.status,fraction:game.analysisProgress,accent:spectrumAccent,trigger:spectrumSweepRevision,action:{game.start()})
                if game.loading && game.canCancelAnalysis{
                    Button{game.cancelAnalysis()}label:{SpectrumIcon(symbol:"xmark",size:22).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel analysis")
                }else{
                    Button{
                        resetSpectrumPreview()
                        withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=true}
                    }label:{SpectrumIcon(symbol:"person.2.fill",size:24).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Multiplayer")
                }
            }
            HStack(spacing:8){
                Button{reportSheet=true}label:{SpectrumLabel(title:"Analysis",symbol:"waveform.path").frame(maxWidth:.infinity,minHeight:44)}
                Button{editorSheet=true}label:{SpectrumLabel(title:"Studio",symbol:"pencil.and.outline").frame(maxWidth:.infinity,minHeight:44)}
                Button{openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID}))}label:{SpectrumLabel(title:"Results",symbol:"chart.bar").frame(maxWidth:.infinity,minHeight:44)}
            }.font(.caption.bold()).foregroundStyle(.white.opacity(0.7)).buttonStyle(MenuMotionButtonStyle())
                .disabled(game.loading || game.selectedTrackID==nil).opacity(game.loading || game.selectedTrackID==nil ? 0.4:1)
            if !game.loading && (game.selectedTrackID==nil || !game.status.contains(" tiles")){
                Text(game.status).font(.caption).foregroundStyle(.secondary)
            }
            if !game.loading && !game.chartPlayable && !game.notes.isEmpty{
                Text("Chart has structural issues. See analysis.").font(.caption2).foregroundStyle(ThemeStyle.warning)
            }
        }
    }
    private var spectrumFilterKey:String{playlistFilter?.uuidString ?? filter}
    private func spectrumFilterChip(_ title:String,key:String,icon:String?=nil,action:@escaping()->Void)->some View{
        let selected=spectrumFilterKey==key
        return Button(action:action){
            HStack(spacing:5){
                if let icon{SpectrumIcon(symbol:icon,size:14)}
                Text(title).font(.caption.bold()).lineLimit(1)
            }.padding(.horizontal,12).frame(height:44)
             .foregroundStyle(selected ? SpectrumStyle.ink(spectrumAccent):Color.white.opacity(0.75))
             .background{
                 if selected{
                     SpectrumSlant(left:0.15,right:0.15).fill(spectrumAccent)
                         .padding(.horizontal,3).padding(.vertical,5)
                         .matchedGeometryEffect(id:"spectrum-filter",in:libraryFilterMotion)
                         .allowsHitTesting(false)
                 }
             }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    // Keep controls and rows separate so the outer lazy stack owns row realization.
    @ViewBuilder private var spectrumLibrary:some View{
        let tracks=filteredTracks
        let medals=spectrumLibraryMedals
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text("TRACKLIST").font(.title2.weight(.heavy)).italic()
                Spacer()
                Menu{
                    Picker("Sort",selection:$sort){
                        ForEach(["Recent","Title","Artist","Best","BPM","Duration"],id:\.self){Text($0).tag($0)}
                    }
                }label:{SpectrumLabel(title:sort,symbol:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(spectrumAccent).frame(minHeight:44)}
            }
            HStack(spacing:8){
                SpectrumIcon(symbol:"magnifyingglass",size:19).foregroundStyle(.secondary)
                TextField("Search songs, artists, albums",text:$query).autocorrectionDisabled()
                if !query.isEmpty{Button{query=""}label:{SpectrumIcon(symbol:"xmark.circle.fill",size:17).frame(width:44,height:44)}.buttonStyle(.plain).foregroundStyle(.secondary)}
            }.padding(.horizontal,12).frame(height:44).background(SpectrumStyle.surface)
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:4){
                    ForEach(["All","Completed","New","Favorites"],id:\.self){item in
                        spectrumFilterChip(item,key:item){filter=item;playlistFilter=nil}
                    }
                    ForEach(game.playlists){list in
                        spectrumFilterChip(list.name,key:list.id.uuidString,icon:"music.note.list"){playlistFilter=list.id;filter="All"}
                    }
                }.padding(.horizontal,2)
                 .animation(reduced ? nil:SpectrumStyle.selection,value:spectrumFilterKey)
            }
            Text("\(tracks.count) tracks").font(.caption2).foregroundStyle(.secondary)
            if tracks.isEmpty{Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary)}
        }.padding(.bottom,8)
        // Direct children of the outer LazyVStack; keep original row geometry.
        ForEach(Array(tracks.enumerated()),id:\.element.id){entry in
            let track=entry.element
            let count=medals[track.fingerprint] ?? (0,0)
            SpectrumSongRow(track:track,index:entry.offset+1,stars:count.0,crowns:count.1,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,accent:spectrumAccent,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{deleteTrack=track},addPlaylist:{playlistTrack=track})
                .modifier(SpectrumLibraryScrollMotion())
        }
    }
    private var spectrumLibraryMedals:[String:(Int,Int)]{
        var counts:[String:(Int,Int)]=[:]
        for record in game.history where !record.custom{
            let previous=counts[record.fingerprint] ?? (0,0)
            counts[record.fingerprint]=(max(previous.0,record.stars),max(previous.1,record.crowns))
        }
        return counts
    }
    private var spectrumProfileTab:some View {
        ScrollView(showsIndicators:false){
            VStack(alignment:.leading,spacing:16){
                spectrumHeader("PROFILE",subtitle:"MAGIC TILES / SPECTRUM"){
                    SocialToolbarButton(symbol:"bell",label:"Notifications",accent:spectrumAccent,count:social.snapshot.unread,action:{openSocial(.notifications)})
                }
                if let p=accounts.profile{
                    Button{showProfile(from:profileAnchor,portal:spectrumBanner,publicPreview:true)}label:{
                        HStack(spacing:12){
                            VStack(alignment:.leading,spacing:8){
                                Text("PLAYER PROFILE").font(.caption2.bold()).tracking(1.2)
                                Text(p.nickname).font(.custom("AvenirNext-Heavy",size:28)).lineLimit(2).minimumScaleFactor(0.65)
                                Text("@"+p.username).font(.caption).foregroundStyle(.white.opacity(0.8))
                                Text("View as others  ↗").font(.caption.bold())
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            ProfileAvatar(symbol:p.avatar,jpeg:p.avatarJpeg,size:88,nickname:p.nickname,accountID:p.id)
                                .avatarAnchor().opacity(profileFlying ? 0:1)
                                .padding(4).overlay{Circle().strokeBorder(ProfileAppearance.decode(p.appearance).accent(profilePalette),lineWidth:2)}
                        }.padding(16).frame(minHeight:200)
                         .background{ProfileBackdrop(palette:profilePalette,appearance:ProfileAppearance.decode(p.appearance).simplified,seed:BackdropVariation.seed(p.id),motionPaused:profileSheet,compact:true)}
                         .clipped().overlay{Rectangle().strokeBorder(.white.opacity(0.2))}
                         .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))})
                    }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Preview public profile")
                }else{
                    Button{showProfile(from:.zero,portal:spectrumBanner,publicPreview:true)}label:{
                        HStack{SpectrumIcon(symbol:"person.crop.circle",size:30);Text("Sign in or create account").font(.headline);Spacer();SpectrumIcon(symbol:"arrow.right",size:20)}
                            .padding(18).frame(minHeight:130).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                    .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))})
                }
                HStack(spacing:5){
                    spectrumMetric("TRACKS",String(game.library.count))
                    spectrumMetric("COMPLETED",String(game.library.filter{$0.completions>0}.count))
                }.padding(9).foregroundStyle(.black).background(Color(white:0.94))
                Button{statsSheet=true}label:{SpectrumLabel(title:"Statistics",symbol:"chart.bar").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{showProfile(from:profileAnchor,portal:spectrumBanner,publicPreview:true)}label:{SpectrumLabel(title:"View and edit profile",symbol:"person.crop.circle").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{openSocial(.friends)}label:{SpectrumLabel(title:"Friends",symbol:"person.2.fill").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{openSocial(.notifications)}label:{SpectrumLabel(title:"Notifications",symbol:"bell").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.onPreferenceChange(SpectrumBannerAnchor.self){if !profileSheet && !$0.isEmpty && spectrumBanner != $0{spectrumBanner=$0}}
    }
    private func openSpectrumPreview(){
        guard !spectrumPreview else{return}
        let banner=spectrumLibraryAnchors.banner
        guard !banner.isEmpty else{return}
        spectrumBanner=banner
        spectrumArt=spectrumLibraryAnchors.artwork
        spectrumMotionTask?.cancel();spectrumClosing=false;spectrumDestination = .zero
        spectrumFlying = !reduced && !spectrumArt.isEmpty
        spectrumPhase=reduced ? 1:0;spectrumPreview=true
        guard !reduced else{return}
        spectrumMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:16_000_000)
            guard !Task.isCancelled,spectrumPreview,!spectrumClosing else{return}
            if spectrumDestination.isEmpty{spectrumFlying=false}
            withAnimation(.linear(duration:SpectrumStyle.open)){spectrumPhase=1}
            try? await Task.sleep(nanoseconds:380_000_000)
            guard !Task.isCancelled else{return}
            spectrumFlying=false
        }
    }
    private func closeSpectrumPreview(){
        guard spectrumPreview,!spectrumClosing else{return}
        spectrumMotionTask?.cancel()
        if reduced || spectrumPhase==0{resetSpectrumPreview();return}
        spectrumClosing=true;spectrumFlying = !spectrumArt.isEmpty && !spectrumDestination.isEmpty
        if #available(iOS 17.0,*) {
            withAnimation(SpectrumStyle.closeMotion,completionCriteria:.logicallyComplete){spectrumPhase=0} completion:{
                if spectrumPreview && spectrumClosing{resetSpectrumPreview()}
            }
        }else{
            withAnimation(SpectrumStyle.closeMotion){spectrumPhase=0}
        }
        spectrumMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:180_000_000)
            guard !Task.isCancelled,spectrumPreview,spectrumClosing else{return}
            resetSpectrumPreview()
        }
    }
    private func resetSpectrumPreview(){
        spectrumMotionTask?.cancel();spectrumMotionTask=nil
        var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
        withTransaction(transaction){
            spectrumPreview=false;spectrumFlying=false;spectrumClosing=false;spectrumPhase=0
        }
    }
    private var spectrumSongOverlay:some View{
        GeometryReader{geo in
            ZStack{
                ScrollView(showsIndicators:false){
                    VStack(alignment:.leading,spacing:14){
                        spectrumHeader("TRACK "+spectrumTrackNumber,subtitle:"SPECTRUM / SELECTED TRACK"){
                            Button{closeSpectrumPreview()}label:{SpectrumIcon(symbol:"chevron.down",size:20).frame(width:44,height:44)}
                                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Close track preview")
                        }
                        spectrumFramedArt(min(geo.size.width-44,270))
                            .background(GeometryReader{g in Color.clear.preference(key:SpectrumDestinationAnchor.self,value:g.frame(in:.global))})
                            .opacity(spectrumFlying ? 0:1).frame(maxWidth:.infinity)
                        Text(displayedTitle.uppercased()).font(.system(size:30,weight:.heavy)).italic().lineLimit(3)
                        HStack{
                            Text(displayedArtist).font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            if let track=displayedTrack{
                                Button{game.toggleFavorite(track)}label:{SpectrumIcon(symbol:track.favorite==true ? "heart.fill":"heart",size:20).foregroundStyle(spectrumAccent).frame(width:44,height:44)}.buttonStyle(MenuMotionButtonStyle())
                            }
                        }
                        spectrumSongControls
                    }.padding(20)
                }.background{SpectrumBannerPaint(palette:menuPalette,number:spectrumTrackNumber).ignoresSafeArea()}
                 .modifier(ProfilePortalMask(source:spectrumBanner,progress:spectrumPhase,closing:spectrumClosing,rectangular:true))
                 .allowsHitTesting(!spectrumClosing)
                if spectrumFlying,!spectrumDestination.isEmpty{
                    SpectrumFlight(source:spectrumArt,destination:spectrumDestination,progress:spectrumPhase,closing:spectrumClosing){size in spectrumFramedArt(size)}
                }
            }
        }.onPreferenceChange(SpectrumDestinationAnchor.self){if !$0.isEmpty && !spectrumClosing && spectrumDestination != $0{spectrumDestination=$0}}
         .transition(.identity)
    }

    var libraryMenu: some View {
        GeometryReader { geo in
        ScrollViewReader { reader in
        ScrollView(showsIndicators:false) {
            VStack(alignment:.leading,spacing:22) {
                if artworkExpanded {
                    HStack {
                        Button {toggleArtwork(false)}label:{
                            Image(systemName:"chevron.down").font(.headline).frame(width:44,height:44)
                        }.buttonStyle(MenuMotionButtonStyle(scale:0.90)).accessibilityLabel("Collapse artwork")
                        Spacer()
                    }.id("artworkTop").transition(.opacity)
                }
                if !artworkExpanded {
                VStack(alignment:.leading,spacing:22){
                HStack(alignment:.center,spacing:8) {
                    HStack(spacing:12){
                        ElasticProfileAvatar(action:{showProfile(from:profileAnchor)}) {
                            ProfileAvatar(symbol:accounts.profile?.avatar ?? "person.crop.circle",jpeg:accounts.profile?.avatarJpeg,size:60,nickname:accounts.profile?.nickname,accountID:accounts.profile?.id)
                        }.avatarAnchor().opacity(profileFlying ? 0:1)
                        Button { showProfile(from:profileAnchor) } label: {
                            HStack(spacing:12){
                            VStack(alignment:.leading,spacing:4){
                                Text(accounts.profile?.nickname ?? "Your profile").font(.custom("AvenirNext-Heavy",size:25)).lineLimit(1).minimumScaleFactor(0.65)
                                    .foregroundStyle(.white)
                                if accounts.profile==nil{
                                    Text("Sign in or create account").font(.caption.bold()).foregroundStyle(menuAccent).lineLimit(1)
                                }
                            }
                            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme))
                        }
                    }.buttonStyle(RippleButtonStyle(color:ThemeStyle.accent(theme))).accessibilityLabel("Open profile")
                    }
                    Spacer(minLength:0)
                    SocialToolbarButton(symbol:"person.2.fill",label:"Friends",accent:ThemeStyle.accent(theme),action:{openSocial(.friends)})
                    SocialToolbarButton(symbol:"bell",label:"Notifications",accent:ThemeStyle.accent(theme),count:social.snapshot.unread,action:{openSocial(.notifications)})
                    Button { settingsSheet=true } label: {
                        Image(systemName:"slider.horizontal.3").font(.system(size:25,weight:.medium))
                            .foregroundStyle(ThemeStyle.accent(theme)).frame(width:52,height:52)
                            .background(ThemeStyle.accent(theme).opacity(0.13),in:RoundedRectangle(cornerRadius:16))
                    }.buttonStyle(RippleButtonStyle()).disabled(game.loading).accessibilityLabel("Settings")
                }
                HStack(spacing:16) {
                    VStack(alignment:.leading,spacing:3){
                        Text("\(game.library.count)").font(.title2.bold()).monospacedDigit()
                        Text("Tracks").font(.caption).foregroundStyle(.secondary)
                    }
                    Rectangle().fill(.white.opacity(0.12)).frame(width:1,height:29)
                    VStack(alignment:.leading,spacing:3){
                        Text("\(game.library.filter { $0.completions > 0 }.count)").font(.title2.bold()).monospacedDigit()
                        Text("Completed").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button{statsSheet=true}label:{
                        Label("Statistics",systemImage:"chevron.right").font(.caption.bold()).foregroundStyle(menuAccent)
                            .frame(minHeight:44)
                    }.buttonStyle(MenuMotionButtonStyle(scale:0.94))
                }
                }.transition(.identity)
                }
                if game.finished && !artworkExpanded {
                    HStack {
                        Image(systemName:"trophy.fill").font(.system(size:30)).foregroundStyle(ThemeStyle.medal)
                        VStack(alignment:.leading,spacing:4) {
                            Text("SONG COMPLETE").font(.caption.bold()).foregroundStyle(ThemeStyle.complete)
                            HStack(spacing:4){RollingNumber(value:game.score,size:25,animateEntry:true);Text("points").font(.caption)}
                        }
                        Spacer()
                        Text("BEST \(game.best)").font(.caption.bold()).foregroundStyle(ThemeStyle.medal)
                    }.padding(16).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:20))
                }
                VStack(alignment:.leading,spacing:12) {
                    let layout=artworkExpanded ? AnyLayout(VStackLayout(alignment:.leading,spacing:16)):AnyLayout(HStackLayout(alignment:.center,spacing:13))
                    layout {
                        Button{toggleArtwork(!artworkExpanded)}label:{
                            selectedArtwork(size:artworkExpanded ? max(1,min(geo.size.width-44,340)):92)
                                .frame(maxWidth:artworkExpanded ? .infinity:nil)
                                .contentShape(Rectangle())
                        }.buttonStyle(MenuMotionButtonStyle(scale:0.975))
                            .accessibilityLabel(artworkExpanded ? "Collapse artwork":"Expand artwork")
                            .disabled(displayedTrack==nil && game.pendingTitle==nil)
                        VStack(alignment:.leading,spacing:5){
                            Text(displayedTitle).font(.system(size:artworkExpanded ? 29:19,weight:.bold)).lineLimit(2)
                                .contentTransition(.opacity)
                                .animation(reduced ? nil:SongMenuMotion.content,value:displayedTitle)
                            if !displayedArtist.isEmpty{
                                Text(displayedArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .contentTransition(.opacity)
                                    .animation(reduced ? nil:SongMenuMotion.content,value:displayedArtist)
                            }
                            if let track=displayedTrack{
                                Text(track.timeLabel + (!game.loading ? (game.detectedBPM.map{" · \(Int($0.rounded())) BPM"} ?? ""):""))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.id("selectedArtwork")
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:displayedTitle)
                    ZStack(alignment:.leading){
                        HStack(spacing:16) {
                            Button { reportSheet=true } label:{Label("Analysis",systemImage:"waveform.path")}
                            Button { editorSheet=true } label:{Label("Studio",systemImage:"pencil.and.outline")}
                            Button { openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID})) } label:{Label("Results",systemImage:"chart.bar")}
                        }.font(.caption.bold()).foregroundStyle(menuAccent)
                            .buttonStyle(MenuMotionButtonStyle(scale:0.95))
                            .frame(maxWidth:.infinity)
                            .opacity(game.loading ? 0 : (game.selectedTrackID==nil ? 0.35:1))
                            .disabled(game.loading || game.selectedTrackID==nil)
                            .accessibilityHidden(game.loading)
                        if game.loading {
                            MenuAnalysisProgress(engine:game.analysisEngine,status:game.status,progress:game.analysisProgress,accent:menuAccent,canCancel:game.canCancelAnalysis,cancel:game.cancelAnalysis)
                                .transition(.opacity)
                        }
                    }.frame(height:60,alignment:.leading)
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:game.loading)
                    if !game.loading && game.selectedTrackID==nil {
                        Text(game.status).font(.caption).foregroundStyle(.secondary)
                    }else if !game.loading && !game.status.contains(" tiles"){
                        Text(game.status).font(.caption).foregroundStyle(.secondary)
                    }
                    if !game.loading && !game.chartPlayable && !game.notes.isEmpty{
                        Text("Chart has structural issues. See analysis.").font(.caption2).foregroundStyle(ThemeStyle.warning)
                    }
                    HStack {
                        Text("Difficulty").font(.subheadline.bold())
                        Spacer()
                        Text("\(game.notes.count) tiles").font(.caption).foregroundStyle(.secondary)
                            .opacity(game.loading ? 0:1).accessibilityHidden(game.loading)
                    }
                    HStack(spacing:3) {
                        ForEach(Difficulty.allCases) { mode in
                            Button { game.changeDifficulty(mode) } label: {
                                Text(mode.rawValue).font(.system(size:12,weight:.bold))
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .foregroundStyle(game.difficulty == mode ? Color.black : Color.white)
                                    .background{
                                        if game.difficulty==mode{
                                            DifficultySelectionHighlight(accent:menuAccent,colors:menuPalette.ring,paused:profileSheet || socialPage != nil || settingsSheet || editorSheet)
                                                .matchedGeometryEffect(id:"difficulty",in:difficultyMotion,properties:reduced ? .position:.frame)
                                                .transition(.identity)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }.buttonStyle(RippleButtonStyle(radius:8,color:game.difficulty==mode ? .black:menuAccent,springRelease:true)).disabled(game.loading)
                                .accessibilityAddTraits(game.difficulty==mode ? .isSelected:[])
                        }
                    }.padding(3).background(.black.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                        .animation(reduced ? nil:SongMenuMotion.difficulty,value:game.difficulty)
                    Text("\(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded()))% scroll speed · Best \(game.best)")
                        .font(.caption).foregroundStyle(.secondary).opacity(game.loading ? 0:1)
                        .accessibilityHidden(game.loading)
                    Button {game.start()}label:{
                        Label("Play",systemImage:"play.fill").font(.headline).frame(maxWidth:.infinity).padding(14)
                            .foregroundStyle(.black).background(menuAccent,in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(MenuMotionButtonStyle(scale:0.965)).disabled(!game.chartPlayable || game.loading)
                        .opacity(!game.chartPlayable || game.loading ? 0.32:1)
                        .animation(reduced ? nil:.easeOut(duration:0.26),value:game.loading)
                    if !artworkExpanded {
                        HStack(spacing:8){
                            Button {importing=true}label:{
                                Label("Import music",systemImage:"plus.circle").font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .background(menuAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(MenuMotionButtonStyle()).disabled(game.loading)
                            Button {withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=true}}label:{
                                Label("Multiplayer",systemImage:"person.2.fill").font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .background(menuAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(MenuMotionButtonStyle())
                        }.foregroundStyle(menuAccent)
                    }
                }
                if !artworkExpanded {
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Text("Library").font(.title2.bold())
                        Spacer()
                        Menu {
                            Picker("Sort",selection:$sort) {
                                ForEach(["Recent","Title","Artist","Best","BPM","Duration"],id:\.self) { Text($0).tag($0) }
                            }
                        } label: { Label(sort,systemImage:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme)) }
                    }
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search songs, artists, albums",text:$query).autocorrectionDisabled()
                        if !query.isEmpty { Button { query="" } label: { Image(systemName:"xmark.circle.fill") }.foregroundStyle(.secondary).buttonStyle(RippleButtonStyle(radius:8)) }
                    }.padding(12).background(ThemeStyle.card(theme),in:RoundedRectangle(cornerRadius:14))
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:8) {
                            ForEach(["All","Completed","New","Favorites"],id:\.self) { item in
                                Button {
                                    withAnimation(reduced ? nil:SongMenuMotion.filter) {filter=item;playlistFilter=nil}
                                } label: {
                                    Text(item).font(.caption.bold()).padding(.horizontal,14).padding(.vertical,9)
                                        .foregroundStyle(filter==item && playlistFilter==nil ? Color.black : Color.white)
                                        .background {
                                            ZStack {
                                                if filter==item && playlistFilter==nil {
                                                    Capsule().fill(ThemeStyle.accent(theme))
                                                        .matchedGeometryEffect(id:"library-filter-indicator",in:libraryFilterMotion)
                                                }else{Capsule().fill(Color.white.opacity(0.09))}
                                            }
                                        }
                                }.buttonStyle(RippleButtonStyle(radius:18,color:filter==item && playlistFilter==nil ? .black:ThemeStyle.accent(theme)))
                            }
                            ForEach(game.playlists){list in
                                Button {
                                    withAnimation(reduced ? nil:SongMenuMotion.filter) {playlistFilter=list.id;filter="All"}
                                } label: {
                                    Label(list.name,systemImage:"music.note.list").font(.caption.bold()).padding(.horizontal,14).padding(.vertical,9)
                                        .foregroundStyle(playlistFilter==list.id ? Color.black:Color.white)
                                        .background {
                                            ZStack {
                                                if playlistFilter==list.id {
                                                    Capsule().fill(ThemeStyle.accent(theme))
                                                        .matchedGeometryEffect(id:"library-filter-indicator",in:libraryFilterMotion)
                                                }else{Capsule().fill(Color.white.opacity(0.09))}
                                            }
                                        }
                                }.buttonStyle(RippleButtonStyle(radius:18,color:playlistFilter==list.id ? .black:ThemeStyle.accent(theme)))
                            }
                        }
                    }
                    Text("\(filteredTracks.count) tracks").font(.caption).foregroundStyle(.secondary)
                    if filteredTracks.isEmpty { Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary) }
                    LazyVStack(spacing:10) { ForEach(filteredTracks) { track in trackRow(track) } }
                        .animation(reduced ? nil:SongMenuMotion.filter,value:filter)
                        .animation(reduced ? nil:SongMenuMotion.filter,value:playlistFilter)
                        .animation(reduced ? nil:SongMenuMotion.selection,value:sort)
                }
                Text("Audio and records are saved on this device.").font(.caption2).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                }
            }.padding(.horizontal,22).padding(.vertical,24)
        }
        .onChange(of:artworkExpanded){expanded in
            if expanded {
                var t=Transaction(animation:nil);t.disablesAnimations=true
                withTransaction(t){reader.scrollTo("artworkTop",anchor:.top)}
            }
        }
        }
        }
    }
    @ViewBuilder private func selectedArtwork(size:CGFloat,cornerRadius:CGFloat=12)->some View {
        if let track=displayedTrack,Game.displayCoverURL(track) != nil || game.pendingCover == nil {
            SongArtwork(track:track,size:size,cornerRadius:cornerRadius).id(track.id)
                .transition(.opacity.combined(with:.scale(scale:0.96)))
        }else if let image=game.pendingCover{
            Image(uiImage:image).resizable().scaledToFill().frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:cornerRadius))
                .transition(.opacity.combined(with:.scale(scale:0.96)))
        }else{
            RoundedRectangle(cornerRadius:cornerRadius).fill(menuAccent.opacity(0.10)).frame(width:size,height:size)
                .overlay{Image(systemName:"music.note").font(.title2).foregroundStyle(menuAccent)}
        }
    }
    func libraryStat(_ label:String,value:String,symbol:String,tint:Color) -> some View {
        HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:22,weight:.medium)).foregroundStyle(tint)
            VStack(alignment:.leading,spacing:3) {
                Text(value).font(.title2.bold()).monospacedDigit()
                Text(label).font(.system(size:9,weight:.bold)).tracking(0.8).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
        }.padding(13).frame(maxWidth:.infinity).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:18))
    }
    func trackRow(_ track:SavedTrack)->some View {
        LibrarySongRow(track:track,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,selectionNamespace:librarySelectionMotion,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{deleteTrack=track},addPlaylist:{playlistTrack=track})
            .transition(.opacity.combined(with:.offset(y:6)))
    }
    var playScreen: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let h = geo.size.height
            let w = width / 4
            let safeTop=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap{$0.windows}.first(where:{$0.isKeyWindow})?.safeAreaInsets.top ?? 0
            let hudTop=max(h*0.055+6,max(safeTop,geo.safeAreaInsets.top)+4)
            ZStack(alignment: .topLeading) {
                ZStack {
                TileBackdrop(clock: game.clock, progress: max(0, min(1, game.clock / max(0.01,game.duration))), combo: game.combo, effect: game.hitEffect,beatPulse:game.beatPulse,particleSeed:game.backgroundSeed,motionFrame:game.motionFrame,reactiveColorFrame:game.reactiveColorFrame)
                    .frame(width: width, height: h)
                if GamePreferences.lyricWave,let timeline=game.lyricTicker{
                    BackgroundLyrics(timeline:timeline,clock:game.lyricTime,backgroundClock:game.clock,rate:game.playbackRate,opacity:GamePreferences.lyricOpacity,theme:theme,style:GamePreferences.lyricStyle,reactiveColorFrame:game.reactiveColorFrame)
                        .frame(width:width,height:h).allowsHitTesting(false)
                }
                TileBoard(notes: game.waitingForStart || game.stageRemaining>0 ? [] : game.notes, removed: game.removed,
                          successful: game.successful, clock: game.clock, duration: game.duration,
                          holds: game.displayHolds, releasedHolds:game.releasedHolds, failedNote: game.failedNote,
                          effects:game.tileEffects, scale: displayScale)
                    .frame(width: width, height: h)
                    .allowsHitTesting(false)
                }
                .frame(width:width,height:h)
                .compositingGroup()
                .blur(radius:game.failed || game.paused ? 9:0,opaque:true)
                .clipped()
                .allowsHitTesting(false)
                TouchBoard(onDown: { x,y,finger,timestamp in game.hit(x,at:y,finger:finger,timestamp:timestamp) },
                           onMove: { finger,x,y in game.move(finger,x:x,y:y) },
                           onUp: { finger in game.release(finger) },onCancel:{game.cancelTouch($0)})
                    .frame(width:width,height:h).allowsHitTesting(!game.failed && !game.paused && !game.waitingForStart && game.stageRemaining<=0)
                VStack(spacing: 3) {
                    if !game.failed {
                        if spectrumEnabled && !game.paused { Color.clear.frame(height:26) }
                        else if spectrumEnabled {
                            GoldenMedalRail(progress:game.medalProgress,earned:game.medalIndex,hosts:[:],now:0,reduced:true,multiplayer:game.multiplayerMode != nil)
                        } else { starTrack }
                    }
                                        if !game.failed {ScoreHUD(score:game.score,best:game.best,chain:game.perfectChain,effect:game.hitEffect,clock:game.clock,rate:game.playbackRate).frame(maxWidth:.infinity)}
                    if game.shieldRemaining > 0 {
                        ShieldBanner(remaining:game.shieldRemaining)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top,hudTop)
                .allowsHitTesting(false)
                if !spectrumEnabled && game.medalIndex > 0 && !game.waitingForStart && !game.failed && game.stageRemaining<=0 {
                    let age = (game.clock-game.medalAt)/max(0.01,game.playbackRate)
                    if age >= 0 && age < 1.65 {
                        MedalCelebration(index:game.medalIndex,age:age)
                            .position(x:width/2,y:h*0.34).allowsHitTesting(false)
                    }
                }
                if game.waitingForStart && !game.paused {
                    VStack(spacing: 10) {
                        Text(game.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                        StartRippleButton(label:"Start",radius:2,enabled:true,accent:ThemeStyle.accent(theme),onLight:false,action:{game.beginRound()}) {
                            Text("НАЧАТЬ")
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: w-1, height: h * CGFloat(game.difficulty.noteHeight))
                                .background(.black)
                        }
                    }
                    .position(x: width * 0.375, y: h * 0.66)
                }
                if game.multiplayerMode==nil && !game.failed && !game.paused {Button { game.togglePause() } label: {
                    if spectrumEnabled { GoldenHUDControl(pause:true) }
                    else { Image(systemName:"pause.fill").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle()) }
                }.accessibilityLabel("Pause").foregroundStyle(.white).position(x:30,y:h*0.025+9)
                Button { game.stop() } label: {
                    if spectrumEnabled { GoldenHUDControl(pause:false) }
                    else { Image(systemName:"xmark").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle()) }
                }.accessibilityLabel("Exit").foregroundStyle(.white).position(x:width-30,y:h*0.025+9)}
                if game.shieldRemaining > 0 && !game.failed {
                    RoundedRectangle(cornerRadius:28)
                        .strokeBorder(LinearGradient(colors:[.white,ThemeStyle.current.accent,ThemeStyle.current.accentDeep,ThemeStyle.current.accent,.white],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:3)
                        .shadow(color:ThemeStyle.current.accent.opacity(0.8),radius:12)
                        .padding(3).allowsHitTesting(false)
                }
                if game.stageRemaining>0 && !game.paused && !game.failed {
                    Color.black.opacity(0.42).allowsHitTesting(false)
                    StageTransitionPanel(lap:game.lap,rate:game.playbackRate,remaining:game.stageRemaining)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                }
                if game.paused && !game.failed {
                    Color.black.opacity(0.55)
                    if game.resumeRemaining>0 {
                        ResumeCountdown(remaining:game.resumeRemaining)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }else{
                        PausePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,score:game.score,mode:game.difficulty.rawValue,progress:max(0,min(1,game.clock/max(0.01,game.duration))),medals:min(6,max(0,Int(game.medalProgress*6))),stage:game.stageLabel,resume:{game.togglePause()},restart:{game.start()},quit:{game.stop()})
                            .frame(maxWidth:430).padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
            }.frame(width: width, height: h, alignment: .topLeading).clipped()
            .overlay(alignment:.top) {
                if spectrumEnabled && !game.failed && !game.paused {
                    GoldenMedalRail(progress:game.medalProgress,earned:game.medalIndex,hosts:game.goldenMedalHosts,
                                    now:CACurrentMediaTime(),reduced:reduced,multiplayer:game.multiplayerMode != nil)
                        .padding(.horizontal,15).padding(.top,hudTop)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment:.top) {
                if game.multiplayerMode != nil {
                    MultiplayerHUD(client:multiplayer,game:game)
                        .padding(.horizontal,14).padding(.top,hudTop+100)
                }
            }
            .overlay {
                if game.failed {
                    FailureForeground(topInset:max(safeTop,geo.safeAreaInsets.top),bottomInset:max(geo.safeAreaInsets.bottom,12)){
                        FailurePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,mode:game.difficulty.rawValue,score:game.score,best:game.best,record:game.lastResult,newRecord:game.newRecordOnFailure,continueGame:{game.revive()},retry:{game.start()},quit:{game.stop()})
                    }
                    .zIndex(100)
                }
            }
        }.ignoresSafeArea().statusBarHidden(true)
    }

    var starTrack: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = game.medalProgress
            let left: CGFloat = 12
            let length = max(1,width-24)
            let filled = length*CGFloat(progress)
            ZStack(alignment:.topLeading) {
                Capsule().fill(.black.opacity(0.15)).frame(width:length,height:6).position(x:width/2,y:14)
                Capsule().fill(.white.opacity(0.5)).frame(width:length,height:3).position(x:width/2,y:13)
                Capsule().fill(LinearGradient(colors:[Color(red:1,green:0.74,blue:0.18),.white,Color(red:1,green:0.94,blue:0.45)],startPoint:.leading,endPoint:.trailing))
                    .frame(width:max(1,filled),height:4)
                    .position(x:left+filled/2,y:13)
                    .shadow(color:.yellow.opacity(0.7),radius:3)
                ForEach(0..<6) { i in
                    let fraction = Double(i+1)/6
                    let active = progress >= fraction
                    MedalMark(crown:i>=3,earned:active,size:22)
                        .shadow(color:active ? .yellow.opacity(0.85):.white.opacity(0.25),radius:active ? 5:2)
                        .position(x:left+length*CGFloat(fraction),y:13)
                }
                ZStack {
                    Circle().fill(.yellow.opacity(0.3)).frame(width:20,height:20)
                    Circle().fill(.white).frame(width:9,height:9)
                }.position(x:left+filled,y:13)
            }
        }.frame(height:26).allowsHitTesting(false)
    }

}


// SPECTRUM / GOLDEN BLOOM. Render only the awarded slot's transient effects;
// deterministic particles use wall-clock age and never drive the game clock.
private struct GoldenHUDControl: View {
    let pause: Bool
    var body: some View {
        Canvas { ctx,size in
            var mark=Path()
            let x=size.width/2, y=size.height/2
            if pause {
                mark.addRect(CGRect(x:x-6,y:y-7,width:4,height:14))
                mark.addRect(CGRect(x:x+2,y:y-7,width:4,height:14))
                ctx.fill(mark,with:.color(.white))
            } else {
                mark.move(to:CGPoint(x:x-6,y:y-6))
                mark.addLine(to:CGPoint(x:x+6,y:y+6))
                mark.move(to:CGPoint(x:x+6,y:y-6))
                mark.addLine(to:CGPoint(x:x-6,y:y+6))
                ctx.stroke(mark,with:.color(.white),style:StrokeStyle(lineWidth:2,lineCap:.square))
            }
        }
        .frame(width:32,height:32)
        .background(.black.opacity(0.20),in:Circle())
        .frame(width:44,height:44)
        .contentShape(Rectangle())
    }
}

private struct GoldenMedalRail: View {
    let progress: Double
    let earned: Int
    let hosts: [Int: CFTimeInterval]
    let now: CFTimeInterval
    let reduced: Bool
    let multiplayer: Bool

    private let gold = Color(red:1,green:0.83,blue:0.36)
    private let pale = Color(red:1,green:0.96,blue:0.77)
    private let dark = Color(red:0.83,green:0.57,blue:0.12)
    private let whiteGold = Color(red:1,green:0.98,blue:0.88)
    private func unit(_ t:Double)->Double { min(1,max(0,t)) }
    private func ease(_ t:Double)->Double { 1-pow(1-unit(t),3) }
    private func point(_ x:Double,_ y:Double)->CGPoint { CGPoint(x:CGFloat(x),y:CGFloat(y)) }
    private func polygon(_ points:[CGPoint])->Path {
        var path=Path()
        guard let first=points.first else{return path}
        path.move(to:first)
        for p in points.dropFirst(){path.addLine(to:p)}
        path.closeSubpath()
        return path
    }
    private func vector(_ x:Double,_ y:Double,_ r:Double,_ a:Double)->CGPoint {
        point(x+cos(a)*r,y+sin(a)*r)
    }
    private func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->Path {
        Path(CGRect(x:CGFloat(x),y:CGFloat(y),width:CGFloat(w),height:CGFloat(h)))
    }
    private func dot(_ x:Double,_ y:Double,_ r:Double)->Path {
        Path(ellipseIn:CGRect(x:CGFloat(x-r),y:CGFloat(y-r),width:CGFloat(r*2),height:CGFloat(r*2)))
    }
    private func random(_ seed:Int)->Double {
        let v=sin(Double(seed)*12.9898+78.233)*43758.5453
        return v-floor(v)
    }
    private func sparkle(_ ctx:GraphicsContext,x:Double,y:Double,r:Double,alpha:Double,angle:Double,color:Color) {
        guard r>0,alpha>0 else{return}
        var c=ctx
        c.translateBy(x:CGFloat(x),y:CGFloat(y))
        c.rotate(by:.radians(angle))
        c.opacity=unit(alpha)
        let points=[point(0,-r),point(r*0.19,-r*0.19),point(r*0.67,0),point(r*0.19,r*0.19),point(0,r),point(-r*0.19,r*0.19),point(-r*0.67,0),point(-r*0.19,-r*0.19)]
        c.fill(polygon(points),with:.color(color))
    }
    private func medal(_ ctx:GraphicsContext,x:Double,y:Double,crown:Bool,active:Bool,sx:Double=1,sy:Double=1,alpha:Double=1,angle:Double=0,flash:Double=0) {
        var c=ctx
        c.translateBy(x:CGFloat(x),y:CGFloat(y))
        c.rotate(by:.radians(angle))
        c.scaleBy(x:CGFloat(0.70*sx),y:CGFloat(0.70*sy))
        c.opacity=unit(alpha)
        let points:[CGPoint] = crown
            ? [point(-16,-12),point(-7,-4),point(0,-16),point(7,-4),point(16,-12),point(11,12),point(-11,12)]
            : [point(0,-16),point(5,-5),point(16,-4),point(8,3),point(10,15),point(0,9),point(-10,15),point(-8,3),point(-16,-4),point(-5,-5)]
        let shape=polygon(points)
        if active {
            c.fill(shape,with:.linearGradient(Gradient(colors:[pale,gold,dark]),startPoint:point(-14,-16),endPoint:point(12,16)))
            var facet=c
            facet.clip(to:shape)
            facet.fill(polygon([point(-20,-20),point(0,-20),point(0,0),point(-20,8)]),with:.color(pale.opacity(0.56)))
            facet.fill(polygon([point(0,0),point(20,-10),point(20,20),point(0,20)]),with:.color(dark.opacity(0.44)))
            if flash>0 { facet.fill(rect(-20,-20,40,40),with:.color(whiteGold.opacity(unit(flash)))) }
            c.stroke(shape,with:.color(pale),style:StrokeStyle(lineWidth:1.2,lineJoin:.miter))
        }else{
            c.fill(shape,with:.color(Color(red:0.20,green:0.25,blue:0.30).opacity(0.65)))
            c.stroke(shape,with:.color(.white.opacity(0.62)),style:StrokeStyle(lineWidth:1.25,lineJoin:.miter))
        }
        if crown {
            var line=Path()
            line.move(to:point(-11,16));line.addLine(to:point(11,16))
            c.stroke(line,with:.color(active ? gold:.white.opacity(0.62)),lineWidth:1.8)
        }
    }

    private func bloom(_ ctx:GraphicsContext,x:Double,y:Double,index:Int,q:Double) {
        guard q>=0,q<0.92 else{return}
        let k:Double=index==6 ? 1.36:index>3 ? 1.18:1
        if q<0.29 {
            let a=pow(1-q/0.29,2)*0.7
            let r=12+ease(q/0.29)*67*k
            ctx.fill(dot(x,y,r),with:.radialGradient(Gradient(colors:[whiteGold.opacity(a),gold.opacity(a*0.55),gold.opacity(0)]),center:point(x,y),startRadius:0,endRadius:CGFloat(r)))
        }
        if q<0.48 {
            let v=q/0.48
            let radius=(18+ease(v)*88)*k
            let alpha=sin(Double.pi*min(1,v*3))*pow(1-v,0.8)*0.8
            for j in 0..<10 {
                let a=Double(j)*Double.pi*2/10+0.15
                let l=radius*(0.62+Double(j%3)*0.17)
                let w=(2.3+Double(j%2)*1.1)*(1-v)
                let tip=vector(x,y,l,a)
                let mid=vector(x,y,l*0.48,a)
                let p1=point(Double(mid.x)+cos(a+Double.pi/2)*w,Double(mid.y)+sin(a+Double.pi/2)*w)
                let p2=point(Double(mid.x)-cos(a+Double.pi/2)*w,Double(mid.y)-sin(a+Double.pi/2)*w)
                var c=ctx
                c.opacity=unit(alpha)
                c.fill(polygon([vector(x,y,9,a),p1,tip,p2]),with:.linearGradient(Gradient(colors:[pale.opacity(0),whiteGold,gold,gold.opacity(0)]),startPoint:vector(x,y,9,a),endPoint:tip))
            }
        }
        if q<0.38 {
            let v=q/0.38
            let r=ease(v)*120*k
            for side in [-1.0,1.0] {
                let xx=x+side*r
                ctx.fill(rect(xx-38,y-1.6,76,3.2),with:.linearGradient(Gradient(colors:[pale.opacity(0),pale.opacity((1-v)*0.85),pale.opacity(0)]),startPoint:point(xx-38,y),endPoint:point(xx+38,y)))
            }
        }
        let count=index>3 ? 38:29
        let palette=[whiteGold,pale,gold,dark]
        for j in 0..<(count+7) {
            let large=j>=count
            let n=large ? j-count:j
            let seed=index*1000+j*13
            let angle=large ? Double(n)*Double.pi*2/7+0.24 : Double(n)*Double.pi*2/Double(count)+random(seed)*0.24
            let speed=(large ? 85+Double(n%3)*24:90+random(seed+1)*180)*k
            let life=large ? 0.65+random(seed+2)*0.23:0.45+random(seed+2)*0.46
            guard q<life else{continue}
            let a=1-q/life
            let vx=cos(angle)*speed
            let vy=sin(angle)*speed-(large ? 30:25)
            // Closed form of damped velocity with gravity; no mutable emitter arrays.
            let px=x+vx*(1-exp(-2.2*q))/2.2
            let py=y+(vy-75)*(1-exp(-2*q))/2+75*q
            let color=palette[j%4]
            let alpha=min(1,a*2.7)
            if large {
                let r=(6+random(seed+3)*6)*sin(Double.pi*min(1,q/0.14)/2)*pow(a,0.65)
                sparkle(ctx,x:px,y:py,r:r,alpha:alpha,angle:angle+q*0.65,color:color)
            }else{
                let dx=vx*exp(-2.2*q),dy=(vy-75)*exp(-2*q)+75
                let v=max(1,hypot(dx,dy))
                let tail=(15+random(seed+4)*23)*a
                let start=point(px-dx/v*tail,py-dy/v*tail)
                let end=point(px,py)
                let radius=(1+random(seed+3)*1.8)*a
                var c=ctx;c.opacity=alpha
                var path=Path();path.move(to:start);path.addLine(to:end)
                c.stroke(path,with:.linearGradient(Gradient(colors:[color.opacity(0),color]),startPoint:start,endPoint:end),style:StrokeStyle(lineWidth:CGFloat(radius+0.3),lineCap:.round))
                c.fill(dot(px,py,radius*0.75),with:.color(color))
            }
        }
    }

    var body: some View {
        Color.clear.frame(height:26)
            .overlay(alignment:.topLeading) {
                Canvas { ctx,size in
                    let width=Double(size.width)
                    let left=12.0, length=max(1,width-24), y=109.0
                    let filled=length*unit(progress)
                    ctx.fill(rect(left,y-1,length,2),with:.color(.white.opacity(0.50)))
                    ctx.fill(rect(left,y-1,filled,2),with:.color(gold))
                    ctx.fill(dot(left,y,3.5),with:.color(gold))
                    // Only live impacts are drawn. Earned icons settle to static art.
                    if !reduced {
                        for i in 1...6 {
                            if let host=hosts[i] { bloom(ctx,x:left+length*Double(i)/6,y:y,index:i,q:now-host-0.22) }
                        }
                    }
                    for i in 1...6 {
                        let x=left+length*Double(i)/6
                        let active=i<=earned || (multiplayer && progress>=Double(i)/6)
                        let t=hosts[i].map{max(0,now-$0)} ?? 2
                        if !active || reduced || t>=1.15 {
                            medal(ctx,x:x,y:y,crown:i>3,active:active)
                        }else if t<0.22 {
                            if t<0.09 {
                                let u=t/0.09
                                medal(ctx,x:x,y:y,crown:i>3,active:false,sx:1-0.48*u,sy:1-0.48*u,alpha:1-u)
                            }
                            let u=unit(t/0.22)
                            let yy=y-90*(1-u*u*u)
                            for j in -1...1 {
                                let xx=x+Double(j)*7
                                var c=ctx;c.opacity=u*0.72
                                c.fill(polygon([point(xx,yy-52),point(xx+2,yy-9),point(xx-2,yy-9)]),with:.linearGradient(Gradient(colors:[pale.opacity(0),pale]),startPoint:point(xx,yy-52),endPoint:point(xx,yy-9)))
                            }
                            medal(ctx,x:x,y:yy,crown:i>3,active:true,sx:0.72+0.28*u,sy:0.8+0.35*u,alpha:unit(u*6),angle:-0.16*(1-u))
                        }else{
                            let q=t-0.22,k=exp(-q*10.5),osc=cos(q*29)
                            let bounce = -max(0,sin(q*24))*17*k
                            medal(ctx,x:x,y:y+bounce,crown:i>3,active:true,sx:1+0.32*k*osc,sy:1-0.28*k*osc,angle:0.065*k*sin(q*29),flash:exp(-q*22)*0.9)
                            if q>0.09 && q<0.46 {
                                let u=(q-0.09)/0.37
                                sparkle(ctx,x:x+12,y:y-12,r:13*sin(u*Double.pi),alpha:1-u,angle:0.1,color:whiteGold)
                            }
                        }
                    }
                }
                .frame(height:230)
                .offset(y:-96)
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("\(min(3,earned)) stars, \(max(0,earned-3)) crowns")
            .allowsHitTesting(false)
    }
}

struct TileBoard: View {
    let notes: [Note]
    let removed: Set<Int>
    let successful: Set<Int>
    let clock: Double
    let duration: Double
    let holds: [Int:ActiveHold]
    let releasedHolds: [Int:ReleasedHold]
    let failedNote: Int?
    let effects: [HitEffect]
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
            let line = h*0.52
            let band = CGRect(x:0,y:line-32,width:size.width,height:64)
            if GamePreferences.theme != "Minimal" {
                context.fill(Path(band),with:.linearGradient(Gradient(colors:[.clear,.white.opacity(0.06),.white.opacity(0.48),.white.opacity(0.06),.clear]),startPoint:CGPoint(x:0,y:band.minY),endPoint:CGPoint(x:0,y:band.maxY)))
            }
            for note in TileRules.visible(notes, at: clock) {
                let r = rect(note)
                if r.maxY < 0 || r.minY > h { continue }
                if failedNote == note.id {
                    context.fill(Path(r),with:.color(Color(red:0.93,green:0.10,blue:0.29)))
                    continue
                }
                let done = successful.contains(note.id)
                let release = releasedHolds[note.id]
                let fade = release?.fade(at:clock) ?? 0
                if note.isSlide {
                    RhythmPolish.slide(context:context,rect:r,note:note,
                                       done:done,hold:holds[note.id],screenHeight:h)
                    if let release = release, fade > 0 {
                        var old = context
                        old.opacity = fade
                        var snapshot = release.hold
                        snapshot.fillFraction=release.fraction
                        old.drawLayer { layer in
                            RhythmPolish.slide(context:layer,rect:r,note:note,done:false,hold:snapshot,screenHeight:h)
                        }
                    }
                    continue
                }
                RhythmPolish.tile(context:context,rect:r,done:done,long:note.hold > 0)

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
                        RhythmPolish.hold(context:context,rect:r,fingerY:r.maxY-r.height*CGFloat(hold.fillFraction),clock:clock)
                    }
                    if let release = release, fade > 0 {
                        let y = r.maxY-r.height*CGFloat(release.fraction)
                        var old = context
                        old.opacity = fade
                        old.drawLayer { layer in
                            RhythmPolish.tile(context:layer,rect:r,done:false,long:true)
                            RhythmPolish.hold(context:layer,rect:r,fingerY:y,clock:release.time)
                        }
                        RhythmPolish.releaseSpark(context:context,rect:r,y:y,fade:fade)
                    }
                }
            }
            for fx in effects where fx.label != "MISS" {
                let age = (clock-fx.time)/max(0.01,fx.rate)
                if age >= 0 && age < 0.50 {
                    let t = age/0.50
                    let fade = pow(1-t,2)
                    let x = fx.x.map { CGFloat($0)*size.width } ?? (edge(fx.lane)+edge(fx.lane+1))/2
                    let y = h*CGFloat(fx.y)
                    let tint=ThemeStyle.hitColor(fx.label)
                    let flash = CGRect(x:edge(fx.lane),y:y-h*0.16,width:edge(fx.lane+1)-edge(fx.lane),height:h*0.32)
                    if GamePreferences.flashes {context.fill(Path(flash),with:.linearGradient(Gradient(colors:[.clear,tint.opacity(fade*0.25),.white.opacity(fade*0.42),tint.opacity(fade*0.25),.clear]),startPoint:CGPoint(x:x,y:flash.minY),endPoint:CGPoint(x:x,y:flash.maxY)))}
                    if GamePreferences.particles>0 {RhythmPolish.burst(context:context,center:CGPoint(x:x,y:y),progress:t,tint:tint,fade:fade)
                    RhythmPolish.glass(context:context,center:CGPoint(x:x,y:y),age:age,quality:fx.label)}

                }
            }
            for fx in effects where fx.label=="MISS" || (fx.points>0 && fx.floatingNote != nil && GamePreferences.floatingPoints) {
                let age = (clock-fx.time)/max(0.01,fx.rate)
                if age >= 0 && age < 0.80 {
                    let x:CGFloat,y:CGFloat
                    if let note=fx.floatingNote,fx.label != "MISS"{
                        let top=TileRules.top(note,at:clock)
                        x=CGFloat(TileRules.xCenter(note,at:clock,y:top))*size.width
                        y=h*CGFloat(top)-CGFloat(16+age*22)
                    }else{
                        x=fx.x.map{CGFloat($0)*size.width} ?? (edge(fx.lane)+edge(fx.lane+1))/2
                        y=max(24,h*CGFloat(fx.y)-CGFloat(32+age*90))
                    }
                    var layer = context
                    layer.opacity = min(1,(0.8-age)*4)
                    let miss=fx.label=="MISS"
                    let value=miss ? "MISS":"+\(fx.points)"
                    if miss{
                        var glow=layer;glow.addFilter(.blur(radius:4))
                        glow.draw(Text(value).font(.system(size:22,weight:.heavy)).foregroundColor(ThemeStyle.miss),at:CGPoint(x:x,y:y))
                    }
                    layer.draw(Text(value).font(.custom("AvenirNext-Heavy",size:miss ? 22:26)).foregroundColor(miss ? ThemeStyle.miss:.white),at:CGPoint(x:x,y:y))
                }
            }
            for lane in 1..<4 {
                context.fill(Path(CGRect(x:edge(lane)-px/2,y:0,width:px,height:h)),with:.color(.white.opacity(0.55)))
            }
        }
    }
}

// A display-link runs only while the board is active and follows display refresh.
struct FrameClock: UIViewRepresentable {
    let running: Bool
    let tick: () -> Void
    func makeCoordinator() -> Driver { Driver() }
    func makeUIView(context: Context) -> UIView { let view=UIView(frame:.zero);view.isUserInteractionEnabled=false;return view }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.tick = tick
        context.coordinator.setRunning(running)
    }
    static func dismantleUIView(_ uiView: UIView, coordinator: Driver) {
        coordinator.setRunning(false)
    }
    final class Driver: NSObject {
        var tick: (() -> Void)?
        private var link: CADisplayLink?
        func setRunning(_ running: Bool) {
            if running && link == nil {
                let display = CADisplayLink(target: self, selector: #selector(frame))
                let requested=GamePreferences.fps==0 ? 120:GamePreferences.fps
                let maximum = Float(min(requested, UIScreen.main.maximumFramesPerSecond))
                display.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
                display.add(to: .main, forMode: .common)
                link = display
            } else if !running {
                link?.invalidate()
                link = nil
            }
        }
        @objc private func frame() { tick?() }
    }
}

// Wrong taps remain marked on the frozen board until the player retries or continues.
struct MissTapMarker: View {
    let touch: CGPoint
    let boardSize: CGSize
    var body: some View {
        let side = boardSize.width/4
        let x = min(boardSize.width-side/2,max(side/2,touch.x*boardSize.width))
        let y = min(boardSize.height-side/2,max(side/2,touch.y*boardSize.height))
        let red = Color(red:1,green:0.12,blue:0.22)
        ZStack {
            RoundedRectangle(cornerRadius:3)
                .fill(LinearGradient(colors:[red,Color(red:0.72,green:0.01,blue:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing))
            RoundedRectangle(cornerRadius:3).strokeBorder(.white.opacity(0.9),lineWidth:2)
            Image(systemName:"xmark").font(.system(size:side*0.32,weight:.heavy)).foregroundStyle(.white)
        }.frame(width:side,height:side)
            .shadow(color:red.opacity(0.9),radius:12)
            .position(x:x,y:y)
    }
}

struct MedalCelebration: View {
    let index: Int
    let age: Double
    var body: some View {
        let major = index == 3 || index == 6
        let fade = min(1,max(0,(1.65-age)*3))
        let count = major ? 3 : 1
        ZStack {
            Canvas { ctx,size in
                let center = CGPoint(x:size.width/2,y:size.height/2)
                for i in 0..<(major ? 32 : 14) {
                    let a = Double(i)*2.39996
                    let distance = CGFloat(24+age*Double(48+i%5*20))
                    let x = center.x+CGFloat(cos(a))*distance
                    let y = center.y+CGFloat(sin(a))*distance+CGFloat(32*age*age)
                    let r = CGFloat(3+i%4)
                    var p = Path()
                    p.move(to:CGPoint(x:x,y:y-r))
                    p.addLine(to:CGPoint(x:x+r,y:y))
                    p.addLine(to:CGPoint(x:x,y:y+r))
                    p.addLine(to:CGPoint(x:x-r,y:y))
                    p.closeSubpath()
                    ctx.fill(p,with:.color((i%3==0 ? Color.white:Color.yellow).opacity(fade*0.85)))
                }
            }
            VStack(spacing:6) {
                HStack(spacing:5) {
                    ForEach(0..<count,id:\.self) { i in
                        MedalMark(crown:index>3,earned:true,size:major ? 42:35)
                            .shadow(color:.white,radius:2).shadow(color:.yellow,radius:9)
                            .rotationEffect(.degrees(Double(i-(count-1)/2)*12))
                    }
                }
                Text(index == 3 ? "UNBELIEVABLE" : index == 6 ? "ENDLESS MODE" : index<=3 ? "STAR EARNED" : "CROWN EARNED")
                    .font(.custom("AvenirNext-HeavyItalic",size:major ? 29:21))
                    .foregroundStyle(LinearGradient(colors:[.white,.yellow,.orange],startPoint:.top,endPoint:.bottom))
                    .shadow(color:.purple,radius:3,x:1,y:3)
            }
        }.frame(width:330,height:145)
            .scaleEffect(1+0.32*exp(-age*6)*cos(age*14))
            .opacity(fade)
    }
}

struct ShieldBanner: View {
    let remaining: Double
    var body: some View {
        VStack(spacing:4) {
            Label(String(format:"SHIELD %.1fs",remaining),systemImage:"shield.fill")
                .font(.system(size:12,weight:.heavy,design:.rounded)).monospacedDigit()
                .foregroundStyle(.white)
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.22))
                    .overlay(alignment:.leading) {
                        Capsule().fill(LinearGradient(colors:[.white,ThemeStyle.current.accent],startPoint:.leading,endPoint:.trailing))
                            .frame(width:geo.size.width*CGFloat(remaining/ShieldRules.duration))
                    }
            }.frame(width:112,height:4)
        }.padding(9).background(ThemeStyle.current.accentDeep.opacity(0.75),in:RoundedRectangle(cornerRadius:12))
            .shadow(color:ThemeStyle.current.accent.opacity(0.8),radius:7)
    }
}

struct ScoreHUD: View {
    @AppStorage("MagicTiles.ShowTiming") private var showTiming = true
    let score: Int
    let best: Int
    let chain: Int
    let effect: HitEffect?
    let clock: Double
    let rate: Double
    var body: some View {
        let age = effect.map { max(0,(clock-$0.time)/max(0.01,rate)) } ?? 10
        let live = age < 0.75
        let pulse = live ? exp(-age*10) : 0
        let perfect = effect?.perfect == true
        let tint=ThemeStyle.judgment(effect?.label ?? "")
        ZStack(alignment:.top) {
            // Small, single-canvas impact flourish directly behind the judgment.
            Canvas { ctx,size in
                guard live,GamePreferences.particles>0 else { return }
                let fade = max(0,1-age/0.75)
                let center = CGPoint(x:size.width/2,y:88)
                let radius = CGFloat(52+age*95)
                let glow = CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
                ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.52),tint.opacity(fade*0.22),.clear]),center:center,startRadius:0,endRadius:radius))
                for i in 0..<Int(Double(perfect ? 14 : 8)*GamePreferences.particles) {
                    let angle = Double(i)*Double.pi/6+0.24
                    let distance = CGFloat(28+age*110)
                    let x = center.x+CGFloat(cos(angle))*distance
                    let y = center.y+CGFloat(sin(angle))*distance*0.55
                    let r = CGFloat(3+Double(i%3)*1.8)*CGFloat(fade)
                    var shard=Path()
                    let kind=i%5
                    let shapeTint=ThemeStyle.judgment(effect?.label ?? "")
                    switch kind{
                    case 0:
                        // Four-point sparkle.
                        for j in 0..<8{
                            let a=Double(j)*Double.pi/4
                            let d=j%2==0 ? r*1.6:r*0.35
                            let point=CGPoint(x:x+CGFloat(cos(a))*d,y:y+CGFloat(sin(a))*d)
                            if j==0{shard.move(to:point)}else{shard.addLine(to:point)}
                        }
                        shard.closeSubpath()
                    case 1:
                        shard.addEllipse(in:CGRect(x:x-r*0.65,y:y-r*0.65,width:r*1.3,height:r*1.3))
                    case 2:
                        shard.move(to:CGPoint(x:x,y:y-r*1.7));shard.addLine(to:CGPoint(x:x+r,y:y));shard.addLine(to:CGPoint(x:x,y:y+r*1.7));shard.addLine(to:CGPoint(x:x-r,y:y));shard.closeSubpath()
                    case 3:
                        shard.move(to:CGPoint(x:x-r,y:y+r));shard.addLine(to:CGPoint(x:x,y:y-r*1.5));shard.addLine(to:CGPoint(x:x+r,y:y+r));shard.closeSubpath()
                    default:
                        shard.addRoundedRect(in:CGRect(x:x-r*0.45,y:y-r,width:r*0.9,height:r*2),cornerSize:CGSize(width:r*0.25,height:r*0.25))
                    }
                    if kind==1 || kind==3{ctx.stroke(shard,with:.color(shapeTint.opacity(fade*0.9)),lineWidth:1.1)}
                    else{ctx.fill(shard,with:.color(shapeTint.opacity(fade*0.72)));if perfect{ctx.stroke(shard,with:.color(.white.opacity(fade*0.7)),lineWidth:0.7)}}
                }
                let streak = CGRect(x:center.x-108,y:center.y+12,width:216,height:4)
                ctx.fill(Path(streak),with:.linearGradient(Gradient(colors:[.clear,tint.opacity(fade),.white.opacity(fade),tint.opacity(fade),.clear]),startPoint:CGPoint(x:streak.minX,y:streak.midY),endPoint:CGPoint(x:streak.maxX,y:streak.midY)))
            }.frame(height:150).allowsHitTesting(false)
            VStack(spacing:0) {
                GameScoreReveal(score:score)
                    .foregroundStyle(.white)
                    .shadow(color:.black.opacity(0.25),radius:3,x:0,y:3)
                    .shadow(color:tint.opacity(pulse*0.85),radius:12)
                ZStack {
                    if live, let effect = effect {
                        JudgmentBanner(label:effect.label,perfect:effect.perfect,age:age)
                        if effect.points > 0 && GamePreferences.floatingPoints {
                            Text("+\(effect.points)").font(.custom("AvenirNext-HeavyItalic",size:19))
                                .foregroundStyle(.white)
                                .shadow(color:tint,radius:5)
                                .offset(x:115,y:CGFloat(-15-age*38))
                                .opacity(max(0,1-age/0.75))
                        }
                    }
                }.frame(height:44)
                if showTiming,live,let ms=effect?.timingMS {
                    let label=TimingRules.label(ms)
                    Text("\(label) · \(String(format:"%+.0f ms",ms))")
                        .font(.system(size:11,weight:.heavy,design:.monospaced))
                        .foregroundStyle(label=="ON BEAT" ? ThemeStyle.complete : label=="EARLY" ? ThemeStyle.current.accent : ThemeStyle.warning)
                        .padding(.horizontal,8).padding(.vertical,3)
                        .background(.black.opacity(0.48),in:Capsule())
                        .opacity(min(1,max(0,(0.75-age)*6)))
                }
                if chain > 1 {
                    HStack(spacing:4) {
                        Image(systemName:"bolt.fill").foregroundStyle(ThemeStyle.medal)
                        Text("×\(chain)").monospacedDigit()
                        Text("COMBO").font(.system(size:9,weight:.heavy)).tracking(1)
                    }.font(.custom("AvenirNext-HeavyItalic",size:17))
                        .foregroundStyle(.white).padding(.horizontal,10).padding(.vertical,4)
                        .background(.black.opacity(0.15),in:Capsule())
                        .shadow(color:tint.opacity(pulse),radius:7)
                }
            }
        }.frame(height:showTiming ? 169:147)
    }
}

struct JudgmentBanner: View {
    let label: String
    let perfect: Bool
    let age: Double
    var body: some View {
        let fade = min(1,max(0,(0.75-age)*6))
        let punch = 1+0.32*exp(-age*11)*cos(age*24)
        let colors=ThemeStyle.judgmentGradient(label)
        ZStack {
            Text(label).font(.custom("AvenirNext-HeavyItalic",size:35)).tracking(0.6)
                .foregroundStyle(ThemeStyle.current.accentDeep.opacity(0.6)).offset(x:2,y:4)
            Text(label).font(.custom("AvenirNext-HeavyItalic",size:35)).tracking(0.6)
                .foregroundStyle(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                .shadow(color:.white,radius:0,x:1,y:0)
                .shadow(color:.white,radius:0,x:-1,y:0)
                .shadow(color:.white,radius:0,x:0,y:1)
                .shadow(color:.white,radius:0,x:0,y:-1)
                .shadow(color:colors[1].opacity(0.8),radius:8)
            Image(systemName:"sparkle").font(.system(size:16,weight:.heavy)).foregroundStyle(.white)
                .offset(x:-82-CGFloat(age*20),y:-13).opacity(fade)
            Image(systemName:"sparkle").font(.system(size:12,weight:.heavy)).foregroundStyle(.white)
                .offset(x:86+CGFloat(age*20),y:11).opacity(fade)
        }.scaleEffect(punch).offset(y:CGFloat(-age*8)).opacity(fade)
    }
}

struct TileBackdrop: View {
    let clock: Double
    let progress: Double
    let combo: Int
    let effect: HitEffect?
    let beatPulse:Double
    let particleSeed:Int
    var motionFrame:MotionDesignFrame?=nil
    var reactiveColorFrame:BeatReactiveColorFrame?=nil
    var previewPreset:String?=nil
    var previewTheme:String?=nil
    var profileDensity:Double?=nil
    var profileTint:Color?=nil
    var profileSize:Double?=nil
    @Environment(\.accessibilityReduceMotion) private var reduced

    private static let palettes: [[SIMD3<Double>]] = [
        [SIMD3(0.35,0.78,0.98), SIMD3(0.46,0.91,1.0), SIMD3(0.25,0.40,0.86)],
        [SIMD3(0.30,0.80,0.30), SIMD3(0.40,0.97,0.58), SIMD3(0.12,0.68,0.51)],
        [SIMD3(0.57,0.43,0.73), SIMD3(0.99,0.44,0.86), SIMD3(0.60,0.40,0.80)],
        [SIMD3(0.98,0.48,0.35), SIMD3(1.0,0.78,0.45), SIMD3(0.77,0.34,0.70)],
        [SIMD3(0.32,0.38,0.85), SIMD3(0.63,0.62,1.0), SIMD3(0.36,0.27,0.70)]
    ]
    // The lyrics and backdrop share exactly the same Classic palette
    // interpolation and the same game clock. Scale changes value only.
    static func backgroundPalette(clock:Double,theme:String,scale:Double=1)->[Color]{
        guard theme=="Classic" else{return ThemeStyle.background(theme)}
        let phase=max(0,clock.isFinite ? clock:0)/12
        let index=Int(phase)%Self.palettes.count
        let next=(index+1)%Self.palettes.count
        let f=min(1,max(0,((phase-floor(phase))-0.66)/0.34))
        let blend=f*f*(3-2*f)
        return zip(Self.palettes[index],Self.palettes[next]).map{pair in
            let v=(pair.0*(1-blend)+pair.1*blend)*scale
            return Color(red:v.x,green:v.y,blue:v.z)
        }
    }
    // Keep the theme's original light/dark character while borrowing its own accents.
    static func reactivePalette(theme:String,index:Int)->[Color] {
        let index=max(0,index)
        if theme=="Classic" {
            return palettes[index%palettes.count].map{Color(red:$0.x,green:$0.y,blue:$0.z)}
        }
        let palette=ThemeStyle.palette(theme)
        let slot=index%3
        guard slot != 0 else{return palette.background}
        let accent=slot==1 ? palette.accentDeep:palette.accent
        let amount=theme=="Neon" ? (slot==1 ? 0.72:0.48):0.70
        return palette.background.map{mixColor($0,accent,amount:amount)}
    }
    private static func mixColor(_ first:Color,_ second:Color,amount:Double)->Color {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        var rr:CGFloat=0,gg:CGFloat=0,bb:CGFloat=0,aa:CGFloat=0
        guard UIColor(first).getRed(&r,green:&g,blue:&b,alpha:&a),
              UIColor(second).getRed(&rr,green:&gg,blue:&bb,alpha:&aa) else{return first}
        let t=CGFloat(min(1,max(0,amount)))
        return Color(red:Double(r+(rr-r)*t),green:Double(g+(gg-g)*t),blue:Double(b+(bb-b)*t))
    }
    static func reactiveDisplayPalette(theme:String,frame:BeatReactiveColorFrame)->[Color] {
        let from=reactivePalette(theme:theme,index:frame.previous)
        let to=reactivePalette(theme:theme,index:frame.current)
        let p=MotionDesignTimeline.ease(frame.progress)
        return zip(from,to).map{mixColor($0.0,$0.1,amount:p)}
    }
    private static func motionRGB(_ color:Color)->SIMD3<Double>? {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return nil}
        return SIMD3(Double(r),Double(g),Double(b))
    }
    // Motion Mix reads the very same palette and clock as the backdrop.
    // Beat-reactive color overrides Classic's free-running color cycle.
    static func motionInkPalette(theme:String,clock:Double,reactiveFrame:BeatReactiveColorFrame?)->[Color] {
        let fallback:[Color]=theme=="Minimal" ? [.black,.gray,.black]:[
            ThemeStyle.accent(theme),backgroundPalette(clock:clock,theme:theme).last ?? .purple,.white
        ]
        guard theme=="Classic" || reactiveFrame != nil else{return fallback}
        let background=reactiveFrame.map{reactiveDisplayPalette(theme:theme,frame:$0)}
            ?? backgroundPalette(clock:clock,theme:theme)
        let rgb=background.compactMap{motionRGB($0)}
        let resting=backgroundPalette(clock:0,theme:theme).compactMap{motionRGB($0)}
        guard !rgb.isEmpty,!resting.isEmpty else{return fallback}
        let lightness=resting.reduce(0.0){$0+MotionDesignInk.luminance($1)}/Double(resting.count)
        let darkInk=theme=="Classic" || theme=="Minimal" || lightness>=0.5
        let colors=MotionDesignInk.palette(background:rgb,darkInk:darkInk)
        return colors.map{Color(red:$0.x,green:$0.y,blue:$0.z)}
    }
    private func drawReactiveBackground(_ ctx:GraphicsContext,size:CGSize,theme:String,frame:BeatReactiveColorFrame) {
        let full=Path(CGRect(origin:.zero,size:size))
        let end=CGPoint(x:size.width,y:size.height)
        let to=Self.reactivePalette(theme:theme,index:frame.current)
        if reduced || frame.progress>=1 || frame.previous==frame.current {
            ctx.fill(full,with:.linearGradient(Gradient(colors:to),startPoint:.zero,endPoint:end))
            return
        }
        let from=Self.reactivePalette(theme:theme,index:frame.previous)
        ctx.fill(full,with:.linearGradient(Gradient(colors:from),startPoint:.zero,endPoint:end))
        guard size.width>0,size.height>0,frame.progress>0 else{return}
        let cell=size.width/CGFloat(BeatReactiveColorTimeline.columns)
        let nx=Int(ceil(size.width/cell/2))+1,ny=Int(ceil(size.height/cell/2))+1
        let maxD=BeatReactiveColorTimeline.distance(x:nx,y:ny)
        var mask=Path(),shadow=Path()
        for y in -ny...ny {
            for x in -nx...nx {
                let scale=BeatReactiveColorTimeline.squareScale(progress:frame.progress,x:x,y:y,maxDistance:maxD)
                guard scale>0.0001 else{continue}
                let side=cell*CGFloat(scale)+0.04
                let cx=size.width/2+CGFloat(x)*cell,cy=size.height/2+CGFloat(y)*cell
                let rect=CGRect(x:cx-side/2,y:cy-side/2,width:side,height:side)
                mask.addRect(rect)
                // Subtle dark offset under moving squares, gone as they settle.
                let offset=cell*0.10*CGFloat(min(1,max(0,(1.02-scale)/0.28)))
                if offset>0.01 {shadow.addRect(rect.offsetBy(dx:-offset,dy:offset))}
            }
        }
        // One gradient and one nonzero-winding mask; no view per square.
        ctx.fill(shadow,with:.color(.black.opacity(0.30)))
        var layer=ctx
        layer.clip(to:mask)
        layer.fill(full,with:.linearGradient(Gradient(colors:to),startPoint:.zero,endPoint:end))
    }
    private func color(_ v: SIMD3<Double>) -> Color { Color(red:v.x,green:v.y,blue:v.z) }
    private func unit(_ x: Double) -> Double { x-floor(x) }
    private func seed(_ i: Int, _ salt: Int) -> Double {
        unit(sin(Double(i*137+salt*271+19+particleSeed)*12.9898)*43758.5453)
    }
    private func legacySeed(_ i:Int,_ salt:Int)->Double {
        unit(sin(Double(i*137+salt*271+19)*12.9898)*43758.5453)
    }
    private func polygon(_ center: CGPoint, _ radius: CGFloat, _ sides: Int, _ angle: Double) -> Path {
        var p = Path()
        for k in 0..<sides {
            let a = angle+Double(k)*2*Double.pi/Double(sides)
            let q = CGPoint(x:center.x+radius*CGFloat(cos(a)),y:center.y+radius*CGFloat(sin(a)))
            if k == 0 { p.move(to:q) } else { p.addLine(to:q) }
        }
        p.closeSubpath(); return p
    }
    private func sparkle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        var p = Path()
        for k in 0..<8 {
            let a = Double(k)*Double.pi/4
            let r = k%2 == 0 ? radius : radius*0.18
            let q = CGPoint(x:center.x+r*CGFloat(cos(a)),y:center.y+r*CGFloat(sin(a)))
            if k == 0 { p.move(to:q) } else { p.addLine(to:q) }
        }
        p.closeSubpath(); return p
    }
    private func drawClassicParticles(_ ctx:GraphicsContext,size:CGSize,time t:Double,theme:String,density:Double){
        let w=size.width,h=size.height
        if theme=="Minimal"{
                for i in 0..<Int(36*density){
                    let life=unit(legacySeed(i,23)+t*(0.024+legacySeed(i,24)*0.035))
                    let x=w*CGFloat(legacySeed(i,25))+CGFloat(sin(t*0.35+Double(i)))*w*0.05
                    let y=h*CGFloat(1.12-life*1.24)
                    let r=CGFloat(0.6+legacySeed(i,26)*2)
                    ctx.fill(Path(ellipseIn:CGRect(x:x,y:y,width:r*2,height:r*2)),with:.color(.black.opacity(0.19*sin(life*Double.pi))))
                }

            return
        }
            // Confetti has distinct downward speeds, lifetimes and rotation.
            for i in 0..<Int(18*density) {
                let speed = 0.075+legacySeed(i,7)*0.12
                let life = unit(legacySeed(i,8)+t*speed)
                let x = w*CGFloat(legacySeed(i,9))+CGFloat(sin(t*(0.6+legacySeed(i,10))+Double(i)*2.1))*w*0.042
                let y = h*CGFloat(life*1.18-0.09)
                let radius=w*CGFloat(0.007+legacySeed(i,11)*0.019)*CGFloat(profileSize ?? (1+(reduced ? 0:beatPulse*0.035)))
                let spin = legacySeed(i,12)*6.28+t*(0.55+legacySeed(i,13)*1.1)*(i%2==0 ? 1 : -1)
                let fade = min(1,life*12,(1-life)*12)
                let shimmer = 0.6+0.4*sin(t*3.1+Double(i)*1.7)
                let alpha = (0.12+legacySeed(i,14)*0.24)*fade*shimmer
                let p = polygon(CGPoint(x:x,y:y),radius,i%5==0 ? 3:4,spin)
                let tint = profileTint ?? (i%4==0 ? ThemeStyle.accent(theme) : .white)
                ctx.fill(p,with:.color(tint.opacity(alpha)))
            }
            // A second independent layer of tiny moving glints and soft halos.
            for i in 0..<Int(26*density) {
                let rate = 0.28+legacySeed(i,15)*0.62
                let cycle = unit(t*rate+legacySeed(i,16))
                let pulse = pow(max(0,sin(cycle*Double.pi)),7)
                let x = w*CGFloat(unit(legacySeed(i,17)+t*0.005))
                let y = h*CGFloat(unit(legacySeed(i,18)+t*(0.012+legacySeed(i,19)*0.023)))
                let r = CGFloat(1+legacySeed(i,20)*2.5)*CGFloat(profileSize ?? 1)
                let center = CGPoint(x:x,y:y)
                let opacity = pulse*(0.28+legacySeed(i,21)*0.64)
                let glint=profileTint ?? .white
                if i%4==0 {
                    let halo = r*4
                    ctx.fill(Path(ellipseIn:CGRect(x:x-halo,y:y-halo,width:2*halo,height:2*halo)),with:.radialGradient(Gradient(colors:[glint.opacity(opacity*0.7),glint.opacity(opacity*0.16),.clear]),center:center,startRadius:0,endRadius:halo))
                    ctx.fill(sparkle(center,r*2),with:.color(glint.opacity(opacity)))
                } else {
                    ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(glint.opacity(opacity)))
                }
            }

    }
    func drawParticles(_ ctx:GraphicsContext,size:CGSize,time:Double,theme:String){
        let w=size.width,h=size.height
        let density=profileDensity ?? (previewPreset==nil ? min(1,max(0,GamePreferences.particles)):1)
        let requested=MotionDesignTimeline.canonicalPreset(previewPreset ?? GamePreferences.particlePreset)
        guard requested != "Off" else{return}
        if MotionDesignTimeline.presets.contains(requested) {
            guard density>0,!reduced else{return}
            let frame=motionFrame ?? (previewPreset != nil && profileDensity == nil ? MotionDesignTimeline.preview.frame(at:time):nil)
            if let frame=frame {
                let colors=Self.motionInkPalette(theme:theme,clock:clock,reactiveFrame:reactiveColorFrame)
                MusicMotionRenderer.draw(ctx,size:size,frame:frame,density:density,colors:colors)
            }
            return
        }
        let preset=BackdropVariation.preset(requested,seed:particleSeed)
        if preset=="Classic"{
            drawClassicParticles(ctx,size:size,time:time,theme:theme,density:density)
            return
        }
        let count=Int((preset=="Dust" ? 52.0:preset=="Confetti" ? 25.0:38.0)*density)
        let ink:Color=theme=="Minimal" ? .black:.white
        let accent=ThemeStyle.accent(theme)
        for i in 0..<count{
            let kind=BackdropVariation.shape(preset,index:i,seed:particleSeed)
            let speed=0.018+seed(i,70)*0.055
            let life=unit(seed(i,71)+time*speed)
            let drift=sin(time*(0.15+seed(i,72)*0.45)+Double(i)*1.6)
            let x=w*CGFloat(seed(i,73))+CGFloat(drift)*w*0.035
            let margin=w*0.06
            let down=i%3==0
            let y=down ? -margin+(h+2*margin)*CGFloat(life):h+margin-(h+2*margin)*CGFloat(life)
            let center=CGPoint(x:x,y:y)
            let r=CGFloat(1.0+seed(i,74)*(kind==0 ? 2.4:5.2))*CGFloat(profileSize ?? (1+(reduced ? 0:beatPulse*0.10)))
            let fade=min(1,life*8,(1-life)*8)
            let pulse=0.68+0.32*sin(time*(0.9+seed(i,75)*2)+Double(i)*1.8)
            let alpha=(0.12+seed(i,76)*0.25)*fade*pulse
            let tint=profileTint ?? (theme=="Minimal" ? ink:(i%4==0 ? accent:ink))
            let spin=seed(i,77)*2*Double.pi+time*(0.18+seed(i,78)*0.7)*(i%2==0 ? 1:-1)
            switch kind{
            case 0:
                ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(tint.opacity(alpha*0.78)))
            case 1:
                let halo=r*2.7
                ctx.fill(Path(ellipseIn:CGRect(x:x-halo,y:y-halo,width:2*halo,height:2*halo)),with:.radialGradient(Gradient(colors:[tint.opacity(alpha*0.55),.clear]),center:center,startRadius:0,endRadius:halo))
                ctx.fill(sparkle(center,r*1.65),with:.color(tint.opacity(alpha)))
            case 2,3,4:
                let sides=kind==2 ? 3:kind==3 ? 4:6
                ctx.fill(polygon(center,r,sides,spin),with:.color(tint.opacity(alpha)))
            default:
                ctx.stroke(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(tint.opacity(alpha)),lineWidth:1)
            }
        }
    }
    var body: some View {
        Canvas(opaque:true,colorMode:.nonLinear) { ctx,size in
            let w = size.width, h = size.height
            let t = max(0,clock)
            let theme=previewTheme ?? GamePreferences.theme
            let palette=Self.backgroundPalette(clock:t,theme:theme)
            let full = Path(CGRect(origin:.zero,size:size))
            if let frame=reactiveColorFrame {
                drawReactiveBackground(ctx,size:size,theme:theme,frame:frame)
            }else{
                ctx.fill(full,with:.linearGradient(Gradient(colors:palette),startPoint:.zero,endPoint:CGPoint(x:w,y:h)))
            }
            ctx.fill(full,with:.radialGradient(Gradient(colors:[.white.opacity(theme=="Minimal" ? 0.06:0.32),.white.opacity(theme=="Minimal" ? 0.02:0.06),.clear]),center:CGPoint(x:w*0.52,y:h*0.43),startRadius:0,endRadius:h*0.54))
            // New motion presets use only music-driven geometry: no ambient
            // free-running legacy silhouettes or parallax layered underneath.
            if MotionDesignTimeline.presets.contains(MotionDesignTimeline.canonicalPreset(previewPreset ?? GamePreferences.particlePreset)) {
                drawParticles(ctx,size:size,time:t,theme:theme)
            } else {
            if theme=="Minimal" {
                for i in 0..<Int(7*GamePreferences.particles){
                    let life=unit(seed(i,21)+t*0.026)
                    let center=CGPoint(x:w*CGFloat(seed(i,20))+CGFloat(sin(t*0.14+Double(i)))*w*0.12,y:h*CGFloat(1.1-life*1.25))
                    let radius=w*CGFloat(0.20+seed(i,22)*0.25)
                    let r=CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius)
                    ctx.fill(Path(ellipseIn:r),with:.radialGradient(Gradient(colors:[.gray.opacity(0.16*sin(life*Double.pi)),.clear]),center:center,startRadius:0,endRadius:radius))
                }
                drawParticles(ctx,size:size,time:reduced ? 0:t,theme:theme)
                return
            }
            // Oversized glass-like facets, with very slow parallax.
            for i in 0..<5 {
                let offset = CGFloat(i)*w*0.54-w*1.1+CGFloat(sin(t*0.085))*w*0.15
                var p = Path()
                p.move(to:CGPoint(x:offset,y:0))
                p.addLine(to:CGPoint(x:offset+w*0.28,y:0))
                p.addLine(to:CGPoint(x:offset+w*1.48,y:h))
                p.addLine(to:CGPoint(x:offset+w*1.20,y:h))
                p.closeSubpath()
                ctx.fill(p,with:.color(i%2==0 ? .white.opacity(0.11) : .black.opacity(0.07)))
            }
            for i in 0..<5 {
                let x = w*CGFloat(seed(i,2))
                let radius=w*CGFloat(0.13+seed(i,5)*0.22)*CGFloat(1+(reduced ? 0:beatPulse*0.055))
                let travelMargin=w*CGFloat(0.13+seed(i,5)*0.22)*1.06+4
                let life=unit(seed(i,3)+t*(0.012+seed(i,4)*0.012))
                let y=h+travelMargin-CGFloat(life)*(h+2*travelMargin)
                let sides=[4,4,6,4,5][i]
                let p = polygon(CGPoint(x:x,y:y),radius,sides,Double.pi/4+t*0.035+Double(i))
                ctx.fill(p,with:.color(.white.opacity(0.027)))
                ctx.stroke(p,with:.color(.white.opacity(0.09)),lineWidth:3)
            }
            // Faint musical silhouettes, separate from the gameplay tiles.
            for i in 0..<3 {
                let x = w*CGFloat(0.15+seed(i,24)*0.70)
                let margin=w*0.15
                let y = -margin+CGFloat(unit(seed(i,25)+t*0.012))*(h+2*margin)
                let symbol = Text(["◇","♪","☆"][i]).font(.system(size:w*0.13,weight:.light)).foregroundColor(.white.opacity(0.085))
                ctx.draw(symbol,at:CGPoint(x:x,y:y))
            }
            if theme=="Profile Adaptive",previewPreset==nil,let appearance=ThemeStyle.profileGameAppearance {
                if appearance.preset != "Off" && appearance.density>0 && appearance.opacity>0 {
                    var layer=ctx;layer.opacity=appearance.opacity
                    let backdrop=TileBackdrop(clock:t,progress:progress,combo:combo,effect:nil,beatPulse:0,particleSeed:particleSeed,
                        previewPreset:appearance.preset,previewTheme:theme,profileDensity:appearance.density,
                        profileTint:ProfileAppearance.color(appearance.particleColor) ?? ThemeStyle.accent(theme),
                        profileSize:0.55+appearance.size*0.9)
                    backdrop.drawParticles(layer,size:size,time:reduced ? 0:t*appearance.speed*2,theme:theme)
                }
            }else{drawParticles(ctx,size:size,time:reduced ? 0:t,theme:theme)}
            }
            // Short, local colored bloom following a successful touch.
            if GamePreferences.flashes, let fx = effect {
                let age = clock-fx.time
                if age >= 0 && age < 0.55 {
                    let fade = pow(1-age/0.55,2)
                    let center = CGPoint(x:w*(CGFloat(fx.lane)+0.5)/4,y:h*CGFloat(fx.y))
                    let r = w*CGFloat(0.12+age*0.56)
                    let tint=ThemeStyle.hitColor(fx.label)
                    ctx.fill(Path(ellipseIn:CGRect(x:center.x-r,y:center.y-r,width:r*2,height:r*2)),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.35),tint.opacity(fade*0.17),.clear]),center:center,startRadius:0,endRadius:r))
                }
            }
        }.allowsHitTesting(false)
    }
}

struct TouchBoard: UIViewRepresentable {
    let onDown: (Double,Double,ObjectIdentifier,Double)->Void
    let onMove: (ObjectIdentifier,Double,Double)->Void
    let onUp: (ObjectIdentifier)->Void
    let onCancel:(ObjectIdentifier)->Void
    func makeUIView(context:Context)->BoardView {
        let v = BoardView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        v.onDown = onDown; v.onMove = onMove; v.onUp = onUp;v.onCancel=onCancel
        return v
    }
    func updateUIView(_ uiView:BoardView,context:Context) {
        uiView.onDown = onDown; uiView.onMove = onMove; uiView.onUp = onUp;uiView.onCancel=onCancel
    }
    final class BoardView:UIView {
        var onDown: ((Double,Double,ObjectIdentifier,Double)->Void)?
        var onMove: ((ObjectIdentifier,Double,Double)->Void)?
        var onUp: ((ObjectIdentifier)->Void)?
        var onCancel:((ObjectIdentifier)->Void)?
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point = touch.location(in:self)
                let x = Double(point.x/max(1,bounds.width))
                onDown?(x,Double(point.y/max(1,bounds.height)),ObjectIdentifier(touch),touch.timestamp)
            }
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point = touch.location(in:self)
                onMove?(ObjectIdentifier(touch),Double(point.x/max(1,bounds.width)),Double(point.y/max(1,bounds.height)))
            }
        }
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches {
                let point=touch.location(in:self),finger=ObjectIdentifier(touch)
                onMove?(finger,Double(point.x/max(1,bounds.width)),Double(point.y/max(1,bounds.height)))
                onUp?(finger)
            }
        }
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
            for touch in touches { onCancel?(ObjectIdentifier(touch)) }
        }
    }
}

struct SongDocumentPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Accept files with missing or incorrect audio type metadata, too.
        // AVFoundation validates the actual content after selection.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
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
            guard !urls.isEmpty else { parent.onCancel(); return }
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

@main struct MagicTilesApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}



// Native Canvas port of the seven motion studies. Stable layer identities
// allow actual geometry interpolation (not cross-faded particle systems).
private enum MusicMotionRenderer {
    private struct Shape {
        var x:Double; var y:Double; var w:Double; var h:Double
        var diamond:Double=0; var fill:Double=0.7; var stroke:Double=0.8
        var ink:Double=0; var alpha:Double=1; var depth:Double=0
        var tilt:Double=0; var face:Double=0; var card:Int = -1
    }
    private static let pi=Double.pi
    private static func mix(_ a:Double,_ b:Double,_ p:Double)->Double {a+(b-a)*p}
    private static func unit(_ x:Double)->Double {min(1,max(0,x))}
    private static func ease(_ x:Double)->Double {MotionDesignTimeline.ease(x)}
    private static func blend(_ a:Shape,_ b:Shape,_ t:Double)->Shape {
        Shape(x:mix(a.x,b.x,t),y:mix(a.y,b.y,t),w:mix(a.w,b.w,t),h:mix(a.h,b.h,t),
              diamond:mix(a.diamond,b.diamond,t),fill:mix(a.fill,b.fill,t),stroke:mix(a.stroke,b.stroke,t),
              ink:mix(a.ink,b.ink,t),alpha:mix(a.alpha,b.alpha,t),depth:mix(a.depth,b.depth,t),
              tilt:mix(a.tilt,b.tilt,t),face:mix(a.face,b.face,t))
    }
    private static func edge() -> [Shape] {
        var result:[Shape]=[]
        for s in [-1.0,1.0] {
            for r in 0..<5 {
                for j in 0..<4 {
                    let x = -135.0+Double(j)*90
                    let y = s*(390-(Double(r)+0.5)*31.2)
                    result.append(Shape(x:x,y:y,w:90.15,h:31.35,
                        fill:[0.64,0.35,0.08,0.04,0.48][r],
                        stroke:r==2 || r==3 ? 0.65:0.18,
                        ink:r==1 ? 1:Double(j%3),alpha:0.8))
                }
            }
        }
        return result
    }
    private static func layout(_ mode:Int)->[Shape] {
        var a:[Shape]=[]
        func add(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ fill:Double=0.7,_ diamond:Double=0) {
            a.append(Shape(x:x,y:y,w:w,h:h,diamond:diamond,fill:fill,stroke:0.85,ink:Double(a.count%3)))
        }
        if mode==0 {
            for q in 0..<4 {
                let x=cos(Double(q)*pi/2),y=sin(Double(q)*pi/2)
                add(x*74,y*74,48,48,0.9)
                add(x*123-y*34,y*123+x*34,42,26,0.02)
                add(x*58-y*63,y*58+x*63,23,35,0.9)
                add(x*103+y*41,y*103-x*41,15,15)
                add(x*145,y*145,26,48,0)
                add(x*110-y*74,y*110+x*74,12,12,0.1,1)
            }
        } else if mode==1 {
            for s in [-1.0,1.0] {
                for j in 0..<4 {
                    let n=Double(j)
                    add(s*(40+n*28),(n-1.5)*35,30,108-n*19,j%2==0 ? 0.87:0.1)
                    add((n-1.5)*34,s*(83+n*22),48+n*8,16)
                }
                for j in 0..<4 {
                    let n=Double(j);add(s*(22+n*38),s*(28+n*36),12,23,0)
                }
            }
        } else if mode==2 {
            for j in 0..<3 {
                for q in 0..<4 {
                    let n=Double(j),v=pi/4+Double(q)*pi/2,r=46+n*53
                    add(cos(v)*r,sin(v)*r,50-n*11,50-n*11,j==1 ? 0.03:0.85,1)
                    let d=65+n*34
                    add(cos(v+pi/4)*d,sin(v+pi/4)*d,26,26,0,1)
                }
            }
        } else if mode==3 {
            for y in -2...2 {
                for x in -2...2 where x != 0 || y != 0 {
                    let r=abs(x)+abs(y)
                    add(Double(x)*51,Double(y)*54,(x+y+8)%3==0 ? 37:27,
                        (x-y+8)%3==0 ? 43:29,r%3==0 ? 0:0.82)
                }
            }
        } else if mode==4 {
            for q in 0..<4 {
                let x=cos(Double(q)*pi/2),y=sin(Double(q)*pi/2)
                for j in 0..<3 {
                    let n=Double(j)
                    add(x*(50+37*n)-y*(n-1)*32,y*(50+37*n)+x*(n-1)*32,
                        q%2==0 ? 65:12,q%2==0 ? 12:65,j==1 ? 0.04:0.85)
                    add(x*(72+26*n)+y*45,y*(72+26*n)-x*45,q%2==0 ? 49:4,q%2==0 ? 4:49)
                }
            }
        } else if mode==5 {
            for s in [-1.0,1.0] {
                for j in 0..<5 {
                    let n=Double(j)
                    add(s*(38+n*17),(n-2)*62,58-n*5,30+n*3,j%3==1 ? 0.03:0.85,Double(j%2))
                    add(s*(81+n*12),(n-2)*40-18,22,26,0)
                }
                add(s*50,-110,16,30,0.7,1);add(s*50,110,27,17,0.07)
            }
        } else {
            for j in 0..<21 {
                a.append(Shape(x:0,y:0,w:40,h:40,fill:0.95,ink:Double(j%3),face:1,card:j))
            }
            for j in 0..<7 {
                let n=Double(j-3);add(n*34,-n*30,13+Double(j%3)*8,13+Double(j%3)*8,j%3==0 ? 0.65:0,Double(j%2))
            }
        }
        if mode<6 {
            add(0,0,mode==1 ? 98:69,mode==5 ? 84:69,0.015,mode==2 ? 1:0)
            add(0,0,26,26,0.9,mode==2 ? 1:0)
            add(-24,0,5,21);add(24,0,5,21)
        }
        for s in [-1.0,1.0] {
            for j in 0..<6 {
                let side=j%2==0 ? -1.0:1.0
                let l=Double(j/2)
                var x=side*(27+l*21),w=26-l*3,h=w,sh=0.0,fl=0.62
                if mode==1 {x=side*(45-l*12);w=15;h=53-l*6}
                if mode==2 {x=side*(25+l*25);w=34-l*4;h=w;sh=1;fl=0.05}
                if mode==3 {x=side*(38+l*13);w=28;h=26}
                if mode==4 {w=j/2%2==0 ? 6:40;h=j/2%2==0 ? 43:5}
                if mode==5 {x=side*(68-l*18);w=36-l*4;h=20+l*9;sh=Double(j/2%2)}
                add(x,s*(186+l*59),w,h,fl,sh)
                a[a.count-1].alpha=0.65-l*0.1
            }
        }
        // Every layout has exactly forty layers, ordered deterministically
        // by their nearest matching edge module (computed once).
        let initial=edge()
        var available=Array(a.indices)
        return initial.map { source in
            let idx=available.indices.min { i,j in
                func cost(_ k:Int)->Double {
                    let v=a[available[k]]
                    let px=v.card>=0 ? sin(Double(v.card)*2*pi/21)*112:v.x
                    let py=v.card>=0 ? -sin(Double(v.card)*2*pi/21)*128:v.y
                    let dx=source.x-px,dy=source.y-py
                    return dx*dx+dy*dy
                }
                return cost(i)<cost(j)
            }!
            return a[available.remove(at:idx)]
        }
    }
    private static let edges=edge()
    private static let layouts=(0..<7).map { layout($0) }
    private static let profiles:[[Double]]=[[54,105,42],[95,70,30],[120,44,75],[82,82,48],[38,95,85],[125,35,78],[122,88,38]]
    private static func posed(_ base:Shape,index:Int,frame:MotionDesignFrame)->Shape {
        var a=base
        let strength=unit(frame.strength),bass=unit(frame.bass),high=unit(frame.percussion)
        let melody=unit(frame.melody),sustain=unit(frame.sustain)
        let time=frame.motionTime
        let drive=unit(frame.drive)
        let impact=unit(frame.impact)
        let movement=0.60+drive*0.55
        let salt=Double(frame.seed % 10007)*0.001
        let n=Double(index)
        let phase=n*2.399963+salt
        let drift=sin(time*(0.95+Double(index%5)*0.16)+phase)
        let wave=sin(time*2.1+phase*0.71)
        if a.card>=0 {
            // Continuous orbit with music-driven additional turns.
            let f=(Double(a.card)+frame.turn*1.8+time*2.4)/21
            let theta=(f-floor(f))*2*pi-pi
            let front=(1+cos(theta))/2
            let featured=pow(max(0,cos(theta*1.2)),6)
            let fan=0.83+drive*0.13+bass*0.15+impact*0.22+0.07*sin(time*1.7)
            a.x=(112*sin(theta)+24*cos(theta))*fan
            a.y=(-128*sin(theta)+48*cos(theta)-16)*fan
            a.depth=cos(theta)*84+sin(theta)*14
            a.tilt=sin(theta)*0.75
            a.w=(16+featured*50+front*6)*(1+bass*0.12)
            a.h=a.w
            a.fill=0.65+featured*0.3
            a.alpha=(0.23+front*0.72)*ease(min(f-floor(f),1-(f-floor(f)))/0.07)
            a.face=0.45+featured*0.55
            return a
        }
        // Each layer has its own musical envelope, phase and deformation.
        let gain=[bass,high,melody,sustain][index%4]
        // Layer responses remain continuous across cue boundaries: the
        // previous event's envelope decays while the next attack rises.
        let local=ease(unit(strength*(0.6+Double(index%5)*0.1)+gain*0.4))
        // Deterministic pseudo-random phases, never new random values per frame.
        // Independent orbit-free radial and tangential paths continue between attacks.
        let reach=0.87+0.09*drive+0.17*drift*movement+0.26*bass+0.14*gain*local+0.25*impact
        let norm=max(1,hypot(a.x,a.y))
        let bend=13*wave*movement+Double(index%4)*4*local*melody
        let x=a.x,y=a.y
        a.x=x*reach-y/norm*bend+7*drift
        a.y=y*reach+x/norm*bend+9*wave
        let stretch=1+0.23*wave+0.58*sustain+0.25*high*local
        let scale=0.86+drive*0.09+0.19*drift*movement+0.24*gain+0.18*impact
        a.w *= scale*(index%2==0 ? stretch:1/sqrt(stretch))
        a.h *= scale*(index%2==0 ? 1/sqrt(stretch):stretch)
        let morph=0.28*(0.5+0.5*wave)+melody*local*0.45
        a.diamond=mix(a.diamond,1-a.diamond,unit(morph))
        a.fill *= 0.68+0.20*drift+0.12*strength
        a.stroke *= 0.78+0.22*high
        a.alpha *= 0.85+0.15*wave
        return a
    }
    private static func drawShape(_ a:Shape,context:GraphicsContext,size:CGSize,colors:[Color],opacity:Double,line:Double) {
        let scaleX=Double(size.width)/360,scaleY=Double(size.height)/780
        let w=a.w/2,h=a.h/2,m=a.diamond
        func path(_ scale:Double,_ z:Double)->Path {
            let points=[(mix(-w,0,m),-h),(w,mix(-h,0,m)),(mix(w,0,m),h),(-w,mix(h,0,m))]
            var p=Path()
            for (i,v) in points.enumerated() {
                let x=v.0*scale,y=v.1*scale
                let xx=x*cos(a.tilt)+z*sin(a.tilt)
                let zz = -x*sin(a.tilt)+z*cos(a.tilt)
                let f=540/max(160,540-a.depth-zz)
                let q=CGPoint(x:CGFloat((180+(a.x+xx)*f)*scaleX),y:CGFloat((390+(a.y+y)*f)*scaleY))
                if i==0 {p.move(to:q)} else {p.addLine(to:q)}
            }
            p.closeSubpath();return p
        }
        let ink=unit(a.ink/2)*2
        let lower=min(1,Int(ink))
        let fraction=ink-Double(lower)
        let first=UIColor(colors[lower]),second=UIColor(colors[lower+1])
        var r1:CGFloat=0,g1:CGFloat=0,b1:CGFloat=0,a1:CGFloat=0
        var r2:CGFloat=0,g2:CGFloat=0,b2:CGFloat=0,a2:CGFloat=0
        let ok=first.getRed(&r1,green:&g1,blue:&b1,alpha:&a1)
        let ok2=second.getRed(&r2,green:&g2,blue:&b2,alpha:&a2)
        let color:Color
        if ok && ok2 {
            color=Color(red:mix(Double(r1),Double(r2),fraction),
                        green:mix(Double(g1),Double(g2),fraction),
                        blue:mix(Double(b1),Double(b2),fraction))
        }else{color=colors[lower]}
        let alpha=unit(a.alpha*opacity)
        if a.face>0.01 {
            context.fill(path(1,-5*a.face),with:.color(colors[1].opacity(alpha*0.8*a.face)))
        }
        let p=path(1,0)
        context.fill(p,with:.color(color.opacity(unit(alpha*a.fill))))
        context.stroke(p,with:.color(color.opacity(unit(alpha*a.stroke))),lineWidth:CGFloat(line))
        if a.face>0.01 {
            context.fill(path(0.65,0.2),with:.color(colors[1].opacity(alpha*a.face*0.65)))
            context.stroke(path(0.78,0.3),with:.color(colors[2].opacity(alpha*a.face*0.8)),lineWidth:0.7)
            context.fill(path(0.28,0.4),with:.color(colors[2].opacity(alpha*a.face*0.6)))
        }
    }
    static func draw(_ ctx:GraphicsContext,size:CGSize,frame:MotionDesignFrame,density:Double,colors:[Color]) {
        let mode=frame.style
        let previous=frame.previousStyle
        let motion=unit(density)
        let enter=ease(frame.entryAge/0.22)
        let reveal=ease((frame.entryAge-0.22)/0.55)
        let collect=ease(frame.exit*1.5)
        let retract=ease((frame.exit-0.65)/0.35)
        let open=reveal*(1-collect)
        let opacity=motion*frame.visibility*(0.38+0.18*frame.drive+0.10*frame.impact)
        if opacity<0.001{return}
        let morph=ease(frame.phase)
        let profile=zip(profiles[previous],profiles[mode]).map{mix($0.0,$0.1,morph)}
        // Smooth continuous Bezier ribbons, attached to the top/bottom edges.
        let sx=Double(size.width)/360,sy=Double(size.height)/780
        let flowOpacity=opacity*open*(0.48+0.17*frame.drive+0.12*frame.impact)
        if flowOpacity>0.001 {
            for sign in [-1.0,1.0] {
                for side in [-1.0,1.0] {
                    for j in 0..<4 {
                        let gap=(Double(j)-1.5)*(8+frame.bass*4)
                        let linePhase=frame.motionTime*1.35+Double(j)*0.24+sign*0.6
                        let sway=(sin(linePhase)*10+frame.melody*12)*side
                        func point(_ x:Double,_ y:Double)->CGPoint {
                            CGPoint(x:CGFloat((180+x)*sx),y:CGFloat((390+y)*sy))
                        }
                        var path=Path()
                        let start=point(side*(98+gap),sign*390)
                        let end=point(side*(mix(98,profile[2],open)+gap*0.45),sign*mix(390,88,open))
                        path.move(to:start)
                        path.addCurve(to:end,control1:point(side*(profile[0]+gap+sway),sign*mix(390,310,open)),
                                      control2:point(side*(profile[1]+gap-sway),sign*mix(390,180,open)))
                        let tint=colors[j%2]
                        ctx.stroke(path,with:.linearGradient(Gradient(colors:[tint.opacity(0.02),tint.opacity(flowOpacity),tint.opacity(0.02)]),
                            startPoint:start,endPoint:end),style:StrokeStyle(lineWidth:CGFloat((j==0 ? 2.4:0.9)+frame.bass*0.8),lineCap:.round,lineJoin:.round))
                    }
                }
            }
        }
        var shapes:[Shape]=[]
        shapes.reserveCapacity(40)
        for i in edges.indices {
            var edge=edges[i]
            edge.y += (edge.y<0 ? -1:1)*((1-enter)+retract)*170
            edge.h *= 1+0.08*frame.bass
            let p=posed(layouts[previous][i],index:i,frame:frame)
            let q=posed(layouts[mode][i],index:i,frame:frame)
            let delay=Double(i%5)*0.025
            let localMorph=ease((frame.phase-delay)/(1-delay))
            var target=blend(p,q,localMorph)
            let travel=sin(pi*localMorph)
            target.x += Double(i%2==0 ? -1:1)*travel*Double(8+i%4*3)
            target.h *= 1+(0.15+0.15*frame.drive+0.18*frame.impact)*travel
            let stagger=Double(i%5)*0.025
            let u=ease((open-stagger)/(1-stagger))
            var shape=blend(edge,target,u)
            let arc=pow(sin(pi*u),2)
            shape.x += (i%2==0 ? -1:1)*arc*Double(8+i%4*3)
            shape.h *= 1+arc*0.25
            shape.w /= sqrt(1+arc*0.25)
            shapes.append(shape)
        }
        shapes.sort{$0.depth<$1.depth}
        for shape in shapes {
            drawShape(shape,context:ctx,size:size,colors:colors,opacity:opacity,line:0.65+frame.percussion*1.5)
        }
    }
}
