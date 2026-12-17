import Foundation

// Owns iCloud backup state and the synchronization lifecycle.
// The caller applies merged progress in the original UI publication order.
final class ProgressCloudSync {
    private var backup:ProgressBackup = LocalProgressStore.read("MT.cloudBackup",fallback:ProgressBackup())
    private var syncing=false

    // A folder listing can add thousands of rows. Only a verified recording
    // that has actually been played should take up space in the progress KVS.
    static func entries(_ tracks: [SavedTrack]) -> [(String,ProgressEntry)] {
        tracks.compactMap { track in
            if let ref = track.cloud {
                guard ref.digest == track.fingerprint,
                      track.lastPlayed != nil || track.best > 0 || track.completions > 0 ||
                      track.modeBests?.values.contains(where:{ $0 > 0 }) == true ||
                      track.modeCompletions?.values.contains(where:{ $0 > 0 }) == true else { return nil }
            }
            let entry = SessionProgress.entry(best:track.best,completions:track.completions,
                modeBests:track.modeBests,modeCompletions:track.modeCompletions,
                lastPlayed:track.lastPlayed,deviceClears:track.deviceClears)
            return (track.fingerprint,entry)
        }
    }

    func sync(tracks:@autoclosure ()->[SavedTrack],history:@autoclosure ()->[PlayRecord],apply:(ProgressBackup)->Void,status:(String)->Void){
        guard !syncing,UserDefaults.standard.bool(forKey:"MT.cloud") else{return}
        syncing=true;defer{syncing=false}
        guard FileManager.default.ubiquityIdentityToken != nil else{status("iCloud unavailable. Progress saved locally.");return}
        let store=NSUbiquitousKeyValueStore.default
        _=store.synchronize()
        let entries=Self.entries(tracks())
        let local=SessionProgress.merge(backup,entries:entries,history:history(),remote:store.data(forKey:"MT.progress.v1").flatMap{try? JSONDecoder().decode(ProgressBackup.self,from:$0)})
        // Keep local persistence and refresh ahead of the cloud upload.
        backup=local
        apply(local)
        guard let data=SessionProgress.cloudPayload(local) else{status("Cloud quota reached. Full progress remains local.");return}
        if store.data(forKey:"MT.progress.v1") != data {store.set(data,forKey:"MT.progress.v1")}
        status(store.synchronize() ? "Sync requested. Requires a valid iCloud entitlement." : "Cloud not available or pending. Local copy retained.")
    }
}
