package dev.magictiles.android.sources

import java.io.File
import java.util.UUID

/** Disposable aligned blocks are isolated from full offline pins. Loader is only evaluated on a miss. */
internal class CloudBlockDisk(private val directory:File,private val limitBytes:()->Long){
    fun used()=synchronized(lock){directory.listFiles()?.sumOf{it.length()}?:0L}
    fun clear(){synchronized(lock){directory.listFiles()?.forEach{it.delete()}}}
    fun trim(){synchronized(lock){
        val files=directory.listFiles()?.sortedBy(File::lastModified)?:return
        var total=files.sumOf(File::length);val limit=limitBytes()
        for(f in files){if(total<=limit)break;val n=f.length();if(f.delete())total-=n}
    }}
    fun block(id:String,revision:String,size:Long,offset:Long,streamOnly:Boolean,load:()->ByteArray):ByteArray {
        require(offset in 0 until size && offset%BLOCK_BYTES==0L){"Invalid audio block"}
        val wanted=minOf(BLOCK_BYTES.toLong(),size-offset).toInt()
        fun complete()=load().also{require(it.size==wanted){"Incomplete audio block"}}
        if(streamOnly || revision.isBlank())return complete()
        // The existing audio ID includes the immutable cloud slot and the provider item key.
        val key=UUID.nameUUIDFromBytes("$id|$revision|$size|$offset".toByteArray(Charsets.UTF_8)).toString()
        val f=File(directory,key)
        synchronized(lock){
            if(f.isFile && f.length()==wanted.toLong()){
                val hit=runCatching{f.readBytes()}.getOrNull()
                if(hit?.size==wanted){f.setLastModified(System.currentTimeMillis());return hit}
            }
        }
        val fresh=complete()
        synchronized(lock){
            runCatching{directory.mkdirs();val tmp=File.createTempFile("block-",".part",directory)
                try{tmp.writeBytes(fresh);if(tmp.renameTo(f))trim()}finally{tmp.delete()}}
        }
        return fresh
    }
    companion object{
        const val BLOCK_BYTES=524288
        private val lock=Any()
    }
}

/** Some providers validly return shorter contiguous 206 ranges; never pad or cache a partial block. */
internal fun fillCloudBlock(offset:Long,count:Int,fetch:(Long,Int)->ByteArray):ByteArray{
    require(offset>=0 && count in 1..CloudBlockDisk.BLOCK_BYTES && offset<=Long.MAX_VALUE-count)
    val first=fetch(offset,count)
    require(first.isNotEmpty() && first.size<=count){"Invalid audio range"}
    if(first.size==count)return first
    val buffer=ByteArray(count);first.copyInto(buffer);var filled=first.size
    var segments=1
    while(filled<count){
        require(++segments<=16){"Provider supplied too many partial audio ranges"}
        val next=fetch(offset+filled,count-filled)
        require(next.isNotEmpty() && next.size<=count-filled){"Incomplete audio range"}
        next.copyInto(buffer,filled);filled+=next.size
    }
    return buffer
}
