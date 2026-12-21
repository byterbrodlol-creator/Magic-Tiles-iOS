package dev.magictiles.android.sources

import android.content.Context
import dev.magictiles.android.game.*
import dev.magictiles.android.library.LibraryStore
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID

/** Swift CloudSnapshot values with Android equivalents. Never applies grants, endpoints or account identity. */
internal object SpectrumPortableState {
    private const val epoch=978307200.0
    fun date(seconds:Double):Long? = seconds.takeIf{it.isFinite()&&it in -1.0e11..1.0e11}?.let{((it+epoch)*1000.0).toLong()}
    fun date(ms:Long):Double=ms/1000.0-epoch
    fun listKey(row:JSONObject):String {
        val raw=row.optString("telegramCollectionKey")
        val album=row.optLong("importedAlbumID",0)
        return when {
            raw.length in 1..300 && raw.none{it.isISOControl()} &&
                (raw.startsWith("telegram:")||raw.startsWith("spotify:")||raw.startsWith("album:")) -> raw
            album>0 -> "album:ios-import:$album"
            else -> "spectrum:"+UUID.fromString(row.getString("id")).toString()
        }
    }
    fun lyrics(row:JSONObject):String? = sequenceOf(row.optString("downloadedTimedLyrics"),row.optString("userLyrics"),row.optJSONObject("metadata")?.optString("lyrics").orEmpty(),row.optString("downloadedPlainLyrics")).firstOrNull{it.isNotBlank()}
    fun artworkCredit(row:JSONObject):String? {
        val value=row.optJSONObject("archiveCredit")?:return null
        fun parse(key:String):String?=runCatching {
            val text=value.getString(key)
            val u=URI(text)
            require(text.length<=3800&&u.host!=null&&u.userInfo==null&&u.scheme in setOf("https","http"))
            text
        }.getOrNull()
        val details=parse("details")?:return null
        val license=parse("license")?:return null
        return JSONObject().put("details",details).put("license",license).put("album",value.optString("album").take(1000)).toString()
    }
    /** Store only modeled provider-neutral layers; explicitly omit paths and ownership. */
    fun trackState(row:JSONObject):JSONObject {
        val state=JSONObject()
        for(key in listOf("userLyrics","downloadedTimedLyrics","downloadedPlainLyrics")){
            if(!row.isNull(key)){val text=row.getString(key);require(text.toByteArray().size<=1_000_000);state.put(key,text)}
        }
        row.optJSONObject("metadata")?.takeUnless{it.isNull("lyrics")}?.let{
            val text=it.getString("lyrics");require(text.toByteArray().size<=1_000_000);state.put("metadataLyrics",text)
        }
        if(!row.isNull("bpm"))state.put("bpm",row.getDouble("bpm").also{require(it.isFinite()&&it in 0.0..1.0e6)})
        row.optJSONObject("vionTheme")?.let{GameLooks.decode(it);state.put("vionTheme",it)}
        artworkCredit(row)?.let{state.put("archiveCredit",JSONObject(it))}
        row.optString("sourceName").takeIf{it in setOf("Telegram","Online","Internet Archive")}?.let{state.put("sourceName",it)}
        return state
    }
    fun writeTrackLayers(dst:JSONObject,saved:JSONObject,currentLyrics:String?) {
        val effective=sequenceOf(saved.optString("downloadedTimedLyrics"),saved.optString("userLyrics"),saved.optString("metadataLyrics"),saved.optString("downloadedPlainLyrics")).firstOrNull{it.isNotBlank()}
        if(effective==currentLyrics){
            dst.remove("userLyrics")
            for(key in listOf("userLyrics","downloadedTimedLyrics","downloadedPlainLyrics")){
                if(!saved.isNull(key))dst.put(key,saved.getString(key))
            }
            if(!saved.isNull("metadataLyrics"))dst.getJSONObject("metadata").put("lyrics",saved.getString("metadataLyrics"))
        }
        for(key in listOf("bpm","vionTheme","archiveCredit","sourceName"))if(!saved.isNull(key))dst.put(key,saved.get(key))
    }
    data class Chart(val key:String,val fp:String,val engine:String,val map:StudioMap,val raw:JSONObject)
    data class Plan(val themes:List<SavedGameLook>,val charts:List<Chart>,val history:List<AttemptRow>,val preferences:JSONObject?)
    fun plan(state:JSONObject, rows:JSONArray):Plan {
        val lengths=mutableMapOf<String,Double>()
        for(i in 0 until rows.length()){
            val t=rows.getJSONObject(i);val fp=t.getString("fingerprint")
            lengths[fp]=maxOf(lengths[fp]?:0.0,t.getDouble("duration"))
        }
        val themes=(state.optJSONArray("themes")?:JSONArray()).let { a->
            require(a.length()<=40)
            (0 until a.length()).map{GameLooks.decode(a.getJSONObject(it))}.also{require(it.map{v->v.id}.distinct().size==it.size)}
        }
        val maps=state.optJSONObject("maps")?:JSONObject()
        require(maps.length()<=rows.length()*8)
        val charts=maps.keys().asSequence().map { key->
            val row=maps.getJSONObject(key);val fp=row.getString("fingerprint")
            val mode=row.getString("mode");val base="$fp|$mode"
            require(key==base||key=="$base|Phonon"){"Invalid custom chart identity"}
            val duration=lengths[fp]?:error("Custom chart audio missing from archive")
            val map=StudioMap.read(row,fp,duration,false)
            require(map.issue(duration)==null){"Invalid custom chart"}
            Chart(key,fp,if(key.endsWith("|Phonon"))"Phonon" else "Adaptive",map,row)
        }.toList()
        val history=(state.optJSONArray("history")?:JSONArray()).let{a->
            require(a.length()<=100000)
            (0 until a.length()).map{attempt(a.getJSONObject(it))}.also{require(it.map{v->v.id}.distinct().size==it.size)}
        }
        return Plan(themes,charts,history,state.optJSONObject("preferences"))
    }
    private fun attempt(o:JSONObject):AttemptRow {
        fun count(k:String)=o.getLong(k).let{require(it in 0..1_000_000_000_000);it.coerceAtMost(500_000_000).toInt()}
        fun finite(k:String,limit:Double)=o.getDouble(k).also{require(it.isFinite()&&it in 0.0..limit)}
        val id=UUID.fromString(o.getString("id")).toString()
        val time=checkNotNull(date(o.getDouble("date")));val updated=if(o.isNull("updatedAt"))time else checkNotNull(date(o.getDouble("updatedAt")))
        val fp=o.getString("fingerprint");require(fp.length<=1024)
        val wall=finite("seconds",1.0e9)
        val active=if(o.isNull("xpSeconds")) 0.0 else finite("xpSeconds",1.0e9).coerceAtMost(wall)
        val difficulty=o.getString("mode").also{require(it.length<=60)}
        val title=o.getString("title").also{require(it.length<=65535)}
        val chart=o.optString("chartKey").ifBlank{"iOS|$difficulty|legacy"}.also{require(it.length<=300)}
        val misses=(count("misses")+if(o.optBoolean("skippedIncludedInMisses"))0 else count("skipped")).coerceAtMost(500_000_000)
        return AttemptRow(id,null,title,fp,difficulty,chart,o.optString("engine").take(32).ifBlank{"iOS"},time,
            count("score"),count("perfect"),count("great"),count("cool"),misses,count("skipped"),count("maxCombo"),wall,active,o.optBoolean("completed"),
            count("stars"),count("crowns"),finite("maxRate",1.0e4),o.getDouble("timingSum").also{require(it.isFinite())},count("timingCount"),o.optBoolean("custom"),updated)
    }
    fun attempt(row:AttemptRow)=JSONObject().apply{
        put("id",row.id.uppercase(java.util.Locale.ROOT));put("date",date(row.at));put("updatedAt",date(row.updated))
        put("title",row.title);put("fingerprint",row.fingerprint);put("mode",row.difficulty)
        put("score",row.score);put("perfect",row.perfect);put("great",row.great);put("cool",row.cool)
        put("misses",row.misses);put("skipped",row.skipped);put("skippedIncludedInMisses",true);put("maxCombo",row.combo)
        put("timingSum",row.timing);put("timingCount",row.timings);put("seconds",row.seconds);put("xpSeconds",row.active)
        put("maxRate",row.maxRate);put("stars",row.stars);put("crowns",row.crowns);put("custom",row.custom)
        put("completed",row.completed);put("engine",row.engine);put("chartKey",row.chartKey)
    }
    private val playerBools=mapOf("MT.offlinePlayer.vinylStyle" to "vinylStyle","MT.offlinePlayer.vinylMotion" to "vinylMotion",
        "MT.offlinePlayer.lockScreenFavorite" to "lockFavorite","offline.wordMode" to "wordMode")
    private val gameBools=mapOf(
        "MT.beatPulse" to "beatPulse", "MT.lyricWave" to "lyricsWave",
        "MT.pauseBeforeCrowns" to "pauseBeforeCrowns", "MT.pauseBeforeEndless" to "pauseBeforeEndless"
    )
    private val styleNames=mapOf("Spectrum" to "Spectrum","iOS 18" to "IOS18","iOS 26" to "IOS26")
    fun applyPreferences(c:Context,j:JSONObject?,themes:List<SavedGameLook>) {
        j?:return
        val ip=c.getSharedPreferences("interface",0).edit()
        val player=c.getSharedPreferences("magic.settings",0).edit()
        val game=c.getSharedPreferences("rhythm-game",0).edit()
        val text=j.optJSONObject("text")
        text?.optString("MT.theme")?.takeIf{it in GameLooks.modes || themes.any{t->"Custom:${t.id}".equals(it,true)}}
            ?.let{ip.putString("theme",if(it.startsWith("Custom:",true))"Custom:"+it.substringAfter(':').uppercase(java.util.Locale.ROOT) else it)}
        text?.optString("MT.interfaceStyle")?.let(styleNames::get)?.let{ip.putString("appearance",it)}
        text?.optString("MT.interfaceLanguage")?.lowercase()?.takeIf{it in setOf("en","ru","system")}?.let{ip.putString("language",it)}
        text?.optString("MT.chartEngine")?.takeIf{it in setOf("Classic","Adaptive","Phonon")}?.let{ip.putString("engine",it)}
        text?.optString("MT.startupMode")?.takeIf{it in setOf("game","music")}?.let{player.putBoolean("startupMusic",it=="music")}
        val bools=j.optJSONObject("bools")
        playerBools.forEach{(from,to)->(bools?.opt(from) as? Boolean)?.let{player.putBoolean(to,it)}}
        gameBools.forEach{(from,to)->(bools?.opt(from) as? Boolean)?.let{game.putBoolean(to,it)}}
        val doubles=j.optJSONObject("doubles")
        mapOf("MT.volume" to "volume","MT.vibration" to "vibration").forEach{(from,to)->doubles?.optDouble(from)?.takeIf{it in 0.0..1.0}?.let{player.putFloat(to,it.toFloat())}}
        ip.apply();player.apply();game.apply()
    }
    suspend fun apply(c:Context, plan:Plan,exact:Boolean) {
        val lib=LibraryStore.get(c)
        for(item in plan.charts)if(lib.findTrack(item.fp)!=null){
            VionDocuments.restore(c,item.fp,item.map,item.raw,lib.lyrics(item.fp).orEmpty(),item.engine,exact)
        }
        val local=GameLooks.all(c)
        val themes=if(exact)(plan.themes+local).distinctBy{it.id}.take(40) else (local+plan.themes).distinctBy{it.id}.take(40)
        if(plan.themes.isNotEmpty())GameLooks.save(c,themes)
        if(plan.history.isNotEmpty())GameProgress.get(c).restorePortable(plan.history)
        applyPreferences(c,plan.preferences,themes)
    }
}
