package dev.magictiles.android.sources

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.*
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Playback, unlike gameplay/charting, may substitute an independently verified compact copy. */
object CloudPlaybackUri {
    fun forPlayer(c:Context,raw:String):String {
        val uri=Uri.parse(raw);val id=uri.lastPathSegment?.takeIf{it.startsWith("cloud-")}?:return raw
        if(uri.scheme!="content"||uri.authority!=c.packageName+".cloud"||uri.pathSegments.firstOrNull()!="track")return raw
        val a=CloudStore.get(c).byId(id)?:return raw
        return CompactAudio.target(c,a).takeIf{it.isFile&&it.length()>0}?.let{Uri.fromFile(it).toString()}?:raw
    }
}
@OptIn(UnstableApi::class)
internal object CompactAudio {
    fun target(c:Context,a:IndexedAudio):File {
        val k=UUID.nameUUIDFromBytes((a.id+"|"+a.entry.rev+"|"+a.entry.size).toByteArray())
        return File(File(c.noBackupFilesDir,"cloud-compact"),"$k.m4a")
    }
    suspend fun create(c:Context,a:IndexedAudio,bitrate:Int):Long=withContext(Dispatchers.IO){
        require(bitrate in 64..320);require(a.entry.size in 1..(512L shl 20)){"Compact conversion supports originals up to 512 MiB"}
        val out=target(c,a);out.parentFile!!.mkdirs()
        require(out.parentFile!!.usableSpace>a.entry.size+64L*1024*1024){"Insufficient space to convert this track"}
        val stage=File(out.parentFile,"convert-"+UUID.randomUUID()+".m4a")
        val item=EditedMediaItem.Builder(MediaItem.fromUri(a.uri)).setRemoveVideo(true).build()
        try{
            withContext(Dispatchers.Main.immediate){
                suspendCancellableCoroutine<Unit>{cont->
                    val base=DefaultEncoderFactory.Builder(c).setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(bitrate*1000).build()).build()
                    val force=object:Codec.EncoderFactory by base{override fun audioNeedsEncoding()=true}
                    val t=Transformer.Builder(c).setAudioMimeType(MimeTypes.AUDIO_AAC).setEncoderFactory(force).addListener(object:Transformer.Listener{
                        override fun onCompleted(composition:Composition,exportResult:ExportResult){if(cont.isActive)cont.resume(Unit)}
                        override fun onError(composition:Composition,exportResult:ExportResult,exportException:ExportException){if(cont.isActive)cont.resumeWithException(IllegalStateException("Android could not convert this recording"))}
                    }).build()
                    val handler=Handler(Looper.getMainLooper());cont.invokeOnCancellation{handler.post{t.cancel();stage.delete()}}
                    t.start(item,stage.absolutePath)
                }
            }
            ensureActive()
            val n=stage.length();require(n in 1 until a.entry.size){"Compact copy was not smaller; the previous copy was kept"}
            val meta=MediaMetadataRetriever()
            try{meta.setDataSource(stage.path);require(meta.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)=="yes"&&(meta.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?:0)>0){"Invalid conversion"}}finally{meta.release()}
            require(CloudStore.get(c).byId(a.id)?.entry==a.entry){"Cloud file changed"}
            require(stage.renameTo(out)){"Unable to commit compact copy"};n
        }finally{stage.delete()}
    }
}
