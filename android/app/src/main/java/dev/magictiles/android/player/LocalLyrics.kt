package dev.magictiles.android.player

import android.content.Context
import android.net.Uri
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.io.File
import java.nio.charset.Charset

internal suspend fun readLyrics(context:Context,track:Track):String = withContext(Dispatchers.IO){
    LibraryStore.get(context).lyrics(track.id)?.let{return@withContext it}
    val uri=Uri.parse(track.uri)
    if(uri.scheme !in setOf("content","file","android.resource")) return@withContext ""
    if(uri.scheme=="file"){
        val file=File(uri.path ?: return@withContext "")
        for(ext in listOf("lrc","LRC","txt")){
            val side=file.resolveSibling(file.nameWithoutExtension+"."+ext)
            if(side.isFile && side.length() in 1..512_000) return@withContext runCatching{side.readText()}.getOrDefault("")
        }
    }
    runCatching { context.contentResolver.openInputStream(uri)?.use { raw->
        val input=DataInputStream(raw.buffered());val head=ByteArray(10);input.readFully(head)
        if(String(head,0,3,Charsets.US_ASCII)!="ID3")return@use ""
        val version=head[3].toInt()
        if(version !in 3..4 || head[5].toInt() and 0xC0 !=0)return@use ""
        fun size(bytes:ByteArray,start:Int,synchsafe:Boolean):Int {
            var n=0;for(i in start until start+4)n=(n shl (if(synchsafe)7 else 8)) or (bytes[i].toInt() and (if(synchsafe)0x7f else 0xff));return n
        }
        var remain=size(head,6,true).coerceIn(0,4_194_304)
        while(remain>=10){
            input.readFully(head);remain-=10
            val name=String(head,0,4,Charsets.US_ASCII); val len=size(head,4,version==4)
            if(head[0]==0.toByte() || len<=0 || len>remain)break
            if(name=="USLT" && len in 5..524288){
                val data=ByteArray(len);input.readFully(data)
                val enc=when(data[0].toInt()){0->Charsets.ISO_8859_1;1->Charsets.UTF_16;2->Charsets.UTF_16BE;3->Charsets.UTF_8;else->return@use ""}
                val wide=data[0].toInt() in 1..2
                var at=4
                while(at<data.size && !(data[at]==0.toByte() && (!wide || at+1<data.size && data[at+1]==0.toByte())))at+=if(wide)2 else 1
                at+=(if(wide)2 else 1)
                if(at<data.size)return@use String(data,at,data.size-at,enc).trim('\u0000','\uFEFF',' ','\r','\n')
                break
            } else {
                var left=len;while(left>0){val n=input.skipBytes(left);if(n==0)return@use "";left-=n}
            }
            remain-=len
        }; ""
    } ?: "" }.getOrDefault("")
}
