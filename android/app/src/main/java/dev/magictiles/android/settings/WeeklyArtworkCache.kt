package dev.magictiles.android.settings

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.AtomicFile
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.roundToInt

internal const val WEEKLY_COVER_SIDE=512
private const val MAX_SOURCE_BYTES=8*1024*1024
private const val MAX_SOURCE_PIXELS=40_000_000L
internal fun artistArtKey(name:String):String {
    val normalized=Normalizer.normalize(name.trim(),Normalizer.Form.NFC).lowercase(Locale.ROOT)
    val digest=MessageDigest.getInstance("SHA-256").digest(normalized.toByteArray(Charsets.UTF_8))
    return "portrait-"+digest.joinToString(""){b->"%02x".format(b.toInt() and 255)}
}

/**
 * Small evictable JPEGs only. Saved artwork survives a stream leaving the queue
 * or a library item going away, like iOS WeeklySleeves. No URLs or media records
 * are written here; the cache is outside history ZIP exports and device backup.
 */
internal class WeeklyArtworkCache(
    context:Context,
    private val dir:File=File(context.cacheDir,"weekly-art"),
    private val maxEntries:Int=384,
    private val maxBytes:Long=24*1024*1024,
) {
    companion object {
        @Volatile private var instance:WeeklyArtworkCache?=null
        fun get(context:Context):WeeklyArtworkCache=instance?:synchronized(this){
            instance?:WeeklyArtworkCache(context.applicationContext).also{instance=it}
        }
        private val name=Regex("(?:[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}|portrait-[0-9a-f]{64})\\.jpg")
    }
    private val app=context.applicationContext
    private val roots by lazy { listOfNotNull(app.cacheDir,app.filesDir,app.noBackupFilesDir,app.externalCacheDir,*app.getExternalFilesDirs(null)).mapNotNull{f->runCatching{f.canonicalFile}.getOrNull()} }
    private val executor=ThreadPoolExecutor(1,1,15L,TimeUnit.SECONDS,ArrayBlockingQueue(16),
        { task->Thread(task,"weekly-artwork").apply{isDaemon=true} },
        ThreadPoolExecutor.DiscardPolicy(),
    ).apply{allowCoreThreadTimeOut(true)}
    val revision=MutableStateFlow(0)
    private val ioLock=Any()

    /** Resolve only already-local artwork. Never initiate a network download. */
    private fun local(value:String?):Uri? {
        val uri=value?.let(Uri::parse)?:return null
        return when(uri.scheme?.lowercase(Locale.ROOT)){
            null,"file" -> {
                if(uri.scheme!=null && (!uri.authority.isNullOrEmpty()||uri.query!=null||uri.fragment!=null))return null
                val path=(if(uri.scheme==null)value else uri.path)?.let{runCatching{File(it).canonicalFile}.getOrNull()}?:return null
                if(!path.isFile || roots.none{path.path.startsWith(it.path+File.separator)})null else Uri.fromFile(path)
            }
            // Content paths from the system MediaStore or an app-owned provider
            // can be local. No generic document/remote providers are consulted.
            "content" -> uri.takeIf{it.authority=="media" || it.authority==app.packageName || it.authority?.startsWith(app.packageName+".")==true}
            else -> null
        }
    }

    private fun decode(uri:Uri):Bitmap? {
        val bytes=app.contentResolver.openInputStream(uri)?.use{input->
            val result=ByteArrayOutputStream()
            val block=ByteArray(8192)
            while(true){val n=input.read(block);if(n<0)break;if(result.size()+n>MAX_SOURCE_BYTES)return null;result.write(block,0,n)}
            result.toByteArray()
        }?:return null
        return decodeWeeklyCover(bytes)
    }

    /** Called only by the playback listener once when a local cover arrives. */
    fun offerTrack(id:String,value:String) {
        executor.execute{runCatching{retainTrack(id,value)}}
    }
    internal fun retainTrack(id:String,value:String):Boolean=synchronized(ioLock) {
        if(id.isBlank())return@synchronized false
        val uri=local(value)?:return@synchronized false
        val key=coverKey(id)
        val output=File(dir,"$key.jpg")
        if(output.isFile)return@synchronized true
        val image=decode(uri)?:return@synchronized false
        try{write(output,image,false)}finally{image.recycle()}
    }
    fun hasPortrait(artist:String):Boolean=synchronized(ioLock){ File(dir,"${artistArtKey(artist)}.jpg").isFile }
    internal fun retainPortrait(artist:String,bytes:ByteArray):Boolean=synchronized(ioLock) {
        if(artist.isBlank())return@synchronized false
        val image=decodeWeeklyCover(bytes)?:return@synchronized false
        try{write(File(dir,"${artistArtKey(artist)}.jpg"),image,true)}finally{image.recycle()}
    }
    private fun write(output:File,image:Bitmap,replace:Boolean):Boolean {
        if(!replace&&output.isFile)return true
        if(!dir.isDirectory&&!dir.mkdirs())return false
        val max=max(image.width,image.height)
        val ratio=WEEKLY_COVER_SIDE.toDouble()/max.coerceAtLeast(1)
        val copy=if(ratio<1.0)Bitmap.createScaledBitmap(image,(image.width*ratio).roundToInt().coerceAtLeast(1),(image.height*ratio).roundToInt().coerceAtLeast(1),true)else image
        try {
            val atomic=AtomicFile(output)
            val fd=try{atomic.startWrite()}catch(_:java.io.IOException){return false}
            try {
                check(copy.compress(Bitmap.CompressFormat.JPEG,86,fd))
                atomic.finishWrite(fd)
            }catch(e:Exception){atomic.failWrite(fd);return false}
            trim(output)
            revision.value++
            return output.isFile
        }finally{if(copy!==image)copy.recycle()}
    }
    private fun trim(fresh:File) {
        val files=entries().sortedWith(compareBy<File>{it==fresh}.thenBy{it.lastModified()}.thenBy{it.name})
        var bytes=files.sumOf{it.length()};var count=files.size
        for(item in files){
            if(count<=maxEntries&&bytes<=maxBytes)break
            val length=item.length()
            if(item.delete()){count--;bytes-=length}
        }
    }
    private fun entries()=dir.listFiles()?.filter{it.isFile&&name.matches(it.name)}.orEmpty()
    internal fun snapshot(live:List<Track>):Map<String,String> = synchronized(ioLock) {
        val art=entries().associate{it.nameWithoutExtension to Uri.fromFile(it).toString()}.toMutableMap()
        // The current library artwork (including a custom cover) takes priority.
        // A missing file never shadows the retained JPEG.
        live.forEach{t->local(t.artworkUri)?.let{art[coverKey(t.id)]=it.toString()}}
        art
    }
}
private fun decodeWeeklyCover(bytes:ByteArray):Bitmap? {
    if(bytes.isEmpty()||bytes.size>MAX_SOURCE_BYTES)return null
    val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true}
    BitmapFactory.decodeByteArray(bytes,0,bytes.size,bounds)
    if(bounds.outWidth !in 1..16384 || bounds.outHeight !in 1..16384 ||
        bounds.outWidth.toLong()*bounds.outHeight>MAX_SOURCE_PIXELS)return null
    var sample=1
    val side=max(bounds.outWidth,bounds.outHeight)
    while(side/(sample*2)>=WEEKLY_COVER_SIDE)sample*=2
    return BitmapFactory.decodeByteArray(bytes,0,bytes.size,BitmapFactory.Options().apply{inSampleSize=sample;inPreferredConfig=Bitmap.Config.ARGB_8888})
}
@Composable internal fun rememberWeeklyArtwork(live:List<Track>):Map<String,String> {
    val context=LocalContext.current
    val cache=remember(context.applicationContext){WeeklyArtworkCache.get(context)}
    val revision by cache.revision.collectAsState()
    var art by remember(cache) { mutableStateOf<Map<String,String>>(emptyMap()) }
    LaunchedEffect(cache, live, revision) {
        art = withContext(Dispatchers.IO) { cache.snapshot(live) }
    }
    return art
}
