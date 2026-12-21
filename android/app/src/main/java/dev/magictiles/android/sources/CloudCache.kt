package dev.magictiles.android.sources

import android.content.Context
import java.io.File

/** Full offline pins live separately and cannot be evicted by the aligned block cache. */
internal class CloudCache(c:Context){
    private val prefs=c.getSharedPreferences("cloud-storage",Context.MODE_PRIVATE)
    val limitMiB get()=prefs.getInt("budgetMiB",512)
    private val disk=CloudBlockDisk(File(c.cacheDir,"source-blocks")){limitMiB*1024L*1024}
    fun setLimitMiB(n:Int){require(n in 16..16384);prefs.edit().putInt("budgetMiB",n).apply();disk.trim()}
    fun used()=disk.used()
    fun clear(){disk.clear()}
    fun onlyStream(id:String)=prefs.getBoolean("stream.$id",false)
    fun setOnlyStream(id:String,on:Boolean){prefs.edit().putBoolean("stream.$id",on).apply()}
    fun block(a:IndexedAudio,offset:Long,load:()->ByteArray):ByteArray {
        check(a.id==stableId(a.slot,a.entry.key)){"Cloud index no longer matches this source"}
        return disk.block(a.id,a.entry.rev,a.entry.size,offset,onlyStream(a.slot),load)
    }
}
