package dev.magictiles.android.sources

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document as Doc
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.flow.first
import org.json.JSONObject
import java.util.UUID

internal data class CloudSlot(val id:String,val name:String,val kind:String,val endpoint:String,val region:String="")
internal data class CloudEntry(val key:String,val name:String,val size:Long,val folder:Boolean=false,val rev:String="")
internal data class IndexedAudio(val id:String,val slot:String,val entry:CloudEntry,val uri:String)
internal data class CloudPinTarget(val slot:CloudSlot,val audio:IndexedAudio,val pinned:Boolean,val canKeep:Boolean)
internal val audioExtensions=setOf("mp3","mp4","m4a","aac","flac","alac","wav","aiff","aif","caf","m4b","ogg","opus","amr")
internal fun stableId(slot:String,key:String)="cloud-"+UUID.nameUUIDFromBytes((slot+"|"+key).toByteArray(Charsets.UTF_8)).toString()
internal fun audioName(s:String)=s.substringAfterLast('.', "").lowercase() in audioExtensions

internal class CloudStore private constructor(private val ctx:Context):SQLiteOpenHelper(ctx,"cloud-index-v1.db",null,1) {
    val appContext:Context get()=ctx
    val vault=DeviceVault(ctx);private val res=ctx.contentResolver;private val scanMutex=Mutex();private val credentialLock=Any()
    private val pinMutex=Mutex()
    override fun onCreate(db:SQLiteDatabase){db.execSQL("CREATE TABLE slots(id TEXT PRIMARY KEY,name TEXT NOT NULL,kind TEXT NOT NULL,endpoint TEXT NOT NULL,region TEXT NOT NULL)")
        db.execSQL("CREATE TABLE audio(id TEXT PRIMARY KEY,slot TEXT NOT NULL,locator TEXT NOT NULL,name TEXT NOT NULL,size INTEGER,revision TEXT,scan TEXT NOT NULL)")
        db.execSQL("CREATE INDEX audio_slot ON audio(slot)")}
    override fun onUpgrade(db:SQLiteDatabase, oldVersion:Int,newVersion:Int)=Unit
    fun slots():List<CloudSlot> = readableDatabase.rawQuery("SELECT id,name,kind,endpoint,region FROM slots ORDER BY name",null).use{c->buildList{while(c.moveToNext())add(CloudSlot(c.getString(0),c.getString(1),c.getString(2),c.getString(3),c.getString(4)))}}
    fun slot(id:String):CloudSlot?=readableDatabase.rawQuery("SELECT id,name,kind,endpoint,region FROM slots WHERE id=?",arrayOf(id)).use{c->
        if(c.moveToNext())CloudSlot(c.getString(0),c.getString(1),c.getString(2),c.getString(3),c.getString(4)) else null
    }
    fun connect(name:String,kind:String,endpoint:String,region:String="",secret:JSONObject?=null):CloudSlot{
        require(name.isNotBlank()&&name.length<=120){"Enter a short account name"}
        val s=CloudSlot(UUID.randomUUID().toString(),name.trim(),kind,endpoint,region)
        when(kind){
            "Files"->{val tree=Uri.parse(endpoint);require(tree.scheme=="content" && DocumentsContract.isTreeUri(tree)){"Select a folder"};res.takePersistableUriPermission(tree,Intent.FLAG_GRANT_READ_URI_PERMISSION)}
            "WebDAV","Nextcloud","S3 / R2"->{CloudTransport.endpoint(endpoint);require(secret!=null && secret.optString("user").isNotBlank() && secret.optString("password").isNotBlank()){"Enter both credentials"}}
            "MEGA"->{MegaCloud.requireAvailable();require(secret!=null)}
            "Dropbox","Yandex Disk","Google Drive"->require(secret!=null)
            else->error("Unsupported cloud service")
        }
        try {
            if(secret!=null)vault.put(s.id,secret.toString())
            writableDatabase.insertOrThrow("slots",null,ContentValues().apply{put("id",s.id);put("name",s.name);put("kind",kind);put("endpoint",s.endpoint);put("region",s.region)})
        }catch(e:Exception){vault.remove(s.id);throw e}
        return s
    }
    fun forget(s:CloudSlot){
        synchronized(credentialLock){
            writableDatabase.beginTransaction()
            try{writableDatabase.delete("audio","slot=?",arrayOf(s.id));writableDatabase.delete("slots","id=?",arrayOf(s.id));writableDatabase.setTransactionSuccessful()}finally{writableDatabase.endTransaction()}
            vault.remove(s.id)
        }
        if(s.kind=="MEGA")runCatching{MegaCloud.forget(this,s)}
        if(s.kind=="Files"&&slots().none{it.kind=="Files"&&it.endpoint==s.endpoint}) {
            val current=res.persistedUriPermissions.firstOrNull{it.uri==Uri.parse(s.endpoint)}
            val flags=(if(current?.isReadPermission==true)Intent.FLAG_GRANT_READ_URI_PERMISSION else 0) or (if(current?.isWritePermission==true)Intent.FLAG_GRANT_WRITE_URI_PERMISSION else 0)
            if(flags!=0)runCatching{res.releasePersistableUriPermission(Uri.parse(s.endpoint),flags)}
        }
    }
    /** A slow token exchange or refresh cannot resurrect a removed slot or overwrite newer credentials. */
    fun replaceOAuthSecret(slot:CloudSlot,previous:String?,replacement:String,allowWrite:Boolean?=null)=synchronized(credentialLock){
        require(this.slot(slot.id)==slot && vault.get(slot.id)==previous){"The cloud source changed. Check this account and try again."}
        if(allowWrite==false)disableWrite(slot)
        vault.put(slot.id,replacement)
        if(allowWrite==true)enableWrite(slot)
        if(allowWrite!=null)setProblem(slot,"")
    }
    private val prefs=ctx.getSharedPreferences("cloud-options",Context.MODE_PRIVATE)
    fun roots(s:CloudSlot):Set<String> = prefs.getStringSet(s.id+".folders",emptySet()).orEmpty().toSet()
    fun setRoots(s:CloudSlot,roots:Set<String>){require(roots.size<=128);prefs.edit().putStringSet(s.id+".folders",roots.toSet()).apply()}
    fun flag(s:CloudSlot,key:String)=prefs.getBoolean(s.id+"."+key,false)
    fun setFlag(s:CloudSlot,key:String,on:Boolean){prefs.edit().putBoolean(s.id+"."+key,on).apply()}
    fun due(s:CloudSlot,key:String,interval:Long):Boolean=System.currentTimeMillis()-prefs.getLong(s.id+".last."+key,0)>interval
    fun checked(s:CloudSlot,key:String){prefs.edit().putLong(s.id+".last."+key,System.currentTimeMillis()).apply()}
    fun problem(s:CloudSlot):String=if(s.kind=="MEGA"&&!MegaCloud.available)MegaCloud.unavailableReason
        else prefs.getString(s.id+".problem","").orEmpty()
    fun setProblem(s:CloudSlot,error:String){prefs.edit().putString(s.id+".problem",error.take(250)).apply()}
    fun root(s:CloudSlot):String=if(s.kind=="Files")DocumentsContract.getTreeDocumentId(Uri.parse(s.endpoint)) else CloudTransport(this,s).use{it.root()}
    fun children(s:CloudSlot,key:String):List<CloudEntry> =if(s.kind=="Files")systemChildren(Uri.parse(s.endpoint),key) else CloudTransport(this,s).use{it.children(key)}
    fun enableWrite(s:CloudSlot){
        if(s.kind=="MEGA")MegaCloud.requireAvailable()
        if(s.kind=="Files")res.takePersistableUriPermission(Uri.parse(s.endpoint),Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        else if(s.kind in setOf("Google Drive","Dropbox","Yandex Disk")){
            val data=JSONObject(vault.get(s.id)?:error("Reconnect this account"));require(data.optBoolean("write")){"Authorize backup write access for this account first"}
        }
        setFlag(s,"write",true)
    }
    fun disableWrite(s:CloudSlot){if(s.kind=="Files"&&slots().none{it.id!=s.id&&it.endpoint==s.endpoint&&it.kind=="Files"&&flag(it,"write")}){
            runCatching{res.releasePersistableUriPermission(Uri.parse(s.endpoint),Intent.FLAG_GRANT_WRITE_URI_PERMISSION)}
        };setFlag(s,"write",false);setFlag(s,"autoBackup",false);setFlag(s,"sync",false)}
    private fun toAudio(id:String,slot:String,locator:String,name:String,size:Long,rev:String):IndexedAudio{
        val uri=Uri.Builder().scheme("content").authority(ctx.packageName+".cloud").appendPath("track").appendPath(id).build().toString()
        return IndexedAudio(id,slot,CloudEntry(locator,name,size,false,rev),uri)
    }
    fun byId(id:String):IndexedAudio?=readableDatabase.rawQuery("SELECT id,slot,locator,name,size,revision FROM audio WHERE id=?",arrayOf(id)).use{c->
        if(c.moveToFirst())toAudio(c.getString(0),c.getString(1),c.getString(2),c.getString(3),c.getLong(4),c.getString(5)) else null}
    fun tracks(s:CloudSlot):List<Track> = readableDatabase.rawQuery("SELECT id,locator,name,size,revision FROM audio WHERE slot=? ORDER BY name COLLATE NOCASE",arrayOf(s.id)).use{c->
        buildList {while(c.moveToNext()){val a=toAudio(c.getString(0),s.id,c.getString(1),c.getString(2),c.getLong(3),c.getString(4));add(asTrack(a,s))}}}
    private fun asTrack(a:IndexedAudio,s:CloudSlot)=Track(id=a.id,title=a.entry.name.substringBeforeLast('.'),artist="",album=s.name,
        uri=if(s.kind=="Files" && pinned(a)==null)a.entry.key else a.uri)
    internal fun systemChildren(tree:Uri,id:String):List<CloudEntry>{
        val uri=DocumentsContract.buildChildDocumentsUriUsingTree(tree,id)
        return res.query(uri,arrayOf(Doc.COLUMN_DOCUMENT_ID,Doc.COLUMN_DISPLAY_NAME,Doc.COLUMN_MIME_TYPE,Doc.COLUMN_SIZE,Doc.COLUMN_LAST_MODIFIED),null,null,null)?.use{c->
            buildList{while(c.moveToNext()){val key=c.getString(0)?:continue;val folder=c.getString(2)==Doc.MIME_TYPE_DIR
                add(CloudEntry(if(folder)key else DocumentsContract.buildDocumentUriUsingTree(tree,key).toString(),c.getString(1).orEmpty(),if(c.isNull(3))-1 else c.getLong(3),folder,c.getLong(4).toString()))
                require(size<=50000){"Folder exceeds scanning limit"}
            }}
        }?:error("The folder is unavailable. Reconnect its provider.")
    }
    suspend fun scan(s:CloudSlot,progress:(Int)->Unit)=withContext(Dispatchers.IO){scanMutex.withLock{
        val generation=UUID.randomUUID().toString()
        val tree=if(s.kind=="Files") Uri.parse(s.endpoint) else null
        val transport=if(tree==null) CloudTransport(this@CloudStore,s) else null
        val first=if(tree!=null)DocumentsContract.getTreeDocumentId(tree) else transport!!.root()
        val queue=ArrayDeque<String>().apply{addAll(roots(s).ifEmpty{setOf(first)})};val seen=HashSet<String>();val entries=ArrayList<CloudEntry>()
        try{while(queue.isNotEmpty()){
            ensureActive();val key=queue.removeFirst();if(!seen.add(key))continue
            val list=if(tree!=null)systemChildren(tree,key) else transport!!.children(key)
            list.forEach{if(it.folder)queue.add(it.key) else if(audioName(it.name))entries.add(it)}
            require(seen.size+entries.size+queue.size<=50000){"This folder is too large; choose a smaller music folder"}
            progress(entries.size)
        }} finally {transport?.close()}
        ensureActive();require(slot(s.id)!=null){"Account disconnected"}
        writableDatabase.beginTransaction()
        try {
            entries.forEach{a->writableDatabase.insertWithOnConflict("audio",null,ContentValues().apply{put("id",stableId(s.id,a.key));put("slot",s.id);put("locator",a.key);put("name",a.name);put("size",a.size);put("revision",a.rev);put("scan",generation)},SQLiteDatabase.CONFLICT_REPLACE)}
            writableDatabase.delete("audio","slot=? AND scan<>?",arrayOf(s.id,generation));writableDatabase.setTransactionSuccessful()
        } finally {writableDatabase.endTransaction()}
        val lib=LibraryStore.get(ctx);val old=lib.observeTracks().first().associateBy{it.id}
        val out=tracks(s).map{fresh->old[fresh.id]?.copy(uri=fresh.uri)?:fresh};lib.upsert(out);lib.setOrigins(out.map{it.id},"Cloud");out
    }}
    internal fun pinPath(a:IndexedAudio):java.io.File {
        val key=UUID.nameUUIDFromBytes((a.id+"|"+a.entry.rev+"|"+a.entry.size).toByteArray(Charsets.UTF_8))
        return java.io.File(java.io.File(ctx.noBackupFilesDir,"cloud-pins"),key.toString())
    }
    fun pinned(a:IndexedAudio):java.io.File? = pinPath(a).takeIf{it.isFile&&it.length()>0&&(a.entry.size<=0||it.length()==a.entry.size)}
    /** Metadata-only capability discovery. Never touch the provider to build a row menu. */
    suspend fun libraryPinTarget(track:Track):CloudPinTarget?=withContext(Dispatchers.IO){
        val a=byId(track.id)?:return@withContext null
        val owner=slot(a.slot)?:return@withContext null
        if(owner.kind=="MEGA"&&!MegaCloud.available)return@withContext null
        if(track.uri!=a.uri&&!(owner.kind=="Files"&&track.uri==a.entry.key))return@withContext null
        CloudPinTarget(owner,a,pinned(a)!=null,a.entry.size in 1..(8L shl 30))
    }
    private suspend fun rebindPin(s:CloudSlot,a:IndexedAudio,kept:Boolean) {
        if(s.kind!="Files")return
        val library=LibraryStore.get(ctx)
        if(kept)library.rebindCloudLocator(a.id,a.entry.key,a.uri)
        else library.rebindCloudLocator(a.id,a.uri,a.entry.key)
    }

    suspend fun keepOffline(s:CloudSlot,id:String)=withContext(Dispatchers.IO){pinMutex.withLock{
        val a=byId(id)?:error("Track not found")
        require(s.id==a.slot&&slot(s.id)==s){"This cloud source changed"}
        if(pinned(a)!=null){rebindPin(s,a,true);return@withLock}
        val target=pinPath(a);target.parentFile!!.mkdirs()
        require(a.entry.size in 1..(8L shl 30) && a.entry.size+64L*1024*1024<target.parentFile!!.usableSpace){"File is too large or storage is full"}
        val stage=java.io.File.createTempFile("pin-",".part",target.parentFile)
        try{
            stage.outputStream().buffered().use{out->
                if(s.kind=="Files") {
                    (res.openInputStream(Uri.parse(a.entry.key))?:error("Folder is unavailable")).use{input->
                        val buf=ByteArray(65536);var count=0L
                        while(true){ensureActive();val n=input.read(buf);if(n<0)break;count+=n;require(count<=a.entry.size);out.write(buf,0,n)}
                    }
                } else CloudTransport(this@CloudStore,s).use{remote->
                    var pos=0L;while(pos<a.entry.size){ensureActive();val bytes=remote.read(a.entry,pos,minOf(524288L,a.entry.size-pos).toInt());require(bytes.isNotEmpty());out.write(bytes);pos+=bytes.size}
                }
            };ensureActive()
            require(stage.length()==a.entry.size && byId(id)==a && slot(s.id)==s){"Source changed; scan again"}
            require(stage.renameTo(target)){"Could not save offline copy"}
            rebindPin(s,a,true)
        }finally{stage.delete()}
    }}
    suspend fun releaseOffline(s:CloudSlot,id:String)=withContext(Dispatchers.IO){pinMutex.withLock{
        val a=byId(id)?:error("Track unavailable")
        require(a.slot==s.id&&slot(s.id)==s){"This cloud source changed"}
        if(pinned(a)==null)return@withLock
        if(s.kind=="Files"){res.openInputStream(Uri.parse(a.entry.key))?.use{require(it.read()>=0)}?:error("Folder unavailable; copy retained")}
        else CloudTransport(this@CloudStore,s).use{require(it.read(a.entry,0,1).isNotEmpty()){"Cloud unavailable; copy retained"}}
        ensureActive()
        require(byId(id)==a && slot(s.id)==s){"Source changed; offline copy retained"}
        require(pinPath(a).delete()){"Offline copy could not be released"}
        rebindPin(s,a,false)
    }}
    companion object {@Volatile private var instance:CloudStore?=null;fun get(c:Context)=instance?:synchronized(this){instance?:CloudStore(c.applicationContext).also{instance=it}}}
}
