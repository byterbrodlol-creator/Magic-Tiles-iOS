package dev.magictiles.android.game

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import dev.magictiles.android.settings.AccountClient
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.*

internal data class AttemptRow(val id:String,val owner:String?,val title:String,val fingerprint:String,val difficulty:String,val chartKey:String,val engine:String,val at:Long,
    val score:Int,val perfect:Int,val great:Int,val cool:Int,val misses:Int,val skipped:Int,val combo:Int,val seconds:Double,val active:Double,val completed:Boolean,
    val stars:Int,val crowns:Int,val maxRate:Double,val timing:Double,val timings:Int,val custom:Boolean,val updated:Long) {
    val hits get()=perfect.toLong()+great+cool
    val accuracy get()=100.0*(3L*perfect+2L*great+cool)/(3.0*max(1L,hits+misses))
    fun account()=JSONObject().put("id",id).put("fingerprint",fingerprint).put("difficulty",difficulty).put("chartKey",chartKey.take(100)).put("engine",engine)
        .put("score",score).put("perfect",perfect).put("great",great).put("cool",cool).put("miss",misses).put("combo",combo)
        .put("seconds",seconds.toInt().coerceIn(0,86400)).put("xpSeconds",min(seconds,active).toInt().coerceIn(0,86400))
        .put("completed",completed).put("playedMs",at).put("custom",custom)
    fun serialized()=account().put("owner",owner).put("title",title).put("skipped",skipped).put("wall",seconds).put("active",active)
        .put("stars",stars).put("crowns",crowns).put("maxRate",maxRate).put("timing",timing).put("timings",timings).put("updated",updated)
    companion object {
        fun read(j:JSONObject)=AttemptRow(j.getString("id"),if(j.isNull("owner"))null else j.getString("owner"),j.getString("title"),j.getString("fingerprint"),j.getString("difficulty"),
            j.getString("chartKey"),j.getString("engine"),j.getLong("playedMs"),j.getInt("score"),j.getInt("perfect"),j.getInt("great"),j.getInt("cool"),j.getInt("miss"),j.getInt("skipped"),
            j.getInt("combo"),j.getDouble("wall"),j.getDouble("active"),j.getBoolean("completed"),j.getInt("stars"),j.getInt("crowns"),j.getDouble("maxRate"),
            j.getDouble("timing"),j.getInt("timings"),j.getBoolean("custom"),j.getLong("updated"))
    }
}
internal object ProgressRules {
    /** A run belongs to the identity that started it, including a guest (null) run. */
    fun displayedBestOwner(running:GameAttempt?, signedInOwner:String?):String? =
        if(running == null) signedInOwner else running.owner

    private val milestones=listOf(1 to 0,2 to 100,5 to 700,10 to 2700,20 to 11200,50 to 73500,100 to 297000)
    fun threshold(level:Int):Int{
        val n=level.coerceIn(1,100);for(i in 1 until milestones.size){val a=milestones[i-1];val b=milestones[i];if(n<=b.first)return a.second+(b.second-a.second)*(n-a.first)/(b.first-a.first)};return 297000
    }
    fun level(xp:Int):Int{var low=1;var high=100;while(low<high){val m=(low+high+1)/2;if(threshold(m)<=xp)low=m else high=m-1};return low}
    /** Same per-day unit cap as server xp.ts, local estimate only and not an account grant. */
    fun xp(rows:List<AttemptRow>,today:Long):Pair<Int,Int>{
        val daily=mutableMapOf<Long,Long>()
        for(r in rows)if(r.hits>0){val day=r.at/86400000;daily[day]=min(36000L,(daily[day]?:0L)+r.active.toLong().coerceIn(0,86400)*10L)}
        return (daily.values.sum()/60).coerceAtMost(Int.MAX_VALUE.toLong()).toInt() to ((daily[today]?:0)/60).toInt()
    }
    fun medals(lap:Int,progress:Double):Pair<Int,Int> {
        val n=(progress.coerceIn(0.0,1.0)*6).toInt();return (if(lap>=1)3 else n.coerceIn(0,3)) to (if(lap>=2)3 else (n-3).coerceIn(0,3))
    }
    fun chartKey(tiles:List<Tile>,difficulty:Difficulty,engine:String,revision:String="2"):String{
        val hash=MessageDigest.getInstance("SHA-256")
        fun add(s:String){hash.update(s.toByteArray(Charsets.UTF_8))}
        fun number(n:Double)=if(n==n.toLong().toDouble())n.toLong().toString() else n.toString()
        add("[");tiles.forEachIndexed{i,t->if(i>0)add(",")
            add("{\"bends\":["+t.bends.joinToString(","){number(it)}+"],\"chord\":"+t.chord+",\"height\":0.225,\"hold\":"+number(t.hold)+",\"id\":"+t.id+
                    ",\"lane\":"+t.lane+",\"scrollSpeed\":"+number(t.speed)+",\"slide\":0,\"time\":"+number(t.time)+"}")};add("]")
        val hex=hash.digest().joinToString(""){b->"%02x".format(b)};return "$engine|${difficulty.title}|$revision|$hex"
    }
}
internal class AttemptClock {
    var wall=0.0;private set
    var active=0.0;private set
    private var lastTouch=Double.NEGATIVE_INFINITY
    fun touch(host:Double){lastTouch=host}
    fun interrupt(){lastTouch=Double.NEGATIVE_INFINITY}
    fun advance(now:Double,dt:Double,inRealPlay:Boolean,playingAudio:Boolean,held:Boolean){
        if(!inRealPlay)return
        val delta=dt.coerceIn(0.0,.2)
        wall+=delta
        if(playingAudio && (held || now-lastTouch<=4.0))active+=delta
    }
}
internal class GameAttempt(val title:String,val fingerprint:String,val difficulty:Difficulty,val engine:String,val chart:String,val custom:Boolean,val owner:String?,
                          private val now:()->Long=System::currentTimeMillis) {
    val id=UUID.randomUUID().toString();val started=now();val clock=AttemptClock()
    private var peak=0;private var stars=0;private var crowns=0;private var complete=false;private var rate=1.0
    fun snapshot(run:GameRun,completedLap:Boolean):AttemptRow? {
        complete=complete||completedLap||run.lap>0
        val earned=ProgressRules.medals(run.lap,if(completedLap)max(run.progress,(run.lap+1)/2.0)else run.progress)
        peak=max(peak,run.score);stars=max(stars,earned.first);crowns=max(crowns,earned.second);rate=max(rate,run.rate)
        if(run.perfect+run.great+run.cool+run.misses==0 && clock.wall==0.0)return null
        return AttemptRow(id,owner,title,fingerprint,difficulty.title,chart,engine,started,peak,run.perfect,run.great,run.cool,run.misses,run.skipped,
            run.maxCombo,clock.wall,clock.active,complete,stars,crowns,rate,run.timingSum,run.timingCount,custom,now())
    }
}
internal class GameProgress private constructor(context:Context) {
    companion object {@Volatile private var instance:GameProgress?=null
        fun get(context:Context)=instance?:synchronized(this){instance?:GameProgress(context.applicationContext).also{instance=it}}
    }
    private val accounts=AccountClient.get(context)
    private val executor=Executors.newSingleThreadExecutor{r->Thread(r,"game-progress").apply{isDaemon=true}}.asCoroutineDispatcher()
    private val scope=CoroutineScope(SupervisorJob()+executor)
    private val db=object:SQLiteOpenHelper(context,"game-progress.db",null,3) {
        override fun onCreate(db:SQLiteDatabase){db.execSQL("CREATE TABLE claims(id TEXT PRIMARY KEY,owner TEXT NOT NULL)");db.execSQL("CREATE TABLE attempts(id TEXT PRIMARY KEY,owner TEXT NOT NULL,started INTEGER NOT NULL,updated INTEGER NOT NULL,fingerprint TEXT NOT NULL,chart TEXT NOT NULL,custom INTEGER NOT NULL,score INTEGER NOT NULL,row TEXT NOT NULL)")
            db.execSQL("CREATE TABLE portable_attempts(id TEXT PRIMARY KEY NOT NULL)");db.execSQL("CREATE INDEX recent_attempts ON attempts(owner,started)");db.execSQL("CREATE INDEX best_chart ON attempts(owner,fingerprint,chart,custom,score)")}
        override fun onUpgrade(db:SQLiteDatabase,a:Int,b:Int){require(a in 1..2&&b==3);if(a<2)db.execSQL("CREATE TABLE claims(id TEXT PRIMARY KEY,owner TEXT NOT NULL)");db.execSQL("CREATE TABLE portable_attempts(id TEXT PRIMARY KEY NOT NULL)")}
    }
    private val revision=MutableStateFlow(0)
    fun record(row:AttemptRow,notifyAccount:Boolean){
        scope.launch{val d=db.writableDatabase;val key=arrayOf(row.id);val prev=d.rawQuery("SELECT owner,updated FROM attempts WHERE id=?",key).use{if(it.moveToFirst())it.getString(0) to it.getLong(1) else null}
            val slot=row.owner.orEmpty()
            if(prev!=null&&(prev.first!=slot||prev.second>row.updated))return@launch
            d.insertWithOnConflict("attempts",null,ContentValues().apply{put("id",row.id);put("owner",slot);put("started",row.at);put("updated",row.updated);put("fingerprint",row.fingerprint)
                put("chart",row.chartKey);put("custom",if(row.custom)1 else 0);put("score",row.score);put("row",row.serialized().toString())},SQLiteDatabase.CONFLICT_REPLACE)
            revision.value++
            if(notifyAccount&&row.owner!=null&&row.fingerprint.matches(Regex("[0-9a-f]{64}"))&&(!row.custom||row.active>=1))
                runCatching{accounts.capture(row.owner,row.account())}
        }
    }
    /** Archive attempts can be viewed locally; backup bytes cannot grant account XP or ownership. */
    suspend fun restorePortable(rows:List<AttemptRow>):Unit = withContext(executor){
        val d=db.writableDatabase
        d.beginTransaction()
        try {
            for(row in rows) {
                val key=arrayOf(row.id)
                val old=d.rawQuery("SELECT updated FROM attempts WHERE id=? COLLATE NOCASE",key).use{if(it.moveToFirst())it.getLong(0) else null}
                val imported=d.rawQuery("SELECT 1 FROM portable_attempts WHERE id=?",key).use{it.moveToFirst()}
                if(old!=null&&(!imported||old>=row.updated))continue
                require(row.owner==null)
                d.execSQL("INSERT OR REPLACE INTO attempts VALUES(?,?,?,?,?,?,?,?,?)",arrayOf(row.id,"",row.at,row.updated,row.fingerprint,row.chartKey,if(row.custom)1 else 0,row.score,row.serialized().toString()))
                d.execSQL("INSERT OR IGNORE INTO portable_attempts VALUES(?)",key)
            }
            d.setTransactionSuccessful()
        }finally{d.endTransaction()}
        revision.value++
    }
    /** Called only after explicit guest-import consent. Claims are permanent even if sign-in changes mid-upload. */
    suspend fun transferGuest(owner:String):Int = withContext(executor){
        require(owner.isNotBlank() && accounts.profile.value?.optString("id")==owner){"Account changed"}
        val d=db.writableDatabase;var count=0
        d.beginTransaction()
        try {
            val guest=d.rawQuery("SELECT row FROM attempts WHERE owner='' AND NOT EXISTS(SELECT 1 FROM portable_attempts WHERE portable_attempts.id=attempts.id) ORDER BY started",null).use{c->buildList{while(c.moveToNext())add(AttemptRow.read(JSONObject(c.getString(0))))}}
            for(row in guest){
                val next=row.copy(owner=owner)
                d.execSQL("UPDATE attempts SET owner=?,row=? WHERE id=? AND owner=''",arrayOf(owner,next.serialized().toString(),next.id))
                if(next.fingerprint.matches(Regex("[0-9a-f]{64}")) && (!next.custom || next.active>=1))d.execSQL("INSERT OR IGNORE INTO claims(id,owner) VALUES(?,?)",arrayOf(next.id,owner))
                count++
            }
            require(accounts.profile.value?.optString("id")==owner){"Account changed"}
            d.setTransactionSuccessful()
        } finally{d.endTransaction()}
        revision.value++;drainClaims(owner);count
    }
    suspend fun drainClaims(owner:String)=withContext(executor){
        val d=db.writableDatabase
        while(accounts.profile.value?.optString("id")==owner){
            val pending=d.rawQuery("SELECT a.row FROM attempts a JOIN claims c ON c.id=a.id AND c.owner=a.owner WHERE c.owner=? LIMIT 100",arrayOf(owner)).use{
                c->buildList{while(c.moveToNext())add(AttemptRow.read(JSONObject(c.getString(0))))}
            }
            if(pending.isEmpty())break
            if(!accounts.stageClaims(owner,pending.map{it.account()}))break
            d.beginTransaction()
            try {pending.forEach{r->d.delete("claims","id=? AND owner=?",arrayOf(r.id,owner))};d.setTransactionSuccessful()} finally{d.endTransaction()}
        }
    }
    fun history(owner:String?):Flow<List<AttemptRow>> = revision.map{withContext(executor){
        db.readableDatabase.rawQuery("SELECT row FROM attempts WHERE owner=? ORDER BY started DESC",arrayOf(owner.orEmpty())).use{c->buildList{while(c.moveToNext())add(AttemptRow.read(JSONObject(c.getString(0))))}}
    }}.distinctUntilChanged()
    fun best(owner:String?,fingerprint:String,chart:String):Flow<Int> =revision.map{withContext(executor){
        db.readableDatabase.rawQuery("SELECT MAX(score) FROM attempts WHERE owner=? AND fingerprint=? AND chart=? AND custom=0",arrayOf(owner.orEmpty(),fingerprint,chart)).use{it.moveToFirst();it.getInt(0)}
    }}.distinctUntilChanged()
}
