package dev.magictiles.android.player

import java.util.concurrent.Executor

/**
 * Snapshot publication is synchronous; disk work remains serial and off the playback looper.
 * A replacement service can see the newest snapshot even if a previous write is still queued.
 * A late callback from an old service cannot replace the new owner's bookmark.
 */
internal class BookmarkWriteJournal<T>(private val serial:Executor) {
    private var generation=0L
    @Volatile var owner:Long=0L
        private set
    @Volatile var latest:T?=null
        private set
    @Synchronized fun open():Long {
        owner=++generation
        return owner
    }
    @Synchronized fun close(token:Long) {
        if(owner==token)owner=0
    }
    @Synchronized fun publish(token:Long,make:(T?)->T,write:(T)->Unit):Boolean{
        if(owner!=token || token==0L)return false
        val snapshot=make(latest)
        latest=snapshot
        serial.execute{write(snapshot)}
        return true
    }
}
