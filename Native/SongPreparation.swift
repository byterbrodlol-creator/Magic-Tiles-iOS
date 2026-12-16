import Foundation
import UIKit
import AVFoundation

// Synchronous worker for the session's existing background queue.
// It never mutates the live library, chart cache or observable UI state.
enum SongPreparation {
    struct Result {
        let metadata:TrackMetadata
        let fingerprint:String
        let snapshotDuplicate:SavedTrack?
        let id:UUID
        let filename:String
        let dst:URL
        let preparedPlayer:AVAudioPlayer
        let chart:MusicAnalysis
        let maps:[String:[Note]]
        let reports:[ChartReport]
        let keys:[String:String]
        let coverPalette:ThemeStyle.Palette
        let preparedLyrics:LyricTimeline?
        let preparedMotion:MotionDesignTimeline
        let colorScore:BeatReactiveColorScores
        let coverBytes:Data?
    }

    // newlyCopied is assigned immediately after the atomic move, so the caller
    // can still roll back the file if any subsequent operation throws.
    static func prepare(_ url:URL,existing:SavedTrack?,importedTitle:String?,engine:ChartEngine,
                        cached:ChartService.PreparedSong?,librarySnapshot:[SavedTrack],
                        token:PhononCancellation,tempCover:URL,newlyCopied:inout URL?,
                        legacyProgress:@escaping (Double)->Void,
                        onPreview:(String?,String?,UIImage?,ThemeStyle.Palette)->Void,
                        onPhononProgress:(String,Double)->Void,
                        onStage:(String)->Void,onMapProgress:(Int,Difficulty)->Void)throws->Result {
        try token.check()
        // Read artwork and metadata before the expensive analysis; reuse them at commit.
        var metadata=existing?.metadata ?? TrackMetadata.read(url,cover:tempCover)
        let previewURL=existing.flatMap{SongLibrary.displayCoverURL($0)} ?? tempCover
        let previewPalette=ThemeStyle.coverPalette(previewURL)
        let previewImage=CoverCache.shared.image(previewURL)
        let previewTitle=existing?.displayTitle ?? metadata.title ?? importedTitle
        let previewArtist=existing?.artist ?? metadata.artist
        onPreview(previewTitle,previewArtist,previewImage,previewPalette)
        let fingerprint = try existing?.fingerprint ?? SongLibrary.fingerprint(url,token:token)
        try token.check()
        // Resolve the target against the immutable library snapshot. The
        // main-thread commit rechecks identity before publishing anything.
        let snapshotDuplicate=librarySnapshot.first(where:{$0.fingerprint==fingerprint})
        let (id,filename)=AudioImportFiles.destination(existing:existing,duplicate:snapshotDuplicate,source:url)
        let dst = try existing?.cloud == nil ? SongLibrary.trackFolder().appendingPathComponent(filename) : url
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
                    onPhononProgress(stage.rawValue,value)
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
            onStage:onStage,onProgress:onMapProgress)
        preparedPlayer.enableRate=true;preparedPlayer.rate=1
        if existing != nil{preparedPlayer.prepareToPlay()}
        if metadata.lyrics==nil{metadata.lyrics=TrackMetadata.readLyrics(url)}
        let keys=cached?.keys ?? Dictionary(uniqueKeysWithValues:Difficulty.allCases.map{($0.rawValue,ChartService.recordKey(maps[$0.rawValue] ?? [],engine:engine,mode:$0,phononRevision:chart.phonon?.mode == "Neural separation 3.0" ? 3:2))})
        let artworkTrack=existing ?? librarySnapshot.first(where:{$0.fingerprint==fingerprint})
        let coverURL=artworkTrack.flatMap{SongLibrary.displayCoverURL($0)} ?? tempCover
        let coverPalette=ThemeStyle.coverPalette(coverURL)
        _ = CoverCache.shared.image(coverURL)
        let preparedLyrics=LyricTimeline(artworkTrack?.userLyrics ?? metadata.lyrics ?? "")
        let preparedMotion=MotionDesignTimeline(chart)
        let coverBytes=metadata.artwork ? (try? Data(contentsOf:tempCover)):nil
        return Result(metadata:metadata,fingerprint:fingerprint,snapshotDuplicate:snapshotDuplicate,
                      id:id,filename:filename,dst:dst,preparedPlayer:preparedPlayer,chart:chart,
                      maps:maps,reports:reports,keys:keys,coverPalette:coverPalette,
                      preparedLyrics:preparedLyrics,preparedMotion:preparedMotion,colorScore:colorScore,coverBytes:coverBytes)
    }
}
