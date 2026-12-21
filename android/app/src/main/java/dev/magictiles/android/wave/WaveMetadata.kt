package dev.magictiles.android.wave

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.security.MessageDigest
import java.io.ByteArrayOutputStream
import kotlin.math.abs

/** Two opt-in, metadata-only services. No user/account IDs, play URLs, access tokens or listening logs. */
internal class WaveMetadata(ctx:Context){
    private val cache=ctx.getSharedPreferences("wave-public-catalog-v1",0)
    private fun cacheKey(s:String)=MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString(""){"%02x".format(it)}
    private val genres=setOf("pop","rock","electronic","hip hop","jazz","classical","blues","folk","country","soul","r&b","metal","reggae","punk","funk","dance","gospel","latin","disco")
    private fun mood(tags:Set<String>):Mood? = mapOf(Mood.Calm to setOf("calm","relaxing","peaceful","soothing"),Mood.Energy to setOf("energetic","high energy"),
        Mood.Joy to setOf("happy","joyful","cheerful"),Mood.Sad to setOf("sad","melancholic","sorrowful")).filterValues{it.intersect(tags).isNotEmpty()}.keys.singleOrNull()
    private fun uuid(s:String)=runCatching{UUID.fromString(s).toString().takeIf{it.equals(s,true)}}.getOrNull()
    suspend fun enrich(s:WSong):WSong {
        if(!WaveRank.validQuery(s.artist)||!WaveRank.validQuery(s.title))return s
        fun literal(v:String)="\""+v.replace("\\","\\\\").replace("\"","\\\"")+"\""
        val u=Uri.parse("https://musicbrainz.org/ws/2/recording").buildUpon()
            .appendQueryParameter("query","artist:"+literal(s.artist)+" AND recording:"+literal(s.title))
            .appendQueryParameter("limit","12").appendQueryParameter("fmt","json").build().toString()
        val rows=load(u,false)?.optJSONArray("recordings")?:return s
        val valid=(0 until rows.length()).mapNotNull{rows.optJSONObject(it)}.filter{
            val art=it.optJSONArray("artist-credit")?.optJSONObject(0)?.optJSONObject("artist")?.optString("name").orEmpty()
            val seconds=it.optInt("length",0)/1000
            WaveRank.norm(art)==WaveRank.norm(s.artist)&&WaveRank.norm(it.optString("title"))==WaveRank.norm(s.title)&&
                (seconds==0||abs(s.seconds-seconds)<=12)&&uuid(it.optString("id"))!=null
        }.distinctBy{it.optString("id")}.singleOrNull()?:return s
        val tags=valid.optJSONArray("tags")?:JSONArray()
        val positive=(0 until tags.length()).mapNotNull{tags.optJSONObject(it)}.filter{it.optInt("count",1)>0}.map{WaveRank.norm(it.optString("name"))}.toSet()
        val art=valid.optJSONArray("artist-credit")?.optJSONObject(0)?.optJSONObject("artist")
        return s.copy(mood=mood(positive)?:s.mood, genre=positive.firstOrNull{it in genres}?:s.genre,
            artistMbid=uuid(art?.optString("id").orEmpty()).orEmpty(),recordingMbid=valid.optString("id"),
            year=valid.optString("first-release-date").take(4).toIntOrNull()?:0)
    }
    suspend fun neighbors(mbid:String):List<String>{
        val id=uuid(mbid)?:return emptyList()
        val u="https://api.listenbrainz.org/1/lb-radio/artist/$id?mode=medium&max_similar_artists=12&max_recordings_per_artist=2&pop_begin=0&pop_end=100"
        val obj=load(u,true)?:return emptyList()
        return obj.keys().asSequence().filter{it!=id&&uuid(it)!=null}.sorted().mapNotNull{
            obj.optJSONArray(it)?.optJSONObject(0)?.takeIf{r->r.optString("similar_artist_mbid")==it}?.optString("similar_artist_name")?.takeIf(WaveRank::validQuery)
        }.distinct().take(12).toList()
    }
    private suspend fun load(uri:String,lb:Boolean):JSONObject?=withContext(Dispatchers.IO){
        gate.withLock{
            val now=System.currentTimeMillis();val k=cacheKey(uri)
            val prev=cache.getString(k,null)?.let{runCatching{JSONObject(it)}.getOrNull()}
            val age=now-(prev?.optLong("at")?:0)
            if(prev!=null&&age>=0&&age<(if(lb)WaveRank.day else 7*WaveRank.day))return@withLock prev.optJSONObject("data")
            val stale=prev?.takeIf{!lb&&age in 0 until 60*WaveRank.day}?.optJSONObject("data")
            val time=SystemClock.elapsedRealtime();val wait=(if(lb)nextLb else nextMb)-time
            if(wait>1300)return@withLock stale
            if(wait>0)delay(wait)
            ensureActive()
            if(lb)nextLb=SystemClock.elapsedRealtime()+10_000 else nextMb=SystemClock.elapsedRealtime()+1100
            val c=URL(uri).openConnection() as HttpURLConnection
            try {
                c.connectTimeout=if(lb)3000 else 4500;c.readTimeout=if(lb)3000 else 4500;c.instanceFollowRedirects=false;c.useCaches=false
                c.setRequestProperty("User-Agent","MagicTilesWave-Android/0.45.12 (https://github.com/byterbrodlol-creator/Magic-Tiles-iOS)")
                if(c.responseCode!=200){
                    if(c.responseCode in listOf(429,503)){val d=(c.getHeaderField("Retry-After")?.toLongOrNull()?:60).coerceIn(5,3600)*1000
                        if(lb)nextLb=SystemClock.elapsedRealtime()+d else nextMb=SystemClock.elapsedRealtime()+d}
                    return@withLock stale
                }
                val bytes=ByteArrayOutputStream()
                c.inputStream.use{inp->val buf=ByteArray(8192);while(true){ensureActive();val n=inp.read(buf);if(n<0)break;if(bytes.size()+n>(if(lb)131072 else 262144))return@withLock stale;bytes.write(buf,0,n)}}
                val data=JSONObject(bytes.toString("UTF-8"));ensureActive()
                val editor=cache.edit();if(cache.all.size>=48 &&!cache.contains(k)){
                    cache.all.entries.mapNotNull{e->(e.value as? String)?.let{e.key to runCatching{JSONObject(it).optLong("at")}.getOrDefault(0)}}.minByOrNull{it.second}?.let{editor.remove(it.first)}}
                editor.putString(k,JSONObject().put("at",now).put("data",data).toString()).apply()
                data
            } catch(e:CancellationException){throw e} catch(_:Exception){stale} finally{c.disconnect()}
        }
    }
    companion object{private val gate=Mutex();private var nextMb=0L;private var nextLb=0L}
}
