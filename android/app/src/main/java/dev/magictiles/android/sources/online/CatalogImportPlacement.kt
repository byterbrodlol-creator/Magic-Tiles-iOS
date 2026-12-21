package dev.magictiles.android.sources.online

import dev.magictiles.android.model.Track

internal enum class CatalogImportPlacement(val label:String) {
    Library("Online confirm import"), Queue("Online imported add to queue"), Next("Online imported play next")
}

internal data class CatalogImportRequest(val recording:CatalogTrack,val placement:CatalogImportPlacement) {
    suspend fun complete(importAudio:suspend(CatalogTrack)->Track,onQueue:((Track,Boolean)->Unit)?):Track {
        if(!recording.rights.importAudio)throw CatalogFailure("Import permission has not been verified")
        val enqueue=onQueue.takeIf{placement!=CatalogImportPlacement.Library}
        if(placement!=CatalogImportPlacement.Library && (recording.provider!=PublicCatalog.ARCHIVE || enqueue==null))
            throw CatalogFailure("Queue is unavailable")
        val saved=importAudio(recording)
        enqueue?.invoke(saved,placement==CatalogImportPlacement.Next)
        return saved
    }
}
