package dev.magictiles.android.player

import android.content.Context
import android.content.SharedPreferences
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import androidx.media3.common.*
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.*
import org.json.JSONObject

internal fun Context.visualPrefs()=getSharedPreferences("magic.settings",Context.MODE_PRIVATE)
internal fun SharedPreferences.fadeEdit(id:String):FadeEdit? = getString("trackFade."+id,null)?.let{raw->runCatching{
    val j=JSONObject(raw);FadeEdit(j.getString("mode"),j.getLong("start"),j.getLong("end"),j.getString("curve"))
}.getOrNull()}
internal fun SharedPreferences.storeFade(id:String,edit:FadeEdit?){
    val k="trackFade."+id
    edit().apply {if(edit==null)remove(k)else putString(k,JSONObject().put("mode",edit.mode).put("start",edit.start).put("end",edit.end).put("curve",edit.curve).toString())
        if(edit!=null && edit.mode!="off") putBoolean("crossfade",true)
    }.apply()
}

/** At most one prepared successor. Both decks run locally and the system session follows the audible deck. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class FadeDeck(
    private val context:Context,
    private val source:()->ExoPlayer,
    private val build:(Boolean)->ExoPlayer,
    private val promote:(ExoPlayer)->Unit
){
    private val scope=CoroutineScope(SupervisorJob()+Dispatchers.Main.immediate)
    private val handler=Handler(Looper.getMainLooper())
    private val prefs=context.visualPrefs()
    private var job:Job?=null
    private var deck:ExoPlayer?=null
    private var plan:FadePlan?=null
    private var key:Pair<String,String>?=null
    private var launchedAt:Long?=null
    private var closed=false
    private val update=Runnable{step()}
    private val prefsListener=SharedPreferences.OnSharedPreferenceChangeListener{_,k->
        if(k=="volume")step() else if(k!=null && (k.startsWith("crossfade") || k.startsWith("trackFade.") || k in setOf("beatSync","silenceDB"))) invalidate()
    }
    private val level get()=prefs.getFloat("volume",1f).coerceIn(0f,1f)
    init {prefs.registerOnSharedPreferenceChangeListener(prefsListener)}
    private fun locator(m:MediaItem)=m.requestMetadata.mediaUri ?: m.localConfiguration?.uri
    private fun currentPair(p:Player):Pair<String,String>?{
        if(!prefs.getBoolean("crossfade",false)||p.repeatMode==Player.REPEAT_MODE_ONE)return null
        val from=p.currentMediaItem ?: return null
        val next=p.nextMediaItemIndex
        if(next !in 0 until p.mediaItemCount || next==p.currentMediaItemIndex)return null
        val to=p.getMediaItemAt(next)
        fun eligible(item:MediaItem):Boolean{
            val raw=locator(item)?.toString().orEmpty()
            return supportsLocalCrossfade(raw,item.mediaId,context.packageName) ||
                indexedPinCandidate(raw,item.mediaId,context.packageName)
        }
        return if(eligible(from) && eligible(to) && from.mediaId!=to.mediaId) from.mediaId to to.mediaId else null
    }
    private fun clear(){
        handler.removeCallbacks(update);job?.cancel();job=null
        deck?.release();deck=null;plan=null;launchedAt=null;key=null;source().volume=level
    }
    fun invalidate(){if(!closed){clear();handler.post(update)}}
    fun signal(){if(!closed){handler.removeCallbacks(update);handler.post(update)}}
    private fun step(){
        if(closed)return
        handler.removeCallbacks(update)
        val p=source();val pair=currentPair(p)
        if(pair!=key){clear();if(pair!=null && p.duration>0)prepare(p,pair)}
        if(launchedAt==null)p.volume=level
        val d=deck;val cue=plan
        if(d==null || cue==null)return
        if(d.playerError!=null || d.playbackState==Player.STATE_ENDED){clear();key=pair;return}
        if(!p.isPlaying){d.pause();return}
        if(d.playbackState!=Player.STATE_READY){handler.postDelayed(update,100);return}
        val pos=p.currentPosition
        if(pos<cue.startMs){handler.postDelayed(update,(cue.startMs-pos).coerceIn(30,30000));return}
        if(pos>=cue.endMs && launchedAt==null){clear();key=pair;return}
        if(launchedAt==null){launchedAt=pos;d.volume=0f}
        d.play()
        // Promote just ahead of the source's native auto-transition; never promote an unready deck.
        if(pos>=cue.endMs-30 && d.isPlaying){
            val next=p.nextMediaItemIndex
            if(next !in 0 until p.mediaItemCount || d.currentMediaItem?.mediaId!=p.getMediaItemAt(next).mediaId){
                clear();return
            }
            // Only the verified local successor was visible to the second decoder during
            // fade preparation. Add the rest now, preserving its active MediaSource/buffer.
            if(next>0)d.addMediaItems(0,(0 until next).map{p.getMediaItemAt(it)})
            if(next+1<p.mediaItemCount)d.addMediaItems((next+1 until p.mediaItemCount).map{p.getMediaItemAt(it)})
            job=null;deck=null;plan=null;key=null;launchedAt=null
            d.volume=level
            // Preserve a repeat change made by the system transport after this deck was primed.
            d.repeatMode=p.repeatMode
            promote(d);handler.post(update);return
        }
        val gain=cue.gains(pos,launchedAt ?: cue.startMs);p.volume=level*gain.first;d.volume=level*gain.second
        handler.postDelayed(update,24)
    }
    private fun prepare(p:ExoPlayer,pair:Pair<String,String>){
        val from=p.currentMediaItem ?: return;val idx=p.nextMediaItemIndex
        val to=p.getMediaItemAt(idx)
        val fromRequest=locator(from)?.toString() ?: return
        val toRequest=locator(to)?.toString() ?: return
        val opt=FadeOptions(prefs.getBoolean("crossfade",false),(prefs.getFloat("crossfadeSeconds",5f)*1000).toLong(),
            prefs.getString("crossfadeCurve","equalPower") ?: "equalPower",prefs.getString("crossfadePoint","end") ?: "end",
            prefs.getBoolean("beatSync",false),prefs.getFloat("silenceDB",-55f).toDouble())
        val edit=prefs.fadeEdit(from.mediaId)
        key=pair
        if(edit?.mode=="off")return
        val total=p.duration
        job=scope.launch {
            val u=LocalAnalysisInput.resolve(context,fromRequest,from.mediaId) ?: return@launch
            val v=LocalAnalysisInput.resolve(context,toRequest,to.mediaId) ?: return@launch
            val toMs=to.asTrack().durationMs.takeIf{it>0} ?: withContext(Dispatchers.IO){
                val r=MediaMetadataRetriever()
                try { r.setDataSource(context,v);r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L }
                catch(_:Exception){0L} finally{r.release()}
            }
            val analysis=edit?.mode!="manual" && (opt.silenceDb> -80 || opt.beatSync || opt.point=="beats")
            val out=if(analysis)FadeProbe.inspect(context,u,total)else FadeEvidence()
            val into=if(analysis && (opt.beatSync||opt.point=="beats") && out.bpm!=null)FadeProbe.inspect(context,v,toMs)else FadeEvidence()
            if(indexedPinCandidate(toRequest,to.mediaId,context.packageName) &&
                LocalAnalysisInput.resolve(context,toRequest,to.mediaId)!=v)return@launch
            if(!isActive || p!==source() || pair!=currentPair(p))return@launch
            val cue=FadePlan.make(opt,edit,total,toMs,out,into,p.currentPosition) ?: return@launch
            if(cue.endMs<=p.currentPosition)return@launch
            val d=build(false)
            try {
                d.volume=0f
                // Keep requestMetadata pointing to the catalog URI. The decoder sees the
                // exact file instead: a removed/corrupt pin fails without a network fallback.
                d.setMediaItem(to.buildUpon().setUri(v).build())
                d.prepare();deck=d;plan=cue;signal()
            }catch(_:RuntimeException){d.release()}
        }
    }
    fun close(){closed=true;prefs.unregisterOnSharedPreferenceChangeListener(prefsListener);clear();scope.cancel()}
}
