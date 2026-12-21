package dev.magictiles.android.library

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import dev.magictiles.android.model.Track
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

internal fun mediaFolder(context: Context): File = File(context.filesDir,"LibraryMedia").also { check(it.isDirectory || it.mkdirs()) }
internal data class StagedAudio(val staged:File,val id:String,val name:String,val extension:String) {
    val target = File(staged.parentFile,"$id.$extension")
    val artwork = File(staged.parentFile,"$id.cover.jpg")
    fun readMetadata():Pair<Track,ByteArray?> {
        val retriever=MediaMetadataRetriever()
        try {
            retriever.setDataSource(staged.absolutePath)
            fun value(key:Int)=retriever.extractMetadata(key)?.trim().orEmpty()
            require(value(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes") { "This file has no readable audio track" }
            val title=value(MediaMetadataRetriever.METADATA_KEY_TITLE).ifBlank {name.substringBeforeLast('.',name).ifBlank{"Untitled"}}
            val art=runCatching {retriever.embeddedPicture?.takeIf{it.size<=16*1024*1024}?.let(::thumbnail)}.getOrNull()
            return Track(id=id,title=title,artist=value(MediaMetadataRetriever.METADATA_KEY_ARTIST).ifBlank{"Unknown artist"},
                album=value(MediaMetadataRetriever.METADATA_KEY_ALBUM),uri=Uri.fromFile(target).toString(),
                durationMs=value(MediaMetadataRetriever.METADATA_KEY_DURATION).toLongOrNull()?.coerceAtLeast(0) ?: 0,
                genre=value(MediaMetadataRetriever.METADATA_KEY_GENRE),year=value(MediaMetadataRetriever.METADATA_KEY_YEAR).take(4).toIntOrNull() ?: 0) to art
        } finally {retriever.release()}
    }
}
internal fun thumbnail(bytes:ByteArray):ByteArray? {
    val opts=BitmapFactory.Options().apply {inJustDecodeBounds=true}
    BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)
    if(opts.outWidth<=0 || opts.outHeight<=0) return null
    var sample=1
    while(maxOf(opts.outWidth,opts.outHeight)/sample>1024) sample*=2
    opts.inJustDecodeBounds=false; opts.inSampleSize=sample
    val bmp=BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts)?:return null
    return try {ByteArrayOutputStream().use{if(bmp.compress(Bitmap.CompressFormat.JPEG,88,it)) it.toByteArray() else null}} finally {bmp.recycle()}
}
internal suspend fun stageAudio(context:Context,uri:Uri,preferredName:String?):StagedAudio {
    require(uri.scheme=="content" || uri.scheme=="file"){"Choose a local audio document"}
    val resolver=context.contentResolver
    val name=preferredName?.takeIf{it.isNotBlank()} ?: if(uri.scheme=="file") uri.lastPathSegment.orEmpty() else runCatching {
        resolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use{if(it.moveToFirst())it.getString(0) else null}
    }.getOrNull().orEmpty()
    val extension=name.substringAfterLast('.',"").lowercase().takeIf{it.matches(Regex("[a-z0-9]{1,6}"))}
        ?: runCatching {MimeTypeMap.getSingleton().getExtensionFromMimeType(resolver.getType(uri))}.getOrNull() ?: "audio"
    val hash=MessageDigest.getInstance("SHA-256")
    val out=File.createTempFile("loading-",".part",mediaFolder(context))
    try {
        val state=currentCoroutineContext()
        resolver.openInputStream(uri)?.use { src -> out.outputStream().buffered().use { dest ->
            val buf=ByteArray(64*1024)
            while(true){ state.ensureActive(); val n=src.read(buf); if(n<0)break; dest.write(buf,0,n); hash.update(buf,0,n) }
        } } ?: error("Unable to read the selected audio")
        require(out.length()>0){"The selected file is empty"}
        val hex="0123456789abcdef"
        val id=buildString(64){hash.digest().forEach{b->val i=b.toInt() and 255; append(hex[i ushr 4]);append(hex[i and 15])}}
        return StagedAudio(out,id,name,extension)
    } catch(e:Throwable){out.delete();throw e}
}
