import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

final class Game: NSObject, ObservableObject, AVAudioPlayerDelegate {
    let frameUpdates=GameFrameUpdates()
    private var audioClock=AudioClock()
    private var gameplay=GameplayCore()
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
    var clock:Double {
        get{frameUpdates.clock}
        set{if frameUpdates.clock != newValue{frameUpdates.clock=newValue}}
    }
    var score:Int {
        get{gameplay.score}
        set{objectWillChange.send();gameplay.score=newValue}
    }
    var combo:Int {
        get{gameplay.combo}
        set{objectWillChange.send();gameplay.combo=newValue}
    }
    @Published var best = 0
    @Published var feedback = ""
    @Published var notes: [Note] = []
    var removed:Set<Int> {
        get{gameplay.removed}
        set{objectWillChange.send();gameplay.removed=newValue}
    }
    var successful:Set<Int> {
        get{gameplay.successful}
        set{objectWillChange.send();gameplay.successful=newValue}
    }
    @Published var waitingForStart = false
    var perfectChain:Int {
        get{gameplay.perfectChain}
        set{objectWillChange.send();gameplay.perfectChain=newValue}
    }
    @Published var duration = 0.0
    @Published var hitEffect: HitEffect?
    @Published var pairEffect: HitEffect?
    @Published private(set) var tileEffects: [HitEffect] = []
    @Published private(set) var medalIndex = 0
    @Published private(set) var medalAt = -100.0
    private var lastMedal = 0
    private(set) var goldenMedalHosts: [Int: CFTimeInterval] = [:]
    var holds:[Int:ActiveHold] {
        get{frameUpdates.holds}
        set{frameUpdates.holds=newValue}
    }
    private(set) var releasedHolds:[Int:ReleasedHold] {
        get{frameUpdates.releasedHolds}
        set{frameUpdates.releasedHolds=newValue}
    }
    private(set) var shieldRemaining:Double {
        get{frameUpdates.shieldRemaining}
        set{if frameUpdates.shieldRemaining != newValue{frameUpdates.shieldRemaining=newValue}}
    }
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
    private let haptics = UIImpactFeedbackGenerator(style: .light)
    private var file: URL?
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
        audioClock.beginLap();gameplay.beginLap()
        removed = []; successful = []; holds = [:]; fingers = [:]; suspendedHolds=[:]; releasedHolds = [:]
        hitEffect = nil; pairEffect = nil; tileEffects = []; failedNote = nil; missedTouch = nil
        audioClock.preRoll = true
        clock = -1.3*playbackRate-clockCorrection
        audioClock.startAt = CACurrentMediaTime()+1.3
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
                audioClock.startAt=now+3+1.3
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
    private let chartService=ChartService()
    var canCancelAnalysis:Bool {loading && chartService.current != nil}
    func cancelAnalysis(){chartService.cancel()}
    @Published private(set) var chartReports: [ChartReport] = []
    @Published private(set) var detectedAttacks = 0
    private var pendingImports: [(URL,String)] = []
    private var metadataRefreshing = false
    @Published private(set) var history:[PlayRecord] = Game.decode("MT.history",fallback:[])
    private(set) var playlists:[SongPlaylist] {
        get{songLibrary.playlists}
        set{objectWillChange.send();songLibrary.playlists=newValue}
    }
    @Published private(set) var lastResult:PlayRecord?
    @Published private(set) var cloudStatus="Local progress is always saved."
    @Published private(set) var customActive=false
    var accountOwner:String?
    var accountRecordSink:((PlayRecord,String?)->Void)?
    private var session:PlayRecord? {
        get{gameplay.session}
        set{gameplay.session=newValue}
    }
    var currentMisses:Int {session?.totalMisses ?? lastResult?.totalMisses ?? 0}
    private func registerMiss(_ id:Int?,shielded:Bool=false){
        if gameplay.registerMiss(id,shielded:shielded){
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
    private func updateRecordIdentity(){
        activeRecordKey=customActive ? ChartService.recordKey(notes,engine:chartEngine,mode:difficulty,custom:true) : (chartService.keys[difficulty.rawValue] ?? ChartService.recordKey(notes,engine:chartEngine,mode:difficulty))
        refreshBest()
    }
    var currentFingerprint:String {selectedTrackID.flatMap{songLibrary.track(id:$0)}?.fingerprint ?? ""}
    var originalMap:[Note]{chartService.maps[difficulty.rawValue] ?? []}
    private var mapKey:String {
        currentFingerprint+"|"+difficulty.rawValue+(chartEngine == .phonon ? "|Phonon":"")
    }
    var studioTrack:SavedTrack? {selectedTrackID.flatMap{songLibrary.track(id:$0)}}
    var studioMap:EditableMap {
        if customActive,let saved=customMaps[mapKey] {return saved}
        return EditableMap(engine:chartEngine.rawValue,provenance:.generated(chartEngine),fingerprint:currentFingerprint,mode:difficulty.rawValue,duration:duration,notes:notes)
    }
    func studioMaps(replacing draft:EditableMap)->[EditableMap] {
        Difficulty.allCases.compactMap { mode in
            if mode.rawValue==draft.mode{return draft}
            let key=currentFingerprint+"|"+mode.rawValue+(chartEngine == .phonon ? "|Phonon":"")
            if let map=customMaps[key],ChartReport.inspect(map.normalized(for:mode),duration:duration,mode:mode,analysis:rawChart).valid{return map}
            guard let notes=chartService.maps[mode.rawValue],!notes.isEmpty,ChartReport.inspect(notes,duration:duration,mode:mode,analysis:rawChart).valid else{return nil}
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
            else if let saved=chartService.prepared(currentFingerprint)?.reports.first(where:{$0.mode==difficulty.rawValue}){chartReports[i]=saved}
            else {chartReports[i]=inspectMap(notes)}
        }
        let engineStatus=chartEngine == .phonon ? "Phonon · "+(rawChart.phonon?.mode ?? "Analysis unavailable"):chartEngine.title
        status="\(notes.count) tiles"+(customActive ? " · Custom map":" · "+engineStatus)
    }
    func editorPlayer()->AVAudioPlayer?{guard let file=file else{return nil};return try? AVAudioPlayer(contentsOf:file)}
    func createPlaylist(_ name:String)->UUID {objectWillChange.send();return songLibrary.createPlaylist(name)}
    func removePlaylist(_ id:UUID){objectWillChange.send();songLibrary.removePlaylist(id)}
    func togglePlaylistTrack(_ id:UUID,_ fingerprint:String){objectWillChange.send();songLibrary.togglePlaylistTrack(id,fingerprint)}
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
    private var clockCorrection: Double { audioClock.correction(rate:playbackRate) }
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

    private let songLibrary=SongLibrary()
    private(set) var library:[SavedTrack] {
        get{songLibrary.tracks}
        set{objectWillChange.send();songLibrary.tracks=newValue}
    }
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
    private func persistLibrary(){songLibrary.persist()}
    private static func trackFolder() throws -> URL {try SongLibrary.trackFolder()}
    func audioURL(for trackID:UUID)->URL? {songLibrary.audioURL(for:trackID)}
    static func coverURL(_ track:SavedTrack)->URL? {SongLibrary.coverURL(track)}
    static func customCoverURL(_ track:SavedTrack)->URL? {SongLibrary.customCoverURL(track)}
    static func displayCoverURL(_ track:SavedTrack)->URL? {SongLibrary.displayCoverURL(track)}
    func saveStudioLyrics(_ id:UUID,lyrics:String)->String {
        guard songLibrary.track(id:id) != nil,selectedTrackID==id,!loading,!playing else{return "Song is busy."}
        guard lyrics.utf8.count<=1_000_000 else{return "Lyrics exceed the Vion size limit."}
        objectWillChange.send();songLibrary.setStudioLyrics(id,lyrics:lyrics)
        lyricTicker=LyricTimeline(lyrics);persistLibrary();return ""
    }
    func updateSongInfo(_ id:UUID,title:String,artist:String,cover:Data?,restoreCover:Bool,lyrics:String?=nil)->String {
        objectWillChange.send()
        let result=songLibrary.updateSongInfo(id,title:title,artist:artist,cover:cover,restoreCover:restoreCover,lyrics:lyrics)
        if result.isEmpty,selectedTrackID==id,let track=songLibrary.track(id:id){
            self.title=track.displayTitle;self.lyricTicker=LyricTimeline(track.displayLyrics);refreshAdaptiveCover(track)
        }
        if result.isEmpty{persistLibrary()}
        return result
    }
    func deleteSong(_ track:SavedTrack)->String {
        guard !loading,!playing,library.contains(where:{$0.id==track.id}) else{return "Song is busy. Try again."}
        do {
            let audio=try Self.trackFolder().appendingPathComponent(track.filename)
            if selectedTrackID==track.id {
                player?.stop();player=nil;file=nil;selectedTrackID=nil;ThemeStyle.adaptivePalette=nil;lyricTicker=nil;notes=[];chartService.maps=[:];chartReports=[];detectedBPM=nil;detectedAttacks=0;duration=0;best=0;customActive=false;title="Choose your song";status="MP3, WAV, M4A"
            }
            try SongLibrary.removeFiles(track,audio:audio)
            chartService.evict(track.fingerprint)
            objectWillChange.send();songLibrary.removeFromPlaylists(track.fingerprint)
            customMaps=customMaps.filter{!$0.key.hasPrefix(track.fingerprint+"|")};persist(customMaps,"MT.customMaps")
            library.removeAll{$0.id==track.id};persistLibrary();return ""
        }catch{return error.localizedDescription}
    }
    func toggleFavorite(_ track: SavedTrack) {
        objectWillChange.send();songLibrary.toggleFavorite(track.id)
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
        chartService.clearCache()
        guard selectedTrackID != nil,duration>0,!rawChart.events.isEmpty else{return}
        // Rebuild all difficulties from the already decoded analysis.
        // Custom maps remain user-owned and take precedence as before.
        let (maps,reports)=ChartService.rebuildMaps(rawChart,duration:duration,engine:engine)
        chartService.keys=Dictionary(uniqueKeysWithValues:Difficulty.allCases.map{($0.rawValue,ChartService.recordKey(maps[$0.rawValue] ?? [],engine:engine,mode:$0))})
        chartService.maps=maps;chartReports=reports
        let fingerprint=currentFingerprint
        chartService.store(.init(analysis:rawChart,maps:maps,reports:reports,keys:chartService.keys),for:fingerprint)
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
        chartService.finish()
        pendingTrack=nil;pendingTitle=nil;pendingArtist=nil;pendingCover=nil;pendingPalette=nil;analysisEngine=nil
        // Keep the loading slot alive across queued imports; do not flash Play.
        if !pendingImports.isEmpty { nextImport() }else{loading=false}
    }
    private func prepare(_ url: URL, existing: SavedTrack?, importedTitle: String? = nil, engineOverride:ChartEngine?=nil) {
        if playing{stop()}else{finished=false;player?.stop()}
        let previousDifficulty=difficulty
        let engine=engineOverride ?? chartEngine
        let request=chartService.begin()
        loading = true
        status = "Analyzing rhythm and frequencies…"
        analysisProgress = 0
        pendingTrack=existing;pendingTitle=existing?.displayTitle ?? importedTitle
        pendingArtist=existing?.artist;pendingCover=nil;pendingPalette=nil;analysisEngine=engine
        let cached=engine==chartEngine ? existing.flatMap{chartService.prepared($0.fingerprint)}:nil
        let token=request.token
        let librarySnapshot=library
        let legacyProgress:(Double)->Void = {value in
            DispatchQueue.main.async {
                guard self.chartService.isCurrent(request),value.isFinite,value*0.86>=self.analysisProgress else{return}
                self.analysisProgress=max(self.analysisProgress,min(0.86,value*0.86))
                self.status=value<0.25 ? "Reading audio…" : value<0.84 ? "Analyzing musical attacks…" : "Mapping tempo and sustained notes…"
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let tempCover=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
            var newlyCopied:URL?
            do {
                try token.check()
                // Read artwork and metadata before the expensive analysis; reuse them at commit.
                var metadata=existing?.metadata ?? TrackMetadata.read(url,cover:tempCover)
                let previewURL=existing.flatMap{Self.displayCoverURL($0)} ?? tempCover
                let previewPalette=ThemeStyle.coverPalette(previewURL)
                let previewImage=CoverCache.shared.image(previewURL)
                let previewTitle=existing?.displayTitle ?? metadata.title ?? importedTitle
                let previewArtist=existing?.artist ?? metadata.artist
                DispatchQueue.main.async {
                    guard self.chartService.isCurrent(request) else{return}
                    self.pendingTitle=previewTitle;self.pendingArtist=previewArtist
                    self.pendingCover=previewImage;self.pendingPalette=previewPalette
                }
                let fingerprint = try existing?.fingerprint ?? SongLibrary.fingerprint(url,token:token)
                try token.check()
                // Resolve the target against the immutable library snapshot. The
                // main-thread commit rechecks identity before publishing anything.
                let snapshotDuplicate=librarySnapshot.first(where:{$0.fingerprint==fingerprint})
                let id=existing?.id ?? snapshotDuplicate?.id ?? UUID()
                let filename=existing?.filename ?? snapshotDuplicate?.filename ?? (id.uuidString+(url.pathExtension.isEmpty ? "":"."+url.pathExtension))
                let dst=try Self.trackFolder().appendingPathComponent(filename)
                if existing == nil,!FileManager.default.fileExists(atPath:dst.path){
                    // A private staging path ensures failed copies never leave a
                    // partially written file at the library's destination.
                    let staged=dst.deletingLastPathComponent().appendingPathComponent(".import-"+UUID().uuidString)
                    defer{try? FileManager.default.removeItem(at:staged)}
                    try FileManager.default.copyItem(at:url,to:staged)
                    try token.check()
                    try FileManager.default.moveItem(at:staged,to:dst)
                    newlyCopied=dst
                }
                let preparedPlayer=try AVAudioPlayer(contentsOf:dst)
                let measuredDuration=preparedPlayer.duration
                var validatedCharts:[String:[Note]]=[:]
                let chart:MusicAnalysis
                if let cached {chart=cached.analysis}
                else{
                    #if canImport(CPhonon)
                    if engine == .phonon {
                        chart=try PhononV3.prepare(url,fingerprint:fingerprint,token:token,chartDuration:measuredDuration,
                                                  onValidatedCharts:{validatedCharts=$0}){stage,value in
                            DispatchQueue.main.async {
                                guard self.chartService.isCurrent(request),value.isFinite else{return}
                                self.analysisProgress=max(self.analysisProgress,min(0.85,value*0.85))
                                if self.analysisProgress<=0.85{self.status=stage.rawValue}
                            }
                        }
                    }else{
                        chart=try ChartService.cachedAnalysis(url,fingerprint:fingerprint,token:token,progress:legacyProgress)
                    }
                    #else
                    chart=try ChartService.cachedAnalysis(url,fingerprint:fingerprint,token:token,progress:legacyProgress)
                    #endif
                }
                try token.check()
                let envelope:ColorLoudnessEnvelope
                do{envelope=try ChartService.colorEnvelope(url,fingerprint:fingerprint,token:token)}
                catch is CancellationError{throw CancellationError()}
                catch{envelope=ColorLoudnessEnvelope(levels:[])}
                let colorScore=BeatReactiveColorScores(analysis:chart,envelope:envelope,phonon:engine == .phonon)
                let (maps,reports)=try ChartService.prepareMaps(chart:chart,cached:cached,engine:engine,
                    fingerprint:fingerprint,duration:measuredDuration,validatedCharts:validatedCharts,token:token,
                    onStage:{stage in DispatchQueue.main.async{if self.chartService.isCurrent(request){self.status=stage}}},
                    onProgress:{index,mode in DispatchQueue.main.async{
                        guard self.chartService.isCurrent(request) else{return}
                        self.analysisProgress=max(self.analysisProgress,min(0.99,0.86+Double(index+1)*0.025))
                        if engine != .phonon {self.status="Checking \(mode.rawValue) chart…"}
                    }})
                preparedPlayer.enableRate=true;preparedPlayer.rate=1
                if existing != nil{preparedPlayer.prepareToPlay()}
                if metadata.lyrics==nil{metadata.lyrics=TrackMetadata.readLyrics(url)}
                let keys=cached?.keys ?? Dictionary(uniqueKeysWithValues:Difficulty.allCases.map{($0.rawValue,ChartService.recordKey(maps[$0.rawValue] ?? [],engine:engine,mode:$0,phononRevision:chart.phonon?.mode == "Neural separation 3.0" ? 3:2))})
                let artworkTrack=existing ?? librarySnapshot.first(where:{$0.fingerprint==fingerprint})
                let coverURL=artworkTrack.flatMap{Self.displayCoverURL($0)} ?? tempCover
                let coverPalette=ThemeStyle.coverPalette(coverURL)
                _ = CoverCache.shared.image(coverURL)
                let preparedLyrics=LyricTimeline(artworkTrack?.userLyrics ?? metadata.lyrics ?? "")
                let preparedMotion=MotionDesignTimeline(chart)
                let coverBytes=metadata.artwork ? (try? Data(contentsOf:tempCover)):nil
                let copiedAudio=newlyCopied
                try token.check()
                DispatchQueue.main.async {
                    var committed=false
                    defer {
                        let rollback=committed ? nil:copiedAudio
                        DispatchQueue.global(qos:.utility).async {
                            try? FileManager.default.removeItem(at:tempCover)
                            if existing == nil{try? FileManager.default.removeItem(at:url)}
                            if let rollback{try? FileManager.default.removeItem(at:rollback)}
                            DispatchQueue.main.async {
                                guard self.chartService.isCurrent(request) else{return}
                                self.finishLoading()
                            }
                        }
                    }
                    guard self.chartService.isCurrent(request) else{return}
                    do {
                        try token.check()
                        let duplicate = self.songLibrary.duplicate(fingerprint:fingerprint)
                        guard duplicate?.id==snapshotDuplicate?.id,
                              existing == nil || self.library.contains(where:{$0.id==id && $0.filename==filename}) else{
                            throw NSError(domain:"MagicTiles.Audio",code:2,userInfo:[NSLocalizedDescriptionKey:"Library changed during analysis. Select the track again."])
                        }
                        let p=preparedPlayer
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
                            if info.artwork, let cover=Self.coverURL(track), let bytes=coverBytes {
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
                            self.chartService.clearCache()
                        }
                        self.chartService.store(.init(analysis:chart,maps:maps,reports:reports,keys:keys),for:fingerprint)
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
                        self.motionTimeline=preparedMotion
                        self.colorTimeline=colorScore
                        self.chartService.maps=maps;self.chartService.keys=keys;self.chartReports=reports; self.detectedAttacks=chart.events.count
                        self.detectedBPM = chart.bpm
                        self.difficulty = mode
                        self.title = track.displayTitle
                        self.status = "\(track.timeLabel) · \(notes.count) tiles"
                        self.applyCustomMap()
                        if existing==nil{self.syncProgress()}
                        committed=true
                        self.analysisProgress=1
                    } catch {
                        self.status = error is CancellationError ? "Analysis cancelled.": "Audio import failed: " + error.localizedDescription
                    }
                }
            } catch {
                if let copied=newlyCopied{try? FileManager.default.removeItem(at:copied)}
                try? FileManager.default.removeItem(at:tempCover)
                if existing == nil { try? FileManager.default.removeItem(at:url) }
                DispatchQueue.main.async {
                    guard self.chartService.isCurrent(request) else{return}
                    self.status = error is CancellationError ? "Analysis cancelled.":error.localizedDescription; self.finishLoading()
                }
            }
        }
    }

    // Existing public entry point remains available to other callers.
    static func analyze(_ url:URL,token:PhononCancellation?=nil,progress:@escaping (Double)->Void)throws->MusicAnalysis {
        try ChartService.analyze(url,token:token,progress:progress)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.player === player, self.playing, !self.failed, !self.audioClock.preRoll, !self.audioClock.reachedEnd else { return }
            if flag {
                // AVAudioPlayer delegate signals the actual end of the original file.
                self.audioClock.audioEndHost = CACurrentMediaTime()
                if self.clockCorrection<=0 { self.completeAudioEnd() }
            } else {
                if self.multiplayerMode != nil { self.multiplayerAudioInterrupted=true;return }
                self.audioClock.pauseAt=CACurrentMediaTime();self.suspendHolds();self.paused = true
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
        return chartService.prepared(track.fingerprint)?.maps[mode.rawValue]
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
            guard let analysis=try? ChartService.cachedAnalysis(audioURL,fingerprint:fingerprint,progress:{_ in}) else{return}
            let timeline=MotionDesignTimeline(analysis)
            let envelope=(try? ChartService.colorEnvelope(audioURL,fingerprint:fingerprint)) ?? ColorLoudnessEnvelope(levels:[])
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
        objectWillChange.send();gameplay.resetScore();best=0
        lap=0;lastMedal=0;medalIndex=0;shieldRemaining=0;goldenMedalHosts.removeAll()
        audioClock.runOffsetMS=AudioTiming.offset(for:AudioTiming.routeKey)
        applyRate(1);resetLap()
        audioClock.startAt=start;clock=min(0,CACurrentMediaTime()-start)-clockCorrection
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
        objectWillChange.send();gameplay.applyContinuePenalty()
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
        guard !audioClock.reachedEnd else { return }
        audioClock.reachedEnd=true; audioClock.audioEndHost=nil; clock=duration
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
        audioClock.runOffsetMS=AudioTiming.offset(for:AudioTiming.routeKey)
        player?.stop()
        lap = 0; clearedStars = false; shieldRemaining = 0; lastMedal = 0; medalIndex = 0; medalAt = -100; goldenMedalHosts.removeAll()
        applyRate(1)
        resetLap()
        haptics.prepare()
        removed = []; successful = []; objectWillChange.send();gameplay.resetScore(); feedback = ""; clock = -1.3-clockCorrection
        audioClock.reachedEnd = false; gameplay.nextMissIndex = 0; hitEffect = nil; pairEffect = nil
        holds = [:]; fingers = [:]; suspendedHolds=[:]; failed = false; failedNote = nil
        audioClock.preRoll = true; waitingForStart = true
        finished = false; paused = false; playing = true
        player?.volume=Float(GamePreferences.volume)
        beginSession()
    }
    func beginRound() {
        guard waitingForStart else { return }
        waitingForStart = false; audioClock.startAt = CACurrentMediaTime() + 1.3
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
            if playing && !audioClock.preRoll { multiplayerAudioInterrupted=true }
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
            audioClock.pauseAt=CACurrentMediaTime();player?.pause();paused=true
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
            if audioClock.preRoll {
                let elapsed=audioClock.shiftPreroll(at:CACurrentMediaTime())
                if let deadline=stageDeadline{stageDeadline=deadline+elapsed}
            }
            else if audioClock.audioEndHost != nil { audioClock.shiftEnd(at:CACurrentMediaTime()) }
            else {
                try? AVAudioSession.sharedInstance().setActive(true)
                guard player?.play() == true else { feedback = "Tap to resume audio"; return }
                audioClock.resetSmoothing(audio: player?.currentTime ?? clock, host: CACurrentMediaTime())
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
        if let previous=sessionHost, !audioClock.preRoll {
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
        let wasPreRoll = audioClock.preRoll
        if audioClock.preRoll {
            let raw = audioClock.preroll(at:frameHost,rate:playbackRate)
            clock = raw-clockCorrection
            if raw >= 0 {
                let position=multiplayerMode == nil ? 0:audioClock.position(at:frameHost)
                if multiplayerMode != nil && position>=duration { completeAudioEnd();return }
                p.currentTime = position
                audioClock.preRoll = false
                clock = position-clockCorrection
                p.rate = Float(playbackRate)
                if !p.play() {
                    if multiplayerMode != nil { multiplayerAudioInterrupted=true;return }
                    audioClock.pauseAt=frameHost;suspendHolds();paused=true
                    feedback="Tap to resume audio"
                    return
                }
                audioClock.resetSmoothing(audio:position,host:CACurrentMediaTime())
            }
        } else {
            if audioClock.reachedEnd { return }
            if multiplayerMode != nil && (multiplayerAudioInterrupted || !p.isPlaying) && audioClock.audioEndHost==nil {
                let position=audioClock.position(at:frameHost)
                if position>=duration { completeAudioEnd();return }
                try? AVAudioSession.sharedInstance().setActive(true)
                p.currentTime=position
                guard p.play() else { return }
                multiplayerAudioInterrupted=false
                audioClock.resetSmoothing(audio:position,host:frameHost)
            }
            // isPlaying can also be false after an interruption. Only the
            // successful completion delegate ends the song.
            if let end=audioClock.audioEndHost {
                clock=audioClock.tail(from:clock,duration:duration,host:frameHost,end:end,rate:playbackRate)
                if clock>=duration { completeAudioEnd(); return }
            } else if !p.isPlaying {
                if clock < duration - 0.3 {
                    audioClock.pauseAt=frameHost;suspendHolds();paused = true
                    feedback = "Tap to resume audio"
                }
                return
            } else {
            let host = CACurrentMediaTime()
            clock = audioClock.sampled(audio:p.currentTime,host:host,rate:playbackRate,duration:duration)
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
        let activeHolds=holds
        while let note=gameplay.nextExpired(in:notes,at:clock,isHeld:{activeHolds[$0] != nil}) {
            if protectedThisFrame || multiplayerContinuePending { skipNote(note.id); gameplay.nextMissIndex += 1; continue }
            fail(note.id); return
        }
    }

    private func skipNote(_ id: Int) {
        if !successful.contains(id){registerMiss(id,shielded:true)}
        objectWillChange.send();gameplay.markResolved(id)
        holds.removeValue(forKey:id);suspendedHolds.removeValue(forKey:id)
        fingers = fingers.filter { $0.value != id }
    }

    func revive() {
        guard playing, failed, let p = player else { return }
        // Continue resets points, not cumulative run statistics.
        objectWillChange.send();gameplay.resetScore()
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
        if audioClock.reachedEnd {
            for note in notes where !successful.contains(note.id) { skipNote(note.id) }
            saveSession(finalize:false)
            advanceLap()
            return
        }
        saveSession(finalize:false)
        if audioClock.preRoll {
            audioClock.reanchorPreroll(at:shieldLastHost,clock:clock,rate:playbackRate)
        } else if audioClock.audioEndHost != nil {
            audioClock.reanchorTail(at:shieldLastHost,clock:clock,duration:duration,rate:playbackRate)
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            p.rate = Float(playbackRate)
            audioClock.resetSmoothing(audio:p.currentTime,host:shieldLastHost)
            clock = p.currentTime-clockCorrection
            if !p.play() {audioClock.pauseAt=CACurrentMediaTime();suspendHolds();paused=true;feedback="Tap to resume audio"}
        }
    }

    func fail(_ id: Int?, touch: CGPoint? = nil) {
        guard playing, !failed else { return }
        lastXPInputHost = -.infinity
        if let mode=multiplayerMode {
            guard !multiplayerContinuePending else { return }
            objectWillChange.send();gameplay.resetCombo();feedback="MISS"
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
        objectWillChange.send();gameplay.resetCombo(); feedback = "MISS"
        registerMiss(id)
        // If a simultaneous pair or several already-expired notes were
        // missed together, count them now, not only after Continue.
        for note in notes where !successful.contains(note.id) && holds[note.id]==nil && (audioClock.reachedEnd || TileRules.expired(note,at:clock)){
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
        lastXPInputHost=CACurrentMediaTime()
        objectWillChange.send()
        let quality=gameplay.award(id:note.id,points:points,rating:rating,timingMS:timingMS)
        feedback = quality >= 3 ? "PERFECT" : quality == 2 ? "GREAT" : "COOL"
        let fx = HitEffect(lane:note.lane,noteTime:note.time,time:clock,perfect:quality >= 3,y:y,label:feedback,points:points,x:x,rate:playbackRate,timingMS:timingMS,floatingNote:note.hold>0 || note.isSlide ? note:nil)
        hitEffect = fx
        tileEffects.append(fx)
        if tileEffects.count > 24 { tileEffects.removeFirst(tileEffects.count-24) }
        if GamePreferences.vibration>0 {haptics.impactOccurred(intensity:CGFloat(GamePreferences.vibration));haptics.prepare()}
    }

    func hit(_ touchX: Double, at touchY: Double, finger: ObjectIdentifier, timestamp: Double) {
        guard playing, !paused, !failed, !waitingForStart,!multiplayerContinuePending,stageRemaining<=0,
              multiplayerMode==nil || !audioClock.preRoll else { return }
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
            objectWillChange.send();gameplay.partialHold(id:id,bonus:bonus)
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
