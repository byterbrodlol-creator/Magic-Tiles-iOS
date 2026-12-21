package dev.magictiles.android.sources

import android.content.Context
import java.io.File
import java.util.UUID

/** Disposable aligned blocks. Full offline pins live separately and can never be evicted here. */
internal class CloudCache(private val c:Context){
    private val dir=File(c.cacheDir,"source-blocks")
    private val prefs=c.getSharedPreferences("cloud-storage",Context.MODE_PRIVATE)
    val limitMiB get()=prefs.getInt("budgetMiB",512)
    fun setLimitMiB(n:Int){require(n in 16..16384);prefs.edit().putInt("budgetMiB",n).apply();synchronized(lock){trim()}}
    fun used()=dir.listFiles()?.sumOf{it.length()}?:0L
    fun clear(){synchronized(lock){dir.listFiles()?.forEach{it.delete()}}}
    fun onlyStream(id:String)=prefs.getBoolean("stream.$id",false)
    fun setOnlyStream(id:String,on:Boolean){prefs.edit().putBoolean("stream.$id",on).apply()}
    private fun trim(){val files=dir.listFiles()?.sortedBy(File::lastModified)?:return;var total=files.sumOf(File::length);val limit=limitMiB*1024L*1024
        for(f in files){if(total<=limit)break;val n=f.length();if(f.delete())total-=n}}
    fun block(a:IndexedAudio,offset:Long,load:()->ByteArray):ByteArray {
        if(onlyStream(a.slot) || a.entry.rev.isBlank()) return load()
        val key=UUID.nameUUIDFromBytes((a.id+"|"+a.entry.rev+"|"+a.entry.size+"|"+offset).toByteArray()).toString()
        val want=minOf(524288L,a.entry.size-offset)
        val f=File(dir,key)
        synchronized(lock){if(f.isFile && f.length()==want){val data=runCatching{f.readBytes()}.getOrNull();if(data!=null && data.size.toLong()==want){f.setLastModified(System.currentTimeMillis());return data}}}
        val fresh=load();if(fresh.size.toLong()==want)synchronized(lock){
            runCatching{dir.mkdirs();val tmp=File.createTempFile("block-",".part",dir)
                try{tmp.writeBytes(fresh);tmp.renameTo(f);trim()}finally{tmp.delete()}}
        };return fresh
    }
    companion object{private val lock=Any()}
}
