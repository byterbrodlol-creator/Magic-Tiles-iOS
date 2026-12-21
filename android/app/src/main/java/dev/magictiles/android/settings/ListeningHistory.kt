package dev.magictiles.android.settings

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.os.SystemClock
import android.util.Log
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.JSONObject
import java.io.*
import java.security.MessageDigest
import java.time.*
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min

private fun SongSnapshot.json()=JSONObject().apply {
    put("trackID",runCatching{UUID.fromString(id)}.getOrElse{UUID.nameUUIDFromBytes(id.toByteArray())}.toString().uppercase())
    put("fingerprint",fingerprint.take(12000));put("title",title.take(12000));put("artist",artist.take(12000));put("album",album.take(12000))
    put("duration",duration);put("year",year);put("genre",genre.take(12000));put("hasArtwork",artwork)
}.toString().toByteArray()
private fun snapshot(blob:ByteArray):SongSnapshot {
    val o=JSONObject(blob.toString(Charsets.UTF_8)); val id=o.getString("trackID")
    require(UUID.fromString(id).toString().equals(id,true))
    return SongSnapshot(id,o.getString("title"),o.getString("artist"),o.getString("album"),o.getDouble("duration").also{require(it.isFinite()&&it in 0.0..1e9)},o.getString("genre"),o.getString("year"),o.getBoolean("hasArtwork"),o.getString("fingerprint"))
}
internal class HistoryStore constructor(private val ctx:Context) {
    companion object {
        @Volatile private var instance:HistoryStore?=null
        fun get(ctx:Context):HistoryStore=instance?:synchronized(this){instance?:HistoryStore(ctx.applicationContext).also{instance=it}}
        const val FILE="SpectrumStatistics.sqlite"
    }
    private val worker=Executors.newSingleThreadExecutor{r->Thread(r,"listening-history").also{it.isDaemon=true}}
    private val dispatcher=worker.asCoroutineDispatcher()
    private val path=File(ctx.noBackupFilesDir,FILE)
    private var db:SQLiteDatabase?=null
    private fun open():SQLiteDatabase=db?:SQLiteDatabase.openDatabase(path.path,null,SQLiteDatabase.CREATE_IF_NECESSARY or SQLiteDatabase.NO_LOCALIZED_COLLATORS).also{d->
        d.setForeignKeyConstraintsEnabled(true)
        d.rawQuery("PRAGMA journal_mode=DELETE",null).use{it.moveToFirst()}
        if(d.version==0){ d.beginTransaction();try{HistorySchema.all.forEach{d.execSQL(it)};d.version=3;d.setTransactionSuccessful()}finally{d.endTransaction()}}
        require(d.version==3);db=d
    }
    val version=MutableStateFlow(0)
    internal val recentRevision=MutableStateFlow(0)
    val generation=AtomicInteger(0)
    private val backlog=ArrayDeque<()->Unit>()
    fun write(t:ListenTimeline,rows:List<Slice>,generationAtPlay:Int) {
        if(rows.isEmpty())return
        val immutable=t.media
        worker.execute {
            backlog.addLast {
                if(generationAtPlay==generation.get()) {
                    val d=open();val media=immutable.json();val key=MessageDigest.getInstance("SHA-256").digest(media).hex
                    d.beginTransaction()
                    try {
                        d.execSQL("INSERT OR IGNORE INTO media VALUES(?,?)",arrayOf(key,media))
                        d.execSQL("INSERT OR IGNORE INTO plays(uuid,digest,started,source) VALUES(?,?,?,?)",arrayOf(t.session,key,t.started/1000.0,"android"))
                        d.execSQL("UPDATE plays SET digest=? WHERE uuid=? AND digest<>?",arrayOf(key,t.session,key))
                        val q="INSERT OR REPLACE INTO events VALUES((SELECT id FROM plays WHERE uuid=?),?,?,?,?,?,?,?,?,?,?,?)"
                        rows.forEach{e->d.execSQL(q,arrayOf(t.session,e.sequence,e.kind,e.stamp/1000.0,e.localDay,e.hour,e.zone,e.offset,e.position,e.seconds,e.heard,e.percent))}
                        d.setTransactionSuccessful()
                    } finally {d.endTransaction()}
                    if(rows.any{it.kind=="start"||it.kind=="resume"})recentRevision.value++
                }
            }
            try{while(backlog.isNotEmpty()){backlog.first().invoke();backlog.removeFirst()};version.value++}catch(e:Exception){if(backlog.size>256)backlog.removeFirst();Log.w("ListeningHistory","Checkpoint deferred",e)}
        }
    }
    /** Only actual player start/resume events; selection, seeks and skips do not become recent plays. */
    internal suspend fun recentLibraryFingerprints():List<String> = withContext(dispatcher){
        val seen=LinkedHashSet<String>()
        val sql="""SELECT m.payload,MAX(e.stamp) AS played
            FROM events e JOIN plays p ON e.play=p.id JOIN media m ON p.digest=m.digest
            WHERE e.kind IN ('start','resume') GROUP BY m.digest
            ORDER BY played DESC, MAX(e.play) DESC, MAX(e.seq) DESC LIMIT 4096"""
        open().rawQuery(sql,null).use{c->
            while(seen.size<512&&c.moveToNext()){
                ensureActive()
                val recording=runCatching{snapshot(c.getBlob(0))}.getOrNull()
                recording?.fingerprint?.takeIf{it.isNotBlank()}?.let(seen::add)
            }
        }
        seen.toList()
    }
    private fun firstLocal():LocalDate?=open().rawQuery("SELECT MIN(day) FROM events",null).use{if(it.moveToFirst()&&!it.isNull(0)) monday(LocalDate.ofEpochDay(it.getLong(0))) else null}
    suspend fun first():LocalDate?=withContext(dispatcher){firstLocal()}
    // Snapshot bounds, current and previous reports on the same serial SQLite worker.
    suspend fun page(requested:LocalDate,today:LocalDate):WeekPage=withContext(dispatcher){
        val first=(firstLocal()?:today).coerceAtMost(today)
        val week=monday(requested).coerceIn(first,today)
        WeekPage(first,reportLocal(week,week.plusDays(7)),reportLocal(week.minusWeeks(1),week))
    }
    suspend fun report(date:LocalDate,end:LocalDate=date.plusDays(7)):WeekReport=withContext(dispatcher){reportLocal(date,end)}
    private fun reportLocal(date:LocalDate,end:LocalDate):WeekReport {
        val b=WeekBuilder(date);val cache=mutableMapOf<String,SongSnapshot>()
        open().rawQuery("""SELECT e.play,e.kind,e.day,e.hour,e.seconds,e.heard,e.percent,m.digest,m.payload FROM events e JOIN plays p ON e.play=p.id JOIN media m ON m.digest=p.digest WHERE e.day>=? AND e.day<? AND kind IN ('listen','next','previous','selection') ORDER BY stamp,play,seq""",arrayOf(date.toEpochDay().toString(),end.toEpochDay().toString())).use{c->while(c.moveToNext()){
            val m=cache.getOrPut(c.getString(7)){snapshot(c.getBlob(8))}
            if(c.getString(1)=="listen")b.add(m,c.getLong(0),LocalDate.ofEpochDay(c.getLong(2)).dayOfWeek.value-1,c.getInt(3),c.getDouble(4),if(m.duration>0) min(100.0,c.getDouble(5)*100/m.duration) else c.getDouble(6)) else b.skip(m,c.getDouble(5))
        }}
        return b.build()
    }
    suspend fun export(output:OutputStream)=withContext(dispatcher){open().close();db=null;HistoryArchive.write(path,output)}
    suspend fun restore(input:InputStream,replace:Boolean)=withContext(dispatcher){
        val temp=File.createTempFile("weekly-",".db",ctx.cacheDir)
        try {
            val schema=HistoryArchive.read(input,temp)
            SQLiteDatabase.openDatabase(temp.path,null,SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS).use{inc->
                inc.execSQL("PRAGMA trusted_schema=OFF")
                require(inc.version==schema)
                val sql=mutableListOf<String>()
                inc.rawQuery("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL",null).use{c->while(c.moveToNext()){sql+=c.getString(0);require(sql.size<=5)}}
                val expected=HistorySchema.tables+(if(schema>=2)listOf(HistorySchema.index)else emptyList())+(if(schema>=3)listOf(HistorySchema.reasons)else emptyList())
                require(sql.sorted()==expected.sorted())
                inc.rawQuery("PRAGMA integrity_check",null).use{require(it.moveToFirst()&&it.getString(0)=="ok")}
                inc.rawQuery("PRAGMA foreign_key_check",null).use{require(!it.moveToFirst())}
                inc.rawQuery("SELECT digest,payload FROM media",null).use{c->while(c.moveToNext()){val bytes=c.getBlob(1);require(bytes.size<=1048576 && MessageDigest.getInstance("SHA-256").digest(bytes).hex==c.getString(0));snapshot(bytes)}}
                if(schema>=3) inc.rawQuery("SELECT 1 FROM skip_reasons r JOIN events e USING(play,seq) WHERE e.kind <> CASE r.reason WHEN 'dislike' THEN 'next' ELSE 'selection' END LIMIT 1",null).use{require(!it.moveToFirst())}
            }
            val d=open();d.execSQL("ATTACH DATABASE ? AS incoming", arrayOf(temp.path))
            try { d.beginTransaction()
                try {
                    if(replace){d.execSQL("DELETE FROM main.skip_reasons");d.execSQL("DELETE FROM main.events");d.execSQL("DELETE FROM main.plays");d.execSQL("DELETE FROM main.media")}
                    d.execSQL("INSERT OR IGNORE INTO main.media SELECT * FROM incoming.media")
                    d.execSQL("INSERT OR IGNORE INTO main.plays(uuid,digest,started,source) SELECT uuid,digest,started,source FROM incoming.plays")
                    d.execSQL("""UPDATE main.plays SET digest=(SELECT i.digest FROM incoming.plays i WHERE i.uuid=main.plays.uuid)
                        WHERE EXISTS(SELECT 1 FROM incoming.plays i WHERE i.uuid=main.plays.uuid AND i.digest<>main.plays.digest AND
                        (NOT EXISTS(SELECT 1 FROM main.events WHERE play=main.plays.id) OR
                          (SELECT seq,seconds FROM incoming.events WHERE play=i.id ORDER BY seq DESC LIMIT 1)>
                          (SELECT seq,seconds FROM main.events WHERE play=main.plays.id ORDER BY seq DESC LIMIT 1)))""")
                    // API 26/27 use SQLite before UPSERT. Keep skip reasons attached instead of using REPLACE.
                    d.execSQL("""INSERT OR IGNORE INTO main.events
                        SELECT p.id,e.seq,e.kind,e.stamp,e.day,e.hour,e.zone,e.offset,e.position,e.seconds,e.heard,e.percent
                        FROM incoming.events e JOIN incoming.plays i ON i.id=e.play JOIN main.plays p ON p.uuid=i.uuid""")
                    d.execSQL("""UPDATE main.events SET (stamp,position,seconds,heard,percent) =
                        (SELECT e.stamp,e.position,e.seconds,e.heard,e.percent FROM incoming.events e
                        JOIN incoming.plays i ON i.id=e.play JOIN main.plays p ON p.uuid=i.uuid
                        WHERE p.id=events.play AND e.seq=events.seq AND e.kind='listen')
                        WHERE kind='listen' AND EXISTS (SELECT 1 FROM incoming.events e
                        JOIN incoming.plays i ON i.id=e.play JOIN main.plays p ON p.uuid=i.uuid
                        WHERE p.id=events.play AND e.seq=events.seq AND e.kind='listen' AND e.seconds>events.seconds)""")
                    if(schema>=3)d.execSQL("""INSERT OR IGNORE INTO main.skip_reasons
                        SELECT p.id,r.seq,r.reason FROM incoming.skip_reasons r JOIN incoming.plays i ON i.id=r.play
                        JOIN main.plays p ON p.uuid=i.uuid JOIN main.events e ON e.play=p.id AND e.seq=r.seq
                        WHERE e.kind = CASE r.reason WHEN 'dislike' THEN 'next' ELSE 'selection' END""")
                    d.setTransactionSuccessful()
                }finally{d.endTransaction()}
            } finally {d.execSQL("DETACH DATABASE incoming")}
            if(replace)generation.incrementAndGet()
            version.value++
            recentRevision.value++
        } finally {temp.delete()}
    }
}
class ListeningHistory(context:Context) {
    private val store=HistoryStore.get(context)
    private val artwork=WeeklyArtworkCache.get(context)
    private var coverAttempt:String?=null
    private var timeline:ListenTimeline?=null;private var id:String?=null;private var active=false
    private var generation=store.generation.get()
    private fun now(position:Long)=Moment(position,System.currentTimeMillis(),SystemClock.elapsedRealtime(),ZoneId.systemDefault())
    private fun submit(kind:String,m:Moment,seekTo:Long?=null){timeline?.let{store.write(it,it.observe(kind,m,seekTo),generation)}}
    @Synchronized fun sample(track:Track,positionMs:Long,playing:Boolean,durationMs:Long){
        val m=now(positionMs.coerceAtLeast(0))
        if(id!=track.id||store.generation.get()!=generation){
            generation=store.generation.get();timeline=null;id=null;active=false;coverAttempt=null
            if(!playing)return
            retainArtwork(track)
            timeline=ListenTimeline(SongSnapshot(track.id,track.title,track.artist,track.album,durationMs.coerceAtLeast(track.durationMs).coerceAtLeast(0)/1000.0,track.genre,track.year.takeIf{it>0}?.toString()?:"",!track.artworkUri.isNullOrEmpty()),m.stamp)
            id=track.id;active=true;submit("start",m);return
        }
        retainArtwork(track)
        // Network streams can learn their duration and metadata after playback has already started.
        timeline?.let{t->val m=t.media;val duration=maxOf(durationMs,track.durationMs)/1000.0
            t.media=m.copy(title=track.title,artist=track.artist,album=track.album,duration=if(duration>0)duration else m.duration,genre=track.genre,year=track.year.takeIf{it>0}?.toString()?:"",artwork=!track.artworkUri.isNullOrEmpty())}
        if(!active&&!playing)return
        submit(if(playing==active)"listen" else if(playing)"resume" else "pause",m);active=playing
    }
    private fun retainArtwork(track:Track){
        val uri=track.artworkUri?.takeIf{it.isNotBlank()}?:return
        if(coverAttempt!=uri){coverAttempt=uri;artwork.offerTrack(track.id,uri)}
    }
    @Synchronized fun seek(track:Track,fromMs:Long,toMs:Long,playing:Boolean,durationMs:Long){
        if(id!=track.id||generation!=store.generation.get()){sample(track,toMs,playing,durationMs);return}
        submit("seek",now(fromMs.coerceAtLeast(0)),toMs.coerceAtLeast(0))
    }
    @Synchronized fun finish(reason:String,positionMs:Long){submit(reason.takeIf{it in setOf("natural","next","previous","selection","transition","failure","stop")}?:"stop",now(positionMs.coerceAtLeast(0)));timeline=null;id=null;active=false}
}

