package dev.magictiles.android.sources.online

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.graphics.BitmapFactory
import android.util.LruCache
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.ProxyFileDescriptorCallback
import android.os.SystemClock
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID

/** Read-only public audio with a process-local playback handle; never persists a remote URL or credentials. */
internal object CatalogMedia {
    val catalog=OnlineCatalog.production()
    private const val maxHandles=24
    private const val ttlMs=30L*60*1000
    data class Session(val audio:CatalogAudio,val start:CatalogPart,val expires:Long)
    private val sessions=LinkedHashMap<String,Session>(maxHandles,0.75f,true)
    @Synchronized fun session(key:String):Session?=sessions[key]?.takeIf{it.expires>SystemClock.elapsedRealtime()}
    @Synchronized private fun register(key:String,value:Session){
        val now=SystemClock.elapsedRealtime();sessions.entries.removeAll{it.value.expires<=now}
        while(sessions.size>=maxHandles)sessions.remove(sessions.keys.first())
        sessions[key]=value
    }
    private val posters=object:LruCache<String,ByteArray>(6*1024*1024){
        override fun sizeOf(key:String,value:ByteArray)=value.size
    }
    suspend fun poster(provider:PublicCatalog,url:okhttp3.HttpUrl):ByteArray?=withContext(Dispatchers.IO){
        val key=provider.name+":"+url
        posters.get(key)?.let{return@withContext it}
        try{
            val data=catalog.poster(provider,url)
            val op=BitmapFactory.Options().apply{inJustDecodeBounds=true}
            BitmapFactory.decodeByteArray(data,0,data.size,op)
            if(op.outWidth !in 1..1600||op.outHeight !in 1..1600)return@withContext null
            posters.put(key,data);data
        }catch(e:kotlinx.coroutines.CancellationException){throw e}
        catch(_:Exception){null}
    }
    suspend fun play(c:Context,row:CatalogTrack):Track=withContext(Dispatchers.IO){
        val audio=catalog.activate(row,false);ensureActive()
        val first=catalog.range(audio,0,CATALOG_BLOCK);ensureActive()
        val key=UUID.randomUUID().toString()
        register(key,Session(audio,first,SystemClock.elapsedRealtime()+ttlMs))
        val uri=Uri.Builder().scheme("content").authority(c.packageName+".catalog").appendPath("track").appendPath(key).build().toString()
        val item=audio.item
        val identity=if(item.provider==PublicCatalog.AUDIUS)"audius:"+item.id else
            "archive:"+UUID.nameUUIDFromBytes((item.id+"\u0000"+item.file.orEmpty()).encodeToByteArray())
        Track("catalog-temp:"+identity,item.title,item.artist,item.album,uri,(item.seconds*1000).toLong())
    }
    suspend fun import(c:Context,row:CatalogTrack,progress:(Float?)->Unit):Track=withContext(Dispatchers.IO){
        val audio=catalog.activate(row,true);ensureActive()
        importAuthorized(c,audio,progress)
    }
    private suspend fun importAuthorized(c:Context,audio:CatalogAudio,progress:(Float?)->Unit):Track {
        val temp=File.createTempFile("catalog-",".${audio.extension}",c.cacheDir)
        try{
            if(temp.parentFile!!.usableSpace<2L*(audio.item.expectedBytes?:AUDIO_IMPORT_MAX)+32L*1024*1024)
                throw CatalogFailure("Not enough space to save this audio.")
            catalog.download(audio,temp,progress)
            currentCoroutineContext().ensureActive()
            val item=audio.item
            val name=item.title.map{if(it=='/'||it=='\\'||it.isISOControl())'_' else it}.joinToString("").take(110).trim()
            val lib=LibraryStore.get(c)
            val track=lib.importFile(Uri.fromFile(temp),"${name.ifBlank{"Audio"}}.${audio.extension}")
            val details=item.details?.toString()
            if(item.provider==PublicCatalog.ARCHIVE){
                val license=checkNotNull(item.rights.license).toString()
                val metadata=JSONObject().put("details",details).put("license",license).put("album",item.album)
                lib.setOrigin(track.id,"Archive","Internet Archive\n$details\n$license")
                // Preserve visible and machine-readable attribution without replacing lyric/edit state.
                lib.setArchiveCreditIfMissing(track.id,metadata.toString())
            }else lib.setOrigin(track.id,"Online",listOfNotNull("Audius",details).joinToString("\n"))
            return track
        }finally{temp.delete()}
    }
    suspend fun importAlbum(c:Context,release:ArchiveRelease,offered:List<CatalogTrack>,onProgress:(Int,Int,Float?)->Unit):Int=withContext(Dispatchers.IO){
        val candidates=offered.filter{it.provider==PublicCatalog.ARCHIVE&&it.id==release.id&&it.rights.importAudio}.distinctBy{it.file}
        require(candidates.size in 1..50)
        val items=catalog.activateArchiveAlbum(release.id,candidates)
        if(items.isEmpty())throw CatalogFailure("None of these recordings are still available for import.")
        val lib=LibraryStore.get(c)
        val ordered=mutableListOf<String>()
        val source="album:archive:"+release.id
        for((i,audio) in items.withIndex()){
            ensureActive();onProgress(i,items.size,null)
            val track=importAuthorized(c,audio){onProgress(i,items.size,it)}
            ordered.add(track.id)
            // Progress retained as a collection even if the user later cancels.
            lib.upsertCollection(source,release.title,ordered)
        }
        check(ordered.isNotEmpty())
        ordered.size
    }
}

class CatalogContentProvider:ContentProvider() {
    override fun onCreate()=true
    private fun find(uri:Uri):CatalogMedia.Session {
        val c=context?:throw FileNotFoundException()
        val parts=uri.pathSegments
        if(uri.scheme!="content"||uri.authority!=c.packageName+".catalog"||parts.size!=2||parts.first()!="track"||uri.query!=null||uri.fragment!=null)
            throw FileNotFoundException("Invalid audio handle")
        return CatalogMedia.session(parts[1])?:throw FileNotFoundException("Reopen the track from Online music.")
    }
    override fun getType(uri:Uri):String=when(find(uri).audio.extension){
        "mp3"->"audio/mpeg";"flac"->"audio/flac";"aac"->"audio/aac";"m4a"->"audio/mp4";"ogg","opus"->"audio/ogg";"wav"->"audio/wav";else->"audio/*"
    }
    override fun query(uri:Uri,projection:Array<out String>?,selection:String?,selectionArgs:Array<out String>?,sortOrder:String?):Cursor{
        val s=find(uri);val cols=projection?.toList()?:listOf(OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE)
        return MatrixCursor(cols.toTypedArray()).apply{addRow(cols.map{when(it){OpenableColumns.DISPLAY_NAME->s.audio.item.title+"."+s.audio.extension;OpenableColumns.SIZE->s.start.total;else->null}})}
    }
    override fun openFile(uri:Uri,mode:String):ParcelFileDescriptor {
        if(mode!="r")throw FileNotFoundException("Read only")
        val c=context?:throw FileNotFoundException();val s=find(uri);val size=s.start.total
        val worker=HandlerThread("public-catalog-audio").apply{start()}
        val cb=object:ProxyFileDescriptorCallback(){
            private var offset=0L
            private var data=s.start.bytes
            override fun onGetSize()=size
            override fun onRead(pos:Long,count:Int,dest:ByteArray):Int{
                if(count<=0||pos !in 0 until size)return 0
                try{
                    val aligned=pos/CATALOG_BLOCK*CATALOG_BLOCK
                    if(aligned!=offset){
                        val part=CatalogMedia.catalog.range(s.audio,aligned,minOf(CATALOG_BLOCK.toLong(),size-aligned).toInt())
                        if(part.total!=size)throw CatalogFailure("The stream changed on the provider.")
                        offset=aligned;data=part.bytes
                    }
                    val start=(pos-offset).toInt()
                    val n=minOf(count,dest.size,data.size-start)
                    if(n<=0)throw CatalogFailure("Stream interrupted.")
                    data.copyInto(dest,0,start,start+n)
                    return n
                }catch(_:Exception){throw ErrnoException("read",OsConstants.EIO)}
            }
            override fun onRelease(){data=ByteArray(0);worker.quitSafely()}
        }
        try {
            return (c.getSystemService(Context.STORAGE_SERVICE) as StorageManager)
                .openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_ONLY,cb,Handler(worker.looper))
        }catch(e:Exception){worker.quitSafely();throw e}
    }
    override fun insert(uri:Uri,values:ContentValues?):Uri?=throw UnsupportedOperationException()
    override fun delete(uri:Uri,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun update(uri:Uri,values:ContentValues?,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
}
