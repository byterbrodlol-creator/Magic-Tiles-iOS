import Foundation

// Run progress policy, independent of the UI, audio player and gameplay clock.
enum SessionProgress {
    static func begin(title:String,fingerprint:String,mode:String,custom:Bool,accountID:String?,engine:String,chartKey:String)->PlayRecord {
        var record=PlayRecord(title:title,fingerprint:fingerprint,mode:mode,custom:custom)
        record.skippedIncludedInMisses=true
        record.xpSeconds=0
        record.accountID=accountID
        record.engine=engine;record.chartKey=chartKey
        return record
    }

    static func snapshot(_ session:PlayRecord,score:Int,lap:Int,medalProgress:Double,now:Date)->PlayRecord {
        var record=session
        record.score=max(record.score,score)
        record.updatedAt=now
        record.stars=max(record.stars,lap>=1 ? 3:min(3,Int(max(0,medalProgress)*6)))
        record.crowns=max(record.crowns,lap>=2 ? 3:max(0,min(3,Int(max(0,medalProgress)*6)-3)))
        return record
    }

    static func entry(best:Int,completions:Int,modeBests:[String:Int]?,modeCompletions:[String:Int]?,lastPlayed:Date?,deviceClears:[String:[String:Int]]?)->ProgressEntry {
        ProgressEntry(best:best,completions:completions,records:modeBests ?? ["Normal":best],clears:modeCompletions ?? ["Normal":completions],lastPlayed:lastPlayed,deviceClears:deviceClears)
    }

    static func recording(_ entry:ProgressEntry,key:String,score:Int,completed:Bool,device:@autoclosure ()->String)->ProgressEntry {
        var entry=entry
        entry.records[key]=max(entry.records[key] ?? 0,score)
        if completed{entry.incrementClear(key:key,device:device())}
        return entry
    }

    static func merge(_ backup:ProgressBackup,entries:[(String,ProgressEntry)],history:[PlayRecord],remote:@autoclosure ()->ProgressBackup?)->ProgressBackup {
        var local=backup
        for (fingerprint,item) in entries {
            if var old=local.tracks[fingerprint]{old.merge(item);local.tracks[fingerprint]=old}else{local.tracks[fingerprint]=item}
        }
        local.merge(ProgressBackup(history:history))
        if let remote=remote(){local.merge(remote)}
        return local
    }

    // Only the cloud copy is capped; full local history stays intact.
    static func cloudPayload(_ backup:ProgressBackup)->Data? {
        var upload=backup;upload.history=Array(upload.history.prefix(500))
        guard let data=try? JSONEncoder().encode(upload),data.count<850000 else{return nil}
        return data
    }
}
