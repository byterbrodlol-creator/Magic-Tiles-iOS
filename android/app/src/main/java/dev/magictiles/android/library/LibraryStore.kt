package dev.magictiles.android.library

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.net.Uri
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

data class LibraryPlaylist(val id: Long, val name: String, val trackIds: List<String>, val folderId: Long? = null, val sourceKey:String? = null) {
    val isAlbum:Boolean get() = sourceKey?.let{it.startsWith("telegram:album:") || it.startsWith("spotify:album:") || it.startsWith("album:")} == true
}
data class LibraryOrigin(val origin:String,val credit:String?)
data class PlaylistFolder(val id: Long, val name: String, val parentId: Long?)
private fun Cursor.stringAt(i: Int) = if (isNull(i)) null else getString(i)
private fun Cursor.longAt(i: Int) = if (isNull(i)) null else getLong(i)
private inline fun <T> Cursor.rows(read: Cursor.() -> T): List<T> = use { cursor -> buildList { while (cursor.moveToNext()) add(cursor.read()) } }

class LibraryStore private constructor(private val context: Context) {
    companion object {
        @Volatile private var instance: LibraryStore? = null
        fun get(context: Context): LibraryStore = instance ?: synchronized(this) {
            instance ?: LibraryStore(context.applicationContext).also { instance = it }
        }
    }

    private val helper = object : SQLiteOpenHelper(context, "music-library.db", null, 4) {
        override fun onConfigure(db: SQLiteDatabase) { db.setForeignKeyConstraintsEnabled(true) }
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("""CREATE TABLE tracks(id TEXT PRIMARY KEY NOT NULL,title TEXT NOT NULL,artist TEXT NOT NULL,
                album TEXT NOT NULL,uri TEXT NOT NULL,duration INTEGER NOT NULL,art TEXT,genre TEXT NOT NULL,year INTEGER NOT NULL,
                favorite INTEGER NOT NULL DEFAULT 0,lyrics TEXT,added INTEGER NOT NULL,position INTEGER NOT NULL,
                managed INTEGER NOT NULL DEFAULT 0,customArt TEXT,motion TEXT)""")
            db.execSQL("CREATE TABLE sources(track TEXT PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, origin TEXT NOT NULL,credit TEXT)")
            db.execSQL("CREATE TABLE spectrum_track(track TEXT PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,state TEXT NOT NULL)")
            db.execSQL("CREATE INDEX track_order ON tracks(position,id)")
            db.execSQL("CREATE TABLE folders(id INTEGER PRIMARY KEY,name TEXT NOT NULL,parent INTEGER REFERENCES folders(id) ON DELETE SET NULL)")
            db.execSQL("CREATE TABLE lists(id INTEGER PRIMARY KEY,name TEXT NOT NULL,source TEXT UNIQUE,folder INTEGER REFERENCES folders(id) ON DELETE SET NULL)")
            db.execSQL("CREATE TABLE entries(list INTEGER NOT NULL REFERENCES lists(id) ON DELETE CASCADE,track TEXT NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,position INTEGER NOT NULL,PRIMARY KEY(list,track))")
            db.execSQL("CREATE INDEX list_order ON entries(list,position)")
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            require(oldVersion in 1..3 && newVersion==4)
            if(oldVersion<2)db.execSQL("CREATE TABLE sources(track TEXT PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, origin TEXT NOT NULL,credit TEXT)")
            if(oldVersion<3)db.execSQL("ALTER TABLE tracks ADD COLUMN motion TEXT")
            db.execSQL("CREATE TABLE spectrum_track(track TEXT PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,state TEXT NOT NULL)")
        }
    }
    private val revision = MutableStateFlow(0L)
    private val lock = Mutex()
    private suspend fun <T> read(block: SQLiteDatabase.() -> T): T = withContext(Dispatchers.IO) { helper.readableDatabase.block() }
    private suspend fun <T> write(block: SQLiteDatabase.() -> T): T = withContext(Dispatchers.IO) {
        lock.withLock {
            val db = helper.writableDatabase
            db.beginTransaction()
            val result = try { db.block().also { db.setTransactionSuccessful() } } finally { db.endTransaction() }
            revision.value = revision.value + 1
            result
        }
    }
    private val projection = "id,title,artist,album,uri,duration,COALESCE(customArt,art),genre,year"
    private fun Cursor.track() = Track(id=getString(0), title=getString(1), artist=getString(2), album=getString(3), uri=getString(4),
        durationMs=getLong(5), artworkUri=stringAt(6), genre=getString(7), year=getInt(8))
    private fun SQLiteDatabase.existing(id: String): Track? = rawQuery("SELECT $projection FROM tracks WHERE id=?",arrayOf(id)).use { if (it.moveToFirst()) it.track() else null }
    suspend fun findTrack(id: String): Track? = read { existing(id) }
    fun observeTracks(): Flow<List<Track>> = revision.map { read { rawQuery("SELECT $projection FROM tracks ORDER BY position,id",null).rows { track() } } }.distinctUntilChanged()
    fun observeFavorites(): Flow<Set<String>> = revision.map { read { rawQuery("SELECT id FROM tracks WHERE favorite=1",null).rows { getString(0) }.toSet() } }.distinctUntilChanged()
    fun observePlaylists(): Flow<List<LibraryPlaylist>> = revision.map { read {
        val members = rawQuery("SELECT list,track FROM entries ORDER BY list,position",null).rows { getLong(0) to getString(1) }.groupBy({it.first},{it.second})
        rawQuery("SELECT id,name,folder,source FROM lists ORDER BY name COLLATE NOCASE,id",null).rows { LibraryPlaylist(getLong(0),getString(1),members[getLong(0)].orEmpty(),longAt(2),stringAt(3)) }
    } }.distinctUntilChanged()
    fun observeFolders(): Flow<List<PlaylistFolder>> = revision.map { read { rawQuery("SELECT id,name,parent FROM folders ORDER BY name COLLATE NOCASE,id",null).rows { PlaylistFolder(getLong(0),getString(1),longAt(2)) } } }.distinctUntilChanged()
    fun observeAdded(): Flow<Map<String,Long>> = revision.map { read { rawQuery("SELECT id,added FROM tracks",null).rows { getString(0) to getLong(1) }.toMap() } }.distinctUntilChanged()

    private fun SQLiteDatabase.save(t: Track, managed: Boolean) {
        require(t.id.isNotBlank() && t.uri.isNotBlank())
        val values = ContentValues().apply {
            put("title", t.title); put("artist", t.artist); put("album", t.album); put("uri", t.uri); put("duration", t.durationMs)
            put("art", t.artworkUri); put("genre",t.genre); put("year",t.year)
        }
        if (update("tracks",values,"id=?",arrayOf(t.id)) > 0) return
        val order = rawQuery("SELECT COALESCE(MAX(position),-1)+1 FROM tracks",null).use { it.moveToFirst();it.getLong(0) }
        values.put("id",t.id);values.put("added",System.currentTimeMillis());values.put("position",order);values.put("managed",if(managed) 1 else 0)
        insertOrThrow("tracks",null,values)
    }
    suspend fun upsert(tracks: List<Track>) = write { tracks.forEach { save(it,false) } }
    suspend fun importFile(uri: Uri): Track = importFile(uri,null)
    suspend fun importFile(uri: Uri, displayName: String?): Track = importAudio(uri,displayName,null)
    /** Content validation still uses Android's decoder; saved user edits win on duplicates. */
    internal suspend fun importVerifiedFile(uri:Uri,displayName:String,title:String,artist:String,durationMs:Long):Track =
        importAudio(uri,displayName,VerifiedAudioLabel(title,artist,durationMs))
    /** Wave commits the owned copy, non-destructive source attribution and first favorite in one transaction. */
    internal suspend fun importWavePreview(uri:Uri,displayName:String,title:String,artist:String,durationMs:Long,
        favorite:Boolean,authorized:()->Boolean):Track =
        importAudio(uri,displayName,VerifiedAudioLabel(title,artist,durationMs),WaveImport(favorite,authorized))
    private data class WaveImport(val favorite:Boolean,val authorized:()->Boolean)
    private fun SQLiteDatabase.completeWaveImport(id:String,wave:WaveImport?){
        if(wave==null)return
        require(wave.authorized())
        // Never overwrite an existing origin, especially a rights-restricted Archive/Online copy.
        execSQL("INSERT OR IGNORE INTO sources(track,origin) VALUES(?,'Telegram')",arrayOf(id))
        if(wave.favorite)execSQL("UPDATE tracks SET favorite=1 WHERE id=?",arrayOf(id))
        require(wave.authorized())
    }
    internal suspend fun toggleWaveFavorite(id:String,authorized:()->Boolean):Boolean=write{
        require(authorized())
        if(existing(id)==null)return@write false
        execSQL("UPDATE tracks SET favorite=1-favorite WHERE id=?",arrayOf(id))
        require(authorized());true
    }
    /** A Files pin is a locator switch, not a rescan or a metadata replacement. */
    internal suspend fun rebindCloudLocator(id:String,from:String,to:String):Boolean=write{
        require(id.startsWith("cloud-")&&Uri.parse(from).scheme=="content"&&Uri.parse(to).scheme=="content")
        update("tracks",ContentValues().apply{put("uri",to)},"id=? AND uri=?",arrayOf(id,from))>0
    }
    private data class VerifiedAudioLabel(val title:String,val artist:String,val durationMs:Long)
    private suspend fun importAudio(uri:Uri,displayName:String?,verified:VerifiedAudioLabel?,wave:WaveImport?=null):Track = withContext(Dispatchers.IO){
        if(wave!=null)require(wave.authorized())
        val file = stageAudio(context,uri,displayName)
        try {
            write {
                if(wave!=null)require(wave.authorized())
                val prior=existing(file.id)
                if(prior!=null) {
                    val u=Uri.parse(prior.uri)
                    val path=u.path?.let{File(it).canonicalFile}
                    val repair=u.scheme=="file" && path!=null && path.parentFile==mediaFolder(context).canonicalFile && !path.isFile
                    if(!repair){completeWaveImport(prior.id,wave);return@write prior}
                }
                // Validate and read metadata before moving any file into the managed library.
                val (decoded, cover, embeddedLyrics) = file.readMetadata()
                val track=if(verified==null)decoded else {
                    require(verified.title.isNotBlank()&&verified.artist.isNotBlank()&&
                        verified.durationMs in 1..3_600_000L&&decoded.durationMs>0&&
                        kotlin.math.abs(decoded.durationMs-verified.durationMs)<=12_000){"Downloaded recording does not match the catalog duration"}
                    decoded.copy(title=verified.title,artist=verified.artist)
                }
                val target = file.target
                try {
                    check(file.staged.renameTo(target)) { "Could not save audio on this device" }
                    val art = cover?.let { bytes -> runCatching { file.artwork.writeBytes(bytes); Uri.fromFile(file.artwork).toString() }.getOrNull() }
                    val imported=if(prior==null)track.copy(artworkUri=art).also{
                        save(it,true)
                        if(embeddedLyrics!=null)execSQL("UPDATE tracks SET lyrics=? WHERE id=?",arrayOf(embeddedLyrics,it.id))
                    } else {
                        execSQL("UPDATE tracks SET managed=1,uri=?,duration=?,art=COALESCE(art,?),lyrics=COALESCE(lyrics,?) WHERE id=?",
                            arrayOf(track.uri,track.durationMs,art,embeddedLyrics,prior.id))
                        existing(prior.id)!!
                    }
                    completeWaveImport(imported.id,wave)
                    imported
                } catch (e: Throwable) { target.delete(); file.artwork.delete(); throw e }
            }
        } finally { file.staged.delete() }
    }
    suspend fun setOrigin(id:String,origin:String,credit:String?=null) = write {
        require(origin in setOf("Telegram","Online","Archive","Cloud","Local"))
        execSQL("INSERT OR REPLACE INTO sources(track,origin,credit) VALUES(?,?,?)",arrayOf(id,origin,credit?.take(8000)))
    }
    suspend fun setOrigins(ids:List<String>,origin:String)=write {
        require(origin in setOf("Telegram","Online","Archive","Cloud","Local"))
        compileStatement("INSERT OR REPLACE INTO sources(track,origin,credit) SELECT id,?,(SELECT credit FROM sources WHERE track=t.id) FROM tracks t WHERE id=?").use{statement->
            statement.bindString(1,origin);ids.forEach{id->statement.bindString(2,id);statement.executeInsert()}
        }
    }
    fun observeOrigins():Flow<Map<String,LibraryOrigin>> = revision.map{read{
        rawQuery("SELECT track,origin,credit FROM sources",null).rows{getString(0) to LibraryOrigin(getString(1),stringAt(2))}.toMap()
    }}.distinctUntilChanged()
    suspend fun origin(id:String):LibraryOrigin?=read{rawQuery("SELECT origin,credit FROM sources WHERE track=?",arrayOf(id)).use{if(it.moveToFirst()) LibraryOrigin(it.getString(0),it.stringAt(1)) else null}}
    /** A catalog download permission is not permission to redistribute the bytes in VION or a room. */
    internal suspend fun requireShareableAudio(id:String) {
        require(!id.startsWith("catalog-temp:") && origin(id)?.origin !in setOf("Online","Archive")) {
            "This catalog source can be played locally, but cannot be sent through this app. Share its official page instead."
        }
    }
    suspend fun setFavorite(id:String,value:Boolean)=write { execSQL("UPDATE tracks SET favorite=? WHERE id=?",arrayOf(if(value)1 else 0,id)) }
    suspend fun toggleFavorite(trackId: String) = write { execSQL("UPDATE tracks SET favorite=1-favorite WHERE id=?",arrayOf(trackId)) }
    suspend fun lyrics(trackId: String): String? = read { rawQuery("SELECT lyrics FROM tracks WHERE id=?",arrayOf(trackId)).use { if(it.moveToFirst()) it.stringAt(0) else null } }
    internal fun observeLyrics(trackId:String):Flow<String?> = revision.map{lyrics(trackId)}.distinctUntilChanged()
    suspend fun setLyrics(trackId: String,text: String?) = write { execSQL("UPDATE tracks SET lyrics=? WHERE id=?",arrayOf(text,trackId)) }
    fun observeMotionCover(trackId:String):Flow<String?> = revision.map{read{
        rawQuery("SELECT motion FROM tracks WHERE id=?",arrayOf(trackId)).use{if(it.moveToFirst())it.stringAt(0) else null}
    }}.distinctUntilChanged()
    private fun discardManaged(paths:List<String>,folder:File){
        paths.forEach{item->val u=Uri.parse(item);if(u.scheme=="file")u.path?.let{File(it)}?.takeIf{it.canonicalFile.parentFile==folder.canonicalFile}?.delete()}
    }
    suspend fun setMotionCover(trackId:String,uri:Uri)=withContext(Dispatchers.IO){
        val pair=prepareMotion(context,uri)
        val old=try{write{
            val previous=rawQuery("SELECT customArt,motion FROM tracks WHERE id=?",arrayOf(trackId)).use{require(it.moveToFirst());listOfNotNull(it.stringAt(0),it.stringAt(1))}
            execSQL("UPDATE tracks SET customArt=?,motion=? WHERE id=?",arrayOf(Uri.fromFile(pair.jpeg).toString(),Uri.fromFile(pair.movie).toString(),trackId));previous
        }}catch(e:Throwable){pair.jpeg.delete();pair.movie.delete();throw e}
        discardManaged(old,mediaFolder(context))
    }
    suspend fun setCover(trackId:String, uri:Uri?)=withContext(Dispatchers.IO){
        val folder=mediaFolder(context)
        val newFile=uri?.let{
            require(it.scheme=="content" || it.scheme=="file")
            val data=context.contentResolver.openInputStream(it)?.use{stream->
                val out=java.io.ByteArrayOutputStream(); val buf=ByteArray(8192)
                while(true){val n=stream.read(buf);if(n<0)break;require(out.size()+n<=16*1024*1024){"Cover exceeds 16 MiB"};out.write(buf,0,n)}
                thumbnail(out.toByteArray())?:error("Unsupported image")
            }?:error("Could not read the selected cover")
            File.createTempFile("custom-cover-",".jpg",folder).apply{try{writeBytes(data)}catch(e:Throwable){delete();throw e}}
        }
        try {
            val old=write {
                val previous=rawQuery("SELECT customArt,motion FROM tracks WHERE id=?",arrayOf(trackId)).use{require(it.moveToFirst());listOfNotNull(it.stringAt(0),it.stringAt(1))}
                execSQL("UPDATE tracks SET customArt=?,motion=NULL WHERE id=?",arrayOf(newFile?.let{Uri.fromFile(it).toString()},trackId));previous
            }
            discardManaged(old,folder)
        }catch(e:Throwable){newFile?.delete();throw e}
        Unit
    }
    suspend fun edit(trackId: String,title: String,artist: String,album: String,genre: String,year: Int,lyrics: String?) = write {
        require(title.isNotBlank());execSQL("UPDATE tracks SET title=?,artist=?,album=?,genre=?,year=?,lyrics=? WHERE id=?",
            arrayOf(title.trim(),artist.trim().ifEmpty{"Unknown artist"},album.trim(),genre.trim(),year,lyrics,trackId))
    }
    private fun SQLiteDatabase.members(id: Long,ids: List<String>,clear: Boolean=false) {
        val key = arrayOf(id.toString())
        if(clear) delete("entries","list=?",key)
        var order = rawQuery("SELECT COALESCE(MAX(position),-1)+1 FROM entries WHERE list=?",key).use { it.moveToFirst();it.getLong(0) }
        ids.distinct().forEach { track ->
            execSQL("INSERT OR IGNORE INTO entries(list,track,position) SELECT ?,id,? FROM tracks WHERE id=?",arrayOf(id,order++,track))
        }
    }
    suspend fun savePlaylist(name: String,trackIds: List<String>): Long = write {
        val id = insertOrThrow("lists",null,ContentValues().apply{put("name",validName(name))})
        members(id,trackIds); id
    }
    suspend fun upsertCollection(sourceKey: String,name: String,trackIds: List<String>): Long = write {
        require(sourceKey.isNotBlank())
        val existing = rawQuery("SELECT id FROM lists WHERE source=?",arrayOf(sourceKey)).use { if(it.moveToFirst()) it.getLong(0) else null }
        val id = existing ?: insertOrThrow("lists",null,ContentValues().apply{put("name",validName(name));put("source",sourceKey)})
        val old = rawQuery("SELECT track FROM entries WHERE list=? ORDER BY position",arrayOf(id.toString())).rows {getString(0)}
        members(id,trackIds+old,clear=true); id
    }
    suspend fun replaceCollection(sourceKey:String,name:String,trackIds:List<String>):Long=write {
        require(sourceKey.isNotBlank())
        val key=arrayOf(sourceKey)
        val prior=rawQuery("SELECT id FROM lists WHERE source=?",key).use{if(it.moveToFirst())it.getLong(0) else null}
        val id=prior?:insertOrThrow("lists",null,ContentValues().apply{put("source",sourceKey);put("name",validName(name))})
        if(prior!=null)execSQL("UPDATE lists SET name=? WHERE id=?",arrayOf(validName(name),id))
        members(id,trackIds,clear=true);id
    }
    /** Restore by stable archive identity, not title. Existing native list/folder IDs are retained. */
    internal suspend fun restoreCollection(sourceKey:String, knownId:Long?, name:String, ids:List<String>, exact:Boolean):Long=write {
        val bySource=rawQuery("SELECT id FROM lists WHERE source=?",arrayOf(sourceKey)).use{if(it.moveToFirst())it.getLong(0) else null}
        val byId=knownId?.let{id->rawQuery("SELECT id FROM lists WHERE id=?",arrayOf(id.toString())).use{if(it.moveToFirst())it.getLong(0) else null}}
        val id=bySource?:byId?:insertOrThrow("lists",null,ContentValues().apply{put("source",sourceKey);put("name",validName(name))})
        val old=if(exact)emptyList() else rawQuery("SELECT track FROM entries WHERE list=? ORDER BY position",arrayOf(id.toString())).rows{getString(0)}
        if(exact)execSQL("UPDATE lists SET name=? WHERE id=?",arrayOf(validName(name),id))
        members(id,ids+old,clear=true)
        id
    }
    internal data class ReplicaTrack(val track:Track,val added:Long?,val favorite:Boolean,val lyrics:String?,val portable:String?,val origin:LibraryOrigin?)
    internal data class ReplicaList(val key:String,val knownId:Long?,val name:String,val trackIds:List<String>)
    /** Metadata and removals from one verified replica commit together; audio on disk is never deleted. */
    internal suspend fun applyReplica(
        tracks:List<ReplicaTrack>,lists:List<ReplicaList>,removeTracks:Set<String>,removeLists:Set<Long>
    ):List<Long> = write {
        for(row in tracks){
            val t=row.track
            val art=rawQuery("SELECT art FROM tracks WHERE id=?",arrayOf(t.id)).use{if(it.moveToFirst())it.stringAt(0) else null}
            save(t.copy(artworkUri=art),false)
            execSQL("UPDATE tracks SET added=COALESCE(?,added),favorite=?,lyrics=? WHERE id=?",
                arrayOf(row.added,if(row.favorite)1 else 0,row.lyrics,t.id))
            if (row.portable == null) {
                delete("spectrum_track", "track=?", arrayOf(t.id))
            } else {
                execSQL("INSERT OR REPLACE INTO spectrum_track VALUES(?,?)", arrayOf(t.id, row.portable))
            }
            row.origin?.let { execSQL("INSERT OR REPLACE INTO sources(track,origin,credit) VALUES(?,?,?)",arrayOf(t.id,it.origin,it.credit?.take(8000))) }
        }
        val ids=lists.map{row->
            val source=rawQuery("SELECT id FROM lists WHERE source=?",arrayOf(row.key)).use{if(it.moveToFirst())it.getLong(0) else null}
            val byId=row.knownId?.let{id->rawQuery("SELECT id FROM lists WHERE id=?",arrayOf(id.toString())).use{if(it.moveToFirst())it.getLong(0) else null}}
            val name=validName(row.name)
            val id=source?:byId?:insertOrThrow("lists",null,ContentValues().apply{put("source",row.key);put("name",name)})
            execSQL("UPDATE lists SET name=? WHERE id=?",arrayOf(name,id))
            members(id,row.trackIds,clear=true)
            id
        }
        // The same local content/source can have older alias IDs on a foreign device.
        // A tombstone for an old alias must never delete a live entity in this batch.
        for(id in removeTracks-tracks.map{it.track.id}.toSet())delete("tracks","id=?",arrayOf(id))
        for(id in removeLists-ids.toSet())delete("lists","id=?",arrayOf(id.toString()))
        ids
    }
    internal suspend fun restoreAdded(id:String,added:Long) = write {
        execSQL("UPDATE tracks SET added=? WHERE id=?",arrayOf(added,id))
    }
    internal suspend fun restorePortableTrack(id:String,value:String)=write {
        execSQL("INSERT OR REPLACE INTO spectrum_track VALUES(?,?)",arrayOf(id,value))
    }
    internal suspend fun portableTracks():Map<String,String> = read {
        rawQuery("SELECT track,state FROM spectrum_track",null).rows{getString(0) to getString(1)}.toMap()
    }
    internal suspend fun archiveLinks(trackId:String):ArchiveLibraryLinks?=read{
        val state=rawQuery("SELECT state FROM spectrum_track WHERE track=?",arrayOf(trackId))
            .use{if(it.moveToFirst())it.getString(0) else null} ?: return@read null
        val link=runCatching{org.json.JSONObject(state).optJSONObject("archiveCredit")}.getOrNull()?:return@read null
        archiveLibraryLinks(link.optString("details"),link.optString("license"))
    }
    internal suspend fun setArchiveCreditIfMissing(id:String,credit:String)=write {
        val old=rawQuery("SELECT state FROM spectrum_track WHERE track=?",arrayOf(id)).use{if(it.moveToFirst())it.getString(0) else null}
        val row=org.json.JSONObject(old?:"{}")
        if(row.isNull("archiveCredit")) {
            row.put("archiveCredit",org.json.JSONObject(credit)).put("sourceName","Internet Archive")
            execSQL("INSERT OR REPLACE INTO spectrum_track VALUES(?,?)",arrayOf(id,row.toString()))
        }
    }
    internal suspend fun storedArt(id:String):Pair<String?,String?> = read {
        rawQuery("SELECT art,customArt FROM tracks WHERE id=?",arrayOf(id)).use{if(it.moveToFirst())it.stringAt(0) to it.stringAt(1) else null to null}
    }
    /** The archive already verified content digest and image bounds; do not resize/recompress migrated art. */
    internal suspend fun restoreArt(id:String,cover:File?,custom:File?) = withContext(Dispatchers.IO) {
        val folder=mediaFolder(context)
        val incoming=mutableListOf<File>()
        fun durable(file:File?)=file?.let {
            val to=File.createTempFile("spectrum-cover-",".img",folder)
            incoming+=to
            file.copyTo(to,overwrite=true)
            Uri.fromFile(to).toString()
        }
        try {
            val art=durable(cover);val override=durable(custom)
            val previous=write {
                val old=rawQuery("SELECT art,customArt,motion FROM tracks WHERE id=?",arrayOf(id)).use{cursor->
                    require(cursor.moveToFirst())
                    listOfNotNull(cursor.stringAt(0).takeIf{art!=null},cursor.stringAt(1).takeIf{override!=null&&cursor.isNull(2)})
                }
                execSQL("UPDATE tracks SET art=COALESCE(?,art),customArt=CASE WHEN motion IS NULL THEN COALESCE(?,customArt) ELSE customArt END WHERE id=?",
                    arrayOf(art,override,id))
                old
            }
            // Only archive-managed custom/regular copies are replaced here. Do not remove other artwork owned by library importers.
            discardManaged(previous.filter{Uri.parse(it).lastPathSegment?.startsWith("spectrum-cover-")==true},folder)
            if(override!=null && storedArt(id).second!=override)incoming.last().delete()
        }catch(e:Throwable){incoming.forEach(File::delete);throw e}
        Unit
    }
    suspend fun addToPlaylist(id: Long,trackIds: List<String>) = write { members(id,trackIds) }
    suspend fun removeFromPlaylist(id: Long,trackId: String) = write { delete("entries","list=? AND track=?",arrayOf(id.toString(),trackId)); Unit }
    suspend fun renamePlaylist(id: Long,name: String) = write { execSQL("UPDATE lists SET name=? WHERE id=?",arrayOf(validName(name),id)) }
    suspend fun deletePlaylist(id: Long) = write { delete("lists","id=?",arrayOf(id.toString()));Unit }
    private fun validName(name: String): String = name.trim().also{require(it.isNotBlank())}.take(240)
    suspend fun newFolder(name: String,parent: Long?): Long = write { insertOrThrow("folders",null,ContentValues().apply{put("name",validName(name));put("parent",parent)}) }
    suspend fun renameFolder(id: Long,name: String) = write { execSQL("UPDATE folders SET name=? WHERE id=?",arrayOf(validName(name),id)) }
    suspend fun movePlaylist(id: Long,folder: Long?) = write { execSQL("UPDATE lists SET folder=? WHERE id=?",arrayOf(folder,id)) }
    suspend fun moveFolder(id: Long,parent: Long?) = write {
        var node = parent; val seen = mutableSetOf<Long>()
        while(node!=null){ require(node!=id && seen.add(node)){"A folder cannot contain itself"};node=rawQuery("SELECT parent FROM folders WHERE id=?",arrayOf(node.toString())).use{if(it.moveToFirst()) it.longAt(0) else null} }
        execSQL("UPDATE folders SET parent=? WHERE id=?",arrayOf(parent,id))
    }
    suspend fun deleteFolder(id: Long) = write {
        val key = arrayOf(id.toString())
        val parent = rawQuery("SELECT parent FROM folders WHERE id=?",key).use{if(it.moveToFirst()) it.longAt(0) else null}
        execSQL("UPDATE lists SET folder=? WHERE folder=?",arrayOf(parent,id))
        execSQL("UPDATE folders SET parent=? WHERE parent=?",arrayOf(parent,id))
        delete("folders","id=?",key); Unit
    }
    /** Move inside the observed scope without moving any tracks hidden by the view. */
    suspend fun moveVisibleTrack(id:String,target:String,visible:Set<String>,playlistId:Long?=null) = write {
        val scope=playlistId?.let{arrayOf(it.toString())}
        val table=if(scope==null)"tracks" else "entries"
        val column=if(scope==null)"id" else "track"
        val where=if(scope==null) "" else "WHERE list=?"
        val rows=rawQuery("SELECT $column,position FROM $table $where ORDER BY position,$column",scope).rows{getString(0) to getLong(1)}
        val ordered=rows.map{it.first}
        val moved=moveLibraryItem(ordered,visible,id,target)
        if(moved!=ordered){
            val suffix=if(scope==null)"" else " AND list=?"
            compileStatement("UPDATE $table SET position=? WHERE $column=?$suffix").use{statement->
                if(playlistId!=null)statement.bindLong(3,playlistId)
                moved.forEachIndexed{i,key->
                    if(key!=ordered[i]){
                        statement.bindLong(1,rows[i].second);statement.bindString(2,key);statement.executeUpdateDelete()
                    }
                }
            }
        }
        Unit
    }
    /** A synced deletion must not erase the device's retained audio or a cloud provider's originals. */
    suspend fun forgetMetadata(id:String) = write { delete("tracks","id=?",arrayOf(id));Unit }
    suspend fun deleteTrack(trackId: String) = withContext(Dispatchers.IO) {
        val paths = write {
            val files = rawQuery("SELECT uri,art,customArt,managed,motion FROM tracks WHERE id=?",arrayOf(trackId)).use { c ->
                if (!c.moveToFirst()) emptyList() else listOfNotNull(if(c.getInt(3)==1)c.stringAt(0) else null, c.stringAt(1), c.stringAt(2), c.stringAt(4))
            }
            delete("tracks","id=?",arrayOf(trackId)); files
        }
        for (path in paths) {
            val uri = Uri.parse(path)
            if (uri.scheme == "file") uri.path?.let { val f=File(it); if(f.canonicalFile.parentFile == mediaFolder(context).canonicalFile) f.delete() }
        }
        Unit
    }
}
