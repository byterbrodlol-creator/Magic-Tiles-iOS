import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

enum ExternalAudioImportError: Error { case invalidAudio }

final class Game: NSObject, ObservableObject {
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
    private var countdowns = RoundCountdowns()
    private func clearStageTransition(){countdowns.clearStage();stageRemaining=0}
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
    private var holdTracking = HoldTracking()
    var displayHolds: [Int: ActiveHold] { holdTracking.display(holds) }
    private func suspendHolds() {
        holdTracking.suspend(holds, at: clock)
        holds = [:]
    }
    private lazy var playback: GamePlayback = {
        let playback = GamePlayback()
        playback.didFinish = { [weak self] success in self?.audioDidFinish(successfully: success) }
        return playback
    }()
    private var player: AVAudioPlayer? {
        get { playback.player }
        set { playback.player = newValue }
    }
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
        removed = []; successful = []; holds = [:]; holdTracking = HoldTracking(); releasedHolds = [:]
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
                countdowns.beginStage(at:now);stageRemaining=3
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
        let pulses = HoldTracking.updateSlide(note, &hold, at: clock)
        for _ in 0..<pulses {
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
    let cloudPreparation = CloudGamePreparation()
    var canCancelAnalysis:Bool {loading && (chartService.current != nil || cloudPreparation.running)}
    func cancelAnalysis(){
        if cloudPreparation.running { cloudPreparation.cancel() } else { chartService.cancel() }
    }
    func playOrRetry(){
        if let id = cloudPreparation.retry, let song = songLibrary.track(id:id) { select(song) }
        else { start() }
    }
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
    @Published var accountOwner:String?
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
    private var customMaps = CustomMapStore()
    var cloudMaps: [String:EditableMap] { customMaps.maps }
    @MainActor func applyCloudRestore(_ plan: CloudRestorePlan) {
        let snapshot = plan.state
        let fingerprint = currentFingerprint
        if (plan.replace && plan.folders.contains(.library)) ||
            (selectedTrackID != nil && !snapshot.tracks.contains(where: { $0.id == selectedTrackID && $0.fingerprint == fingerprint })) {
            player?.stop();player=nil;file=nil;cloudPreparation.committed(nil);cloudPreparation.clearRetry()
            selectedTrackID=nil;ThemeStyle.adaptivePalette=nil;lyricTicker=nil;notes=[];chartService.maps=[:]
            chartReports=[];detectedBPM=nil;detectedAttacks=0;duration=0;best=0;customActive=false
            title="Choose your song";status="Cloud restored"
        }
        chartService.clearCache()
        library=snapshot.tracks;playlists=snapshot.playlists
        songLibrary.persist();songLibrary.persistPlaylists()
        if var maps=snapshot.maps, plan.folders.contains(.maps) || (plan.replace && plan.folders.contains(.library)) {
            if !plan.replace && !customMaps.maps.isEmpty {
                let live = Set(snapshot.tracks.map(\.fingerprint))
                for (key,map) in customMaps.maps where !live.contains(map.fingerprint) { maps[key] = map }
            }
            customMaps=CustomMapStore(maps:maps)
            DispatchQueue.global(qos:.utility).async { [maps] in LocalProgressStore.write(maps,key:"MT.customMaps") }
        }
        if plan.folders.contains(.stats), let records=snapshot.history {
            history=records
            DispatchQueue.global(qos:.utility).async { LocalProgressStore.write(records,key:"MT.history") }
        }
    }
    private let cloudSync=ProgressCloudSync()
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
    var studioTrack:SavedTrack? {selectedTrackID.flatMap{songLibrary.track(id:$0)}}
    var studioMap:EditableMap {
        if customActive,let saved=customMaps.map(fingerprint:currentFingerprint,mode:difficulty,engine:chartEngine) {return saved}
        return EditableMap(engine:chartEngine.rawValue,provenance:.generated(chartEngine),fingerprint:currentFingerprint,mode:difficulty.rawValue,duration:duration,notes:notes)
    }
    func studioMaps(replacing draft:EditableMap)->[EditableMap] {
        Difficulty.allCases.compactMap { mode in
            if mode.rawValue==draft.mode{return draft}
            if let map=customMaps.map(fingerprint:currentFingerprint,mode:mode,engine:chartEngine),ChartReport.inspect(map.normalized(for:mode),duration:duration,mode:mode,analysis:rawChart).valid{return map}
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
        customMaps.save(map,for:chartEngine);applyCustomMap()
        NotificationCenter.default.post(name:SongLibrary.changed,object:nil)
        return "Saved"
    }
    func resetCustomMap(){
        customMaps.remove(fingerprint:currentFingerprint,mode:difficulty,engine:chartEngine)
        applyCustomMap()
        NotificationCenter.default.post(name:SongLibrary.changed,object:nil)
    }
    private func applyCustomMap(){
        let base=originalMap
        let candidate=customMaps.map(fingerprint:currentFingerprint,mode:difficulty,engine:chartEngine)?.normalized(for:difficulty)
        let report=candidate.map(inspectMap)
        let chosen=report?.valid == true ? candidate:nil
        customActive=chosen != nil;notes=chosen ?? base
        updateRecordIdentity()
        if let i=chartReports.firstIndex(where:{$0.mode==difficulty.rawValue}) {
            if let report, report.valid {chartReports[i]=report}
            else if let saved=chartService.prepared(currentFingerprint)?.reports.first(where:{$0.mode==difficulty.rawValue}){chartReports[i]=saved}
            else {chartReports[i]=inspectMap(notes)}
        }
        let engineStatus=chartEngine == .phonon ? "Phonon · "+(rawChart.phonon?.mode ?? "Analysis unavailable"):chartEngine.title
        status="\(notes.count) tiles"+(customActive ? " · Custom map":" · "+engineStatus)
    }
    func editorPlayer()->AVAudioPlayer?{guard let file=file else{return nil};return try? AVAudioPlayer(contentsOf:file)}
    func createPlaylist(_ name:String)->UUID {objectWillChange.send();return songLibrary.createPlaylist(name)}
    func upsertAlbumPlaylist(_ albumID: Int64, name: String, orderedFingerprints: [String]) {
        let revision = songLibrary.revision
        songLibrary.upsertAlbumPlaylist(albumID, name:name, orderedFingerprints:orderedFingerprints)
        if songLibrary.revision != revision { objectWillChange.send() }
    }
    @discardableResult
    func upsertTelegramCollection(_ sourceKey: String, name: String, orderedFingerprints: [String],
                                  albumCover: Data?) -> UUID? {
        let revision = songLibrary.revision
        guard let list = songLibrary.upsertTelegramCollection(sourceKey, name: name,
                                                              orderedFingerprints: orderedFingerprints) else { return nil }
        if songLibrary.revision != revision { objectWillChange.send() }
        // A playlist always renders from its current membership. Only albums
        // own a separate image, even if the bot sends a playlist thumbnail.
        if list.usesAlbumCover, let albumCover, let url = SongLibrary.playlistCoverURL(list.id),
           (try? albumCover.write(to: url, options: .atomic)) != nil {
            CoverCache.shared.invalidate(url)
        }
        return list.id
    }
    func renamePlaylist(_ id:UUID, name:String) {
        guard let i = songLibrary.playlists.firstIndex(where: { $0.id == id }) else { return }
        objectWillChange.send()
        songLibrary.playlists[i].name = name
        songLibrary.persistPlaylists()
    }
    func removePlaylist(_ id:UUID){objectWillChange.send();songLibrary.removePlaylist(id)}
    func togglePlaylistTrack(_ id:UUID,_ fingerprint:String){objectWillChange.send();songLibrary.togglePlaylistTrack(id,fingerprint)}
    func addPlaylistTracks(_ id: UUID, _ fingerprints: [String]) {
        objectWillChange.send()
        songLibrary.addTracks(fingerprints, to: id)
    }
    private func beginSession(){
        let record=SessionProgress.begin(title:title,fingerprint:currentFingerprint,mode:difficulty.rawValue,custom:customActive,accountID:accountOwner,engine:chartEngine.rawValue,chartKey:activeRecordKey)
        lastXPInputHost = -.infinity
        runRecordKey=activeRecordKey
        session=record
        recordThreshold=best;newRecordOnFailure=false
        sessionHost=nil;lastResult=nil
    }
    private func saveSession(finalize:Bool=true){
        guard let current=session else{return}
        let record=SessionProgress.snapshot(current,score:score,lap:lap,medalProgress:medalProgress,now:Date())
        lastResult=record;session=finalize ? nil:record;sessionHost=nil
        if record.meaningful {
            history.removeAll{$0.id==record.id}
            history.insert(record,at:0)
            persist(history,"MT.history");syncProgress()
            accountRecordSink?(record,record.accountID)
        }
    }
    func syncProgress(){
        cloudSync.sync(tracks:library,history:history,apply:{local in
            var rows = library
            for i in rows.indices {
                if let value = local.tracks[rows[i].fingerprint] {
                    rows[i].best=value.best;rows[i].completions=value.completions
                    rows[i].modeBests=value.records;rows[i].modeCompletions=value.clears;rows[i].deviceClears=value.deviceClears
                    rows[i].lastPlayed=value.lastPlayed
                }
            }
            library = rows
            history=local.history
            persist(history,"MT.history");persist(local,"MT.cloudBackup");persistLibrary()
            refreshBest()
        },status:{cloudStatus=$0})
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

    private(set) var songLibrary=SongLibrary()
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
    func audioURL(for trackID:UUID)->URL? {
        if let ref = songLibrary.track(id:trackID)?.cloud {
            guard let url = CloudAudioCache.fullURL(ref), FileManager.default.fileExists(atPath:url.path) else { return nil }
            return url
        }
        return songLibrary.audioURL(for:trackID)
    }
    static func coverURL(_ track:SavedTrack)->URL? {SongLibrary.coverURL(track)}
    static func customCoverURL(_ track:SavedTrack)->URL? {SongLibrary.customCoverURL(track)}
    static func displayCoverURL(_ track:SavedTrack)->URL? {SongLibrary.displayCoverURL(track)}
    func saveStudioLyrics(_ id:UUID,lyrics:String)->String {
        guard songLibrary.track(id:id) != nil,selectedTrackID==id,!loading,!playing else{return "Song is busy."}
        guard lyrics.utf8.count<=1_000_000 else{return "Lyrics exceed the Vion size limit."}
        objectWillChange.send();songLibrary.setStudioLyrics(id,lyrics:lyrics)
        lyricTicker=LyricTimeline(lyrics);persistLibrary();return ""
    }
    private var playerLyricsLedger = PlayerLyricsLookupLedger()

    @MainActor func fetchAutomaticPlayerLyrics(for key: PlayerLyricsLookupKey) async {
        guard let requested = songLibrary.track(id: key.trackID), PlayerLyricsLookupKey(requested) == key,
              requested.userLyrics == nil, requested.vionLyricsEdited != true,
              !TimedLyrics.hasWords(requested.displayLyrics), playerLyricsLedger.begin(key) else { return }
        let original = requested.displayLyrics
        var retry: TimeInterval?
        defer { playerLyricsLedger.finish(key, delay: retry) }
        do {
            // Don't make requests for tracks glanced at while scrubbing through the queue.
            try await Task.sleep(nanoseconds: 650_000_000)
            let query = TrackLookup.Query(title: key.title, artist: key.artist, album: key.album, duration: key.duration)
            let result = try await TrackLookup.automaticPlayerLyrics(query,
                allowPlain: original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            try Task.checkCancellation()
            retry = 86_400
            guard let result, songLibrary.applyPlayerLyrics(result, to: key, expected: original,
                  willMutate: { objectWillChange.send() }) else { return }
            if selectedTrackID == key.trackID, !playing, let track = songLibrary.track(id: key.trackID) {
                lyricTicker = LyricTimeline(track.displayLyrics)
            }
            persistLibrary()
        } catch {
            if !Task.isCancelled { retry = 120 }
        }
    }
    func updateSongInfo(_ id:UUID,title:String,artist:String,cover:Data?,restoreCover:Bool,lyrics:String?=nil,motion:URL?=nil)->String {
        objectWillChange.send()
        let result=songLibrary.updateSongInfo(id,title:title,artist:artist,cover:cover,restoreCover:restoreCover,lyrics:lyrics,motion:motion)
        if result.isEmpty,selectedTrackID==id,let track=songLibrary.track(id:id){
            self.title=track.displayTitle;self.lyricTicker=LyricTimeline(track.displayLyrics);refreshAdaptiveCover(track)
        }
        if result.isEmpty{persistLibrary()}
        return result
    }
    @MainActor func deleteSong(_ track:SavedTrack)->String {
        deleteSongs([track.id])
    }
    @MainActor func deleteSongs(_ ids: Set<UUID>) -> String {
        guard !loading, !playing, !ids.isEmpty else { return "Song is busy. Try again." }
        let folder: URL
        do { folder = try Self.trackFolder() } catch { return error.localizedDescription }
        let retainedFiles = Set(library.lazy.filter { !ids.contains($0.id) }.map { $0.filename.lowercased() })
        var removed = Set<UUID>()
        var hidden: [CloudTrack] = []
        var failure = ""
        for track in library where ids.contains(track.id) {
            do {
                let audio = folder.appendingPathComponent(track.filename)
                guard !track.filename.isEmpty, track.filename == audio.lastPathComponent,
                      track.filename != ".", track.filename != ".." else { throw CocoaError(.fileReadInvalidFileName) }
                let keepAudio = retainedFiles.contains(track.filename.lowercased())
                try SongLibrary.removeFiles(track, audio: keepAudio ? nil : audio, cleanAnalysis: false)
                removed.insert(track.id)
                if let remote = track.cloud { hidden.append(remote) }
            } catch {
                if failure.isEmpty { failure = track.displayTitle + " · " + error.localizedDescription }
            }
        }
        guard !removed.isEmpty else { return failure.isEmpty ? "Song is busy. Try again." : failure }
        if let selectedTrackID, removed.contains(selectedTrackID) {
            player?.stop(); player = nil; file = nil; self.selectedTrackID = nil
            ThemeStyle.adaptivePalette = nil; lyricTicker = nil; notes = []; chartService.maps = [:]
            chartReports = []; detectedBPM = nil; detectedAttacks = 0; duration = 0; best = 0
            customActive = false; title = "Choose your song"; status = "MP3, WAV, M4A"
            cloudPreparation.committed(nil)
        }
        if let retry = cloudPreparation.retry, removed.contains(retry) { cloudPreparation.clearRetry() }
        objectWillChange.send()
        let orphaned = songLibrary.forgetTracks(removed)
        for fingerprint in orphaned { chartService.evict(fingerprint) }
        customMaps.removeAll(fingerprints: orphaned)
        SongLibrary.removeAnalysis(orphaned)
        if !hidden.isEmpty { CloudAccountManager.shared.hide(hidden) }
        return failure
    }
    func toggleFavorite(_ track: SavedTrack) {
        objectWillChange.send();songLibrary.toggleFavorite(track.id)
    }
    func setFavorite(_ id: UUID, value: Bool) {
        guard let item = songLibrary.track(id: id), (item.favorite ?? false) != value else { return }
        objectWillChange.send(); songLibrary.setFavorite(id, value: value)
    }
    func refreshMetadata() {
        guard !metadataRefreshing else { return }
        let tracks=library.filter{$0.metadata==nil && $0.cloud==nil}
        guard !tracks.isEmpty else { return }
        metadataRefreshing=true
        DispatchQueue.global(qos:.utility).async {
            for track in tracks {
                guard let folder=try? Self.trackFolder(),let cover=Self.coverURL(track) else { continue }
                let url=folder.appendingPathComponent(track.filename)
                guard FileManager.default.fileExists(atPath:url.path) else { continue }
                let info=TrackMetadata.read(url,cover:cover)
                DispatchQueue.main.async {
                    if let i=self.library.firstIndex(where:{$0.id==track.id}), self.library[i].metadata==nil, self.library[i].cloud == nil {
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
        let baseline=SessionProgress.entry(best:track.best,completions:track.completions,modeBests:track.modeBests,modeCompletions:track.modeCompletions,lastPlayed:track.lastPlayed,deviceClears:track.deviceClears)
        let entry=SessionProgress.recording(baseline,key:runRecordKey,score:score,completed:completed,device:Self.deviceID)
        library[i].modeBests=entry.records;library[i].modeCompletions=entry.clears
        library[i].deviceClears=entry.deviceClears
        library[i].best=max(track.best,score);library[i].completions=entry.completions
        library[i].lastDifficulty = difficulty.rawValue
        library[i].lastPlayed = Date()
        // Device-wide completion counts are not attributable to a signed-in profile.
        // Store only IDs. Wave intersects them with this account's own saved tracks.
        let waveKey = WaveHistory.storageKey(owner: accountOwner)
        if waveKey != WaveHistory.key, completed || score > 0 {
            let storage = waveKey + ".gameIDs"
            let previous = UserDefaults.standard.stringArray(forKey: storage) ?? []
            let recent = previous.filter { $0 != id.uuidString } + [id.uuidString]
            UserDefaults.standard.set(Array(recent.suffix(64)), forKey: storage)
        }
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
        cloudPreparation.clearRetry()
        if selectedTrackID == track.id, player != nil, !notes.isEmpty,
           track.cloud == nil || file?.lastPathComponent == track.filename { objectWillChange.send(); return }
        if track.cloud != nil {
            if playing { stop() }
            loading=true;analysisProgress=0
            pendingTrack=track;pendingTitle=track.displayTitle;pendingArtist=track.artist
            cloudPreparation.begin(track,game:self,ready:{ [weak self] url,song in
                self?.prepare(url,existing:song)
            },failed:{ [weak self] in self?.finishLoading() })
            return
        }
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
            let (imported,failures)=AudioImportFiles.copySelected(urls)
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
                let track=try await Task.detached(priority:.utility){try result.install(in:folder)}.value
                customMaps.importCharts(manifest.charts,fingerprint:manifest.fingerprint)
                library.append(track);persistLibrary()
                status="Vion imported · "+manifest.title+" · "+(result.signerFingerprint == nil ? "Unsigned":"Signature valid · author unverified")
            }catch{status="Vion import failed: "+error.localizedDescription}
        }
    }
    private func finishLoading() {
        cloudPreparation.finished()
        chartService.finish()
        pendingTrack=nil;pendingTitle=nil;pendingArtist=nil;pendingCover=nil;pendingPalette=nil;analysisEngine=nil
        // Keep the loading slot alive across queued imports; do not flash Play.
        if !pendingImports.isEmpty { nextImport() }else{loading=false}
    }
    private func prepare(_ url: URL, existing: SavedTrack?, importedTitle: String? = nil, engineOverride:ChartEngine?=nil) {
        cloudPreparation.clearRetry()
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
                let prepared=try SongPreparation.prepare(url,existing:existing,importedTitle:importedTitle,engine:engine,
                    cached:cached,librarySnapshot:librarySnapshot,token:token,tempCover:tempCover,newlyCopied:&newlyCopied,
                    legacyProgress:legacyProgress,
                    onPreview:{previewTitle,previewArtist,previewImage,previewPalette in
                        DispatchQueue.main.async {
                            guard self.chartService.isCurrent(request) else{return}
                            self.pendingTitle=previewTitle;self.pendingArtist=previewArtist
                            self.pendingCover=previewImage;self.pendingPalette=previewPalette
                        }
                    },
                    onPhononProgress:{stage,value in
                        DispatchQueue.main.async {
                            guard self.chartService.isCurrent(request),value.isFinite else{return}
                            self.analysisProgress=max(self.analysisProgress,min(0.85,value*0.85))
                            if self.analysisProgress<=0.85{self.status=stage}
                        }
                    },
                    onStage:{stage in DispatchQueue.main.async{if self.chartService.isCurrent(request){self.status=stage}}},
                    onMapProgress:{index,mode in DispatchQueue.main.async{
                        guard self.chartService.isCurrent(request) else{return}
                        self.analysisProgress=max(self.analysisProgress,min(0.99,0.86+Double(index+1)*0.025))
                        if engine != .phonon {self.status="Checking \(mode.rawValue) chart…"}
                    }})
                let metadata=prepared.metadata,fingerprint=prepared.fingerprint,snapshotDuplicate=prepared.snapshotDuplicate
                let id=prepared.id,filename=prepared.filename,dst=prepared.dst,preparedPlayer=prepared.preparedPlayer
                let chart=prepared.chart,maps=prepared.maps,reports=prepared.reports,keys=prepared.keys
                let coverPalette=prepared.coverPalette,preparedLyrics=prepared.preparedLyrics,preparedMotion=prepared.preparedMotion
                let colorScore=prepared.colorScore,coverBytes=prepared.coverBytes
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
                        let duplicate = self.library.first { $0.fingerprint == fingerprint && $0.cloud == nil }
                        guard duplicate?.id==snapshotDuplicate?.id,
                              existing == nil || self.library.contains(where:{$0.id==id && $0.filename==filename}) else{
                            throw NSError(domain:"MagicTiles.Audio",code:2,userInfo:[NSLocalizedDescriptionKey:"Library changed during analysis. Select the track again."])
                        }
                        let p=preparedPlayer
                        let mode = Difficulty(rawValue: existing?.lastDifficulty ?? duplicate?.lastDifficulty ?? previousDifficulty.rawValue) ?? .normal
                        let notes = maps[mode.rawValue] ?? []
                        let imported=self.customMaps.map(fingerprint:fingerprint,mode:mode,engine:engine)?.normalized(for:mode) ?? []
                         guard !notes.isEmpty || ChartReport.inspect(imported,duration:p.duration,mode:mode,analysis:chart).valid else { throw NSError(domain:"MagicTiles.Audio",code:1,userInfo:[NSLocalizedDescriptionKey:"No playable musical attacks detected in this audio file."]) }
                        p.numberOfLoops = 0
                        p.enableRate = true
                        p.rate = 1
                        var track = existing ?? duplicate ?? SavedTrack(id:id,title:importedTitle ?? "Untitled",filename:filename,fingerprint:fingerprint,duration:p.duration)
                        // Merge current records and favorites rather than overwriting them with a stale snapshot.
                        if let current=self.library.first(where:{$0.id==id}) { track=current }
                        var changed=false
                        if track.unavailable == true { track.unavailable=false; changed=true }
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
                        self.cloudPreparation.committed(dst)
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

    private func audioDidFinish(successfully: Bool) {
        guard playing, !failed, !audioClock.preRoll, !audioClock.reachedEnd else { return }
        if successfully {
            audioClock.audioEndHost = CACurrentMediaTime()
            if clockCorrection <= 0 { completeAudioEnd() }
        } else if multiplayerMode != nil {
            multiplayerRun.audioInterrupted = true
        } else {
            audioClock.pauseAt = CACurrentMediaTime()
            suspendHolds()
            paused = true
            feedback = "Playback interrupted"
        }
    }

    @Published private(set) var multiplayerMode: MPMode?
    @Published private(set) var multiplayerContinuePending=false
    private var multiplayerRun = MultiplayerRun()
    private var multiplayerPreviousPalette: ThemeStyle.Palette?

    func multiplayerMap(for track: SavedTrack,difficulty mode: Difficulty,engine: ChartEngine)->[Note]? {
        if selectedTrackID==track.id, difficulty==mode, chartEngine==engine, chartPlayable { return notes }
        guard chartEngine==engine else { return nil }
        return chartService.prepared(track.fingerprint)?.maps[mode.rawValue]
    }

    // External music imports do not generate a chart or change the current
    // gameplay selection. File validation and hashing are off the UI thread.
    @MainActor func importExternalAudio(_ source: URL, title: String, artist: String,
                                        archive: ArchiveSourceCredit? = nil, fallbackCover: Data? = nil,
                                        synchronizedLyrics: String? = nil, sourceName: String? = nil) async throws -> UUID {
        let owner = accountOwner
        let ext = source.pathExtension.lowercased()
        guard ["mp3","m4a","flac","wav","aac","aiff","aif","caf","mp4","ogg","opus"].contains(ext) else {
            throw ExternalAudioImportError.invalidAudio
        }
        let id = UUID(), filename = id.uuidString + "." + ext
        let folder = try Self.trackFolder()
        let audio = folder.appendingPathComponent(filename)
        let cover = folder.appendingPathComponent(id.uuidString + ".jpg")
        let track = try await Task.detached(priority: .utility) { () throws -> SavedTrack in
            do {
                try FileManager.default.copyItem(at: source, to: audio)
                let fingerprint = try SongLibrary.fingerprint(audio)
                let duration = try AVAudioPlayer(contentsOf: audio).duration
                guard duration.isFinite, duration > 0 else { throw ExternalAudioImportError.invalidAudio }
                var metadata = TrackMetadata.read(audio, cover: cover)
                if !metadata.artwork, let fallbackCover, let jpeg = CoverCache.jpeg(fallbackCover) {
                    try jpeg.write(to: cover, options: .atomic)
                    metadata.artwork = true
                }
                if let archive {
                    if metadata.album == nil { metadata.album = archive.album }
                    if metadata.lyrics?.isEmpty != false, let synchronizedLyrics { metadata.lyrics = synchronizedLyrics }
                }
                var item = SavedTrack(id:id,title:title,filename:filename,fingerprint:fingerprint,duration:duration)
                item.metadata = metadata
                item.archiveCredit = archive
                item.sourceName = archive == nil ? sourceName : "Internet Archive"
                if metadata.artist == nil && !artist.isEmpty { item.userArtist = artist }
                item.addedAt = Date()
                return item
            } catch {
                try? FileManager.default.removeItem(at: audio)
                try? FileManager.default.removeItem(at: cover)
                throw error
            }
        }.value
        if Task.isCancelled || owner != accountOwner {
            try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: cover)
            throw CancellationError()
        }
        if let index = library.firstIndex(where:{ $0.fingerprint == track.fingerprint && $0.cloud == nil && $0.unavailable != true }) {
            let existing = library[index]
            // An earlier copy can lack the artwork that Telegram just supplied.
            // Keep the original recording and never overwrite an existing cover.
            if sourceName == "Telegram", track.metadata?.artwork == true, existing.customCover != true,
               let destination = SongLibrary.coverURL(existing),
               (try? FileManager.default.moveItem(at: cover, to: destination)) != nil {
                var metadata = existing.metadata ?? TrackMetadata()
                metadata.artwork = true
                library[index].metadata = metadata
                persistLibrary()
                CoverCache.shared.invalidate(destination)
            }
            try? FileManager.default.removeItem(at: audio); try? FileManager.default.removeItem(at: cover)
            return existing.id
        }
        library.insert(track,at:0); persistLibrary()
        return id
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
        player=p;p.enableRate=true;p.volume=Float(GamePreferences.volume)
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
        multiplayerMode=item.song.mode;multiplayerRun=MultiplayerRun(publish:event)
        multiplayerContinuePending=false
        objectWillChange.send();gameplay.resetScore();best=0
        lap=0;lastMedal=0;medalIndex=0;shieldRemaining=0;goldenMedalHosts.removeAll()
        audioClock.runOffsetMS=AudioTiming.offset(for:AudioTiming.routeKey)
        applyRate(1);resetLap()
        audioClock.startAt=start;clock=min(0,CACurrentMediaTime()-start)-clockCorrection
        waitingForStart=false;paused=false;failed=false;finished=false;playing=true
        beginSession()
    }

    func multiplayerStats()->MPStats {
        multiplayerRun.stats(score:score,combo:combo,clock:clock,duration:duration,record:session)
    }

    private func emitMultiplayerStats() {
        let snapshot = multiplayerStats()
        multiplayerRun.publish?(snapshot)
    }

    func continueMultiplayer() {
        guard playing,multiplayerContinuePending,multiplayerMode != .survival,multiplayerMode != .ensemble else { return }
        multiplayerContinuePending=false;multiplayerRun.resume()
        objectWillChange.send();gameplay.applyContinuePenalty()
        shieldRemaining=2;shieldLastHost=CACurrentMediaTime()
        failedNote=nil;missedTouch=nil;feedback="SHIELD"
        emitMultiplayerStats()
    }

    private func endMultiplayer(_ state:String) {
        guard playing,multiplayerMode != nil else { return }
        multiplayerRun.finish(as:state);multiplayerContinuePending=false
        player?.stop();playing=false;waitingForStart=false
        holds=[:];holdTracking.clearFingers()
        emitMultiplayerStats()
    }

    func exitMultiplayer() {
        player?.stop();player=nil;session=nil;playing=false;waitingForStart=false;failed=false
        ThemeStyle.adaptivePalette=multiplayerPreviousPalette;multiplayerPreviousPalette=nil
        multiplayerMode=nil;multiplayerContinuePending=false;multiplayerRun=MultiplayerRun()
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
        if let id = selectedTrackID, let song = songLibrary.track(id:id), song.cloud != nil,
           file?.lastPathComponent != song.filename { select(song); return }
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
        holds = [:]; holdTracking = HoldTracking(); failed = false; failedNote = nil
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
        finished = false; failed = false; holds = [:]; holdTracking = HoldTracking(); releasedHolds = [:]; shieldRemaining = 0; missedTouch = nil
        if wasPlaying{syncProgress()}
    }
    func cancelResumeCountdown(){
        countdowns.clearResume();resumeRemaining=0
    }
    func pauseForInterruption(){
        if multiplayerMode != nil {
            if playing && !audioClock.preRoll { multiplayerRun.audioInterrupted=true }
            return
        }
        cancelResumeCountdown()
        if playing && !paused && !failed{togglePause()}
    }
    func togglePause() {
        guard playing, !failed, multiplayerMode==nil else { return }
        if paused {
            guard countdowns.beginResume(at:CACurrentMediaTime()) else{return}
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
                countdowns.shiftStage(by:elapsed)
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
        if paused,let left=countdowns.resumeRemaining(at:CACurrentMediaTime()) {
            if left<=0 {resumeAfterCountdown()}
            else{resumeRemaining=left}
            return
        }
        guard playing, !paused, !failed, !waitingForStart, let p = player else { return }
        let frameHost = CACurrentMediaTime()
        if let left=countdowns.stageRemaining(at:frameHost){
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
                    if multiplayerMode != nil { multiplayerRun.audioInterrupted=true;return }
                    audioClock.pauseAt=frameHost;suspendHolds();paused=true
                    feedback="Tap to resume audio"
                    return
                }
                audioClock.resetSmoothing(audio:position,host:CACurrentMediaTime())
            }
        } else {
            if audioClock.reachedEnd { return }
            if multiplayerMode != nil && (multiplayerRun.audioInterrupted || !p.isPlaying) && audioClock.audioEndHost==nil {
                let position=audioClock.position(at:frameHost)
                if position>=duration { completeAudioEnd();return }
                try? AVAudioSession.sharedInstance().setActive(true)
                p.currentTime=position
                guard p.play() else { return }
                multiplayerRun.audioInterrupted=false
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
        holds.removeValue(forKey:id);holdTracking.discard(note:id)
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
            holdTracking = HoldTracking()
            if GamePreferences.vibration>0 { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            if mode == .survival || mode == .ensemble { endMultiplayer("eliminated") }
            else {
                multiplayerContinuePending=true;multiplayerRun.awaitContinue()
                emitMultiplayerStats()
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
        holds = [:]; holdTracking = HoldTracking(); recordResult(completed: false)
        saveSession(finalize:false)
        if GamePreferences.vibration>0 {UINotificationFeedbackGenerator().notificationOccurred(.error)}
    }

    func finish() {
        player?.stop(); playing = false; paused = false; finished = true
        holds = [:]; holdTracking = HoldTracking()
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
            if let resumed=holdTracking.resume(note:note.id,at:clock,x:touchX,y:touchY) {
                holds[note.id]=resumed;holdTracking.attach(finger,to:note.id)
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
            holdTracking.attach(finger,to:note.id)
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
        guard playing, !paused, !failed, let id = holdTracking[finger],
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
        holdTracking.detach(note:id)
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
        guard holdTracking[finger] != nil else{return}
        if playing && !paused && !failed {togglePause()}
    }

    func release(_ finger: ObjectIdentifier) {
        guard let id = holdTracking.release(finger), let hold = holds[id] else { return }
        guard playing, !paused, !failed else { return }
        completeHold(id,partial:clock+0.075 < hold.end)
    }

}
