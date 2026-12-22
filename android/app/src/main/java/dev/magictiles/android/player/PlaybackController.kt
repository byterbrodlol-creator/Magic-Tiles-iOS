package dev.magictiles.android.player

import dev.magictiles.android.model.isEphemeralTrackId

import android.content.ComponentName
import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import dev.magictiles.android.model.Track
import dev.magictiles.android.wave.*
import dev.magictiles.android.settings.AccountClient
import org.json.JSONArray
import java.util.ArrayDeque

internal enum class QueueActivation { Ignore, Unavailable, Cue, Play }

internal fun queueActivation(selected:Track,currentId:String?,preservePlayback:Boolean,playIntent:Boolean):QueueActivation=when{
    preservePlayback&&currentId==selected.id -> QueueActivation.Ignore
    selected.uri.isBlank() -> QueueActivation.Unavailable
    !preservePlayback||playIntent -> QueueActivation.Play
    else -> QueueActivation.Cue
}

class PlaybackController internal constructor(context:Context) {
    private val app=context.applicationContext
    private val prefs=app.playerPrefs()
    private val audio=app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val applicationLooper=Looper.getMainLooper()
    private val handler=Handler(applicationLooper)
    private var disposed=false
    private var player:MediaController?=null
    private val pending=ArrayDeque<(MediaController)->Unit>()
    private val future=MediaController.Builder(app,SessionToken(app,ComponentName(app,PlaybackService::class.java)))
        .setApplicationLooper(applicationLooper).buildAsync()
    var track by mutableStateOf<Track?>(null); private set
    var queue by mutableStateOf<List<Track>>(emptyList()); private set
    var index by mutableIntStateOf(-1); private set
    var playing by mutableStateOf(false); private set
    var buffering by mutableStateOf(false); private set
    var positionMs by mutableLongStateOf(0L); private set
    var durationMs by mutableLongStateOf(0L); private set
    var repeatMode by mutableIntStateOf(Player.REPEAT_MODE_OFF); private set
    var shuffle by mutableIntStateOf(prefs.getInt("shuffle",0)); private set
    var picks by mutableStateOf(prefs.getStringSet("picks",emptySet()).orEmpty().toSet()); private set
    var volume by mutableFloatStateOf(readVolume()); private set
    var error by mutableStateOf<String?>(null); private set
    var sleepUntil by mutableLongStateOf(app.visualPrefs().getLong(SLEEP,0)); private set
    private var naturalOrder:List<String> = runCatching { val a=JSONArray(prefs.getString("original","[]")); (0 until a.length()).map(a::getString) }.getOrDefault(emptyList())
    private var extras=prefs.getStringSet("extras",emptySet()).orEmpty().toSet()
    private var knownLibrary:Set<String> = emptySet()
    private var librarySnapshot:List<Track> = emptyList()
    private var favoritesSnapshot:Set<String> = emptySet()
    private var connectionFailed=false
    private var visible=true
    private val clock=object: Runnable {
        override fun run(){
            val p=player ?: return
            positionMs=p.currentPosition.coerceAtLeast(0)
            durationMs=duration(p); volume=readVolume()
            sleepUntil=app.visualPrefs().getLong(SLEEP,0)
            if(visible) handler.postDelayed(this,if(p.isPlaying) 210 else 900)
        }
    }
    private fun duration(p:Player)=p.duration.takeIf {it!=C.TIME_UNSET && it>0} ?: track?.durationMs ?: 0L
    private val listener=object:Player.Listener {
        override fun onEvents(player:Player,events:Player.Events){
            sync(player,events.containsAny(Player.EVENT_TIMELINE_CHANGED,Player.EVENT_MEDIA_ITEM_TRANSITION,Player.EVENT_MEDIA_METADATA_CHANGED))
        }
        override fun onPlayerError(e:PlaybackException){error=e.localizedMessage ?: e.errorCodeName}
    }
    init {
        future.addListener({
            if(!disposed) runCatching { future.get() }.onSuccess { p ->
                player=p; p.addListener(listener); sync(p,true)
                while(pending.isNotEmpty()) pending.removeFirst()(p)
                clock.run()
            }.onFailure { connectionFailed=true;error=it.localizedMessage ?: "Playback service unavailable"; pending.clear() }
        },ContextCompat.getMainExecutor(app))
    }
    private fun sync(p:Player,timeline:Boolean){
        if(timeline){
            queue=(0 until p.mediaItemCount).map {p.getMediaItemAt(it).asTrack()}
        }
        track=p.currentMediaItem?.asTrack(); index=if(track==null) -1 else p.currentMediaItemIndex
        playing=p.playWhenReady && p.playbackState!=Player.STATE_ENDED; buffering=p.playbackState==Player.STATE_BUFFERING
        repeatMode=p.repeatMode; positionMs=p.currentPosition.coerceAtLeast(0); durationMs=duration(p)
    }
    /** Flows may resume on the producer's thread. Media3 and this wrapper's mutable state share one owner. */
    private fun onPlaybackThread(block:()->Unit){
        if(Looper.myLooper()===applicationLooper)block() else handler.post{block()}
    }
    private fun cmd(block:(MediaController)->Unit)=onPlaybackThread{
        if(disposed||connectionFailed)return@onPlaybackThread
        val p=player
        if(p!=null)block(p) else pending.addLast(block)
    }
    fun setVisible(active:Boolean)=onPlaybackThread{
        if(disposed)return@onPlaybackThread
        visible=active;handler.removeCallbacks(clock);if(active)clock.run()
    }
    internal fun updateFavorites(favorites:Set<String>)=onPlaybackThread{
        if(!disposed)favoritesSnapshot=favorites
    }
    fun play(tracks:List<Track>,index:Int)=startLibraryQueue(tracks,index,preservePlayback=false)

    /** A Spectrum song row selects an item; explicit Play and the Apple rows start playback. */
    internal fun selectSpectrumLibraryTrack(tracks:List<Track>,index:Int)=
        startLibraryQueue(tracks,index,preservePlayback=true)

    private fun startLibraryQueue(tracks:List<Track>,index:Int,preservePlayback:Boolean){
        val selected=tracks.getOrNull(index) ?: return
        cmd { p->
            // An already selected Spectrum row does not inspect or rebind its media locator.
            val activation=queueActivation(selected,p.currentMediaItem?.mediaId,preservePlayback,
                p.playWhenReady&&p.playbackState!=Player.STATE_ENDED)
            if(activation==QueueActivation.Ignore||activation==QueueActivation.Unavailable)return@cmd
            val source=tracks.filter {it.uri.isNotBlank()}.distinctBy {it.id}
            val list=QueuePlan.startingAt(source,selected)
            if(activation==QueueActivation.Cue)p.pause()
            error=null
            val temporary=selected.id.isEphemeralTrackId()
            val actual=if(temporary)list else {
                picks=emptySet();extras=emptySet();naturalOrder=list.drop(1).map{it.id}
                val tail=if(shuffle==0)list.drop(1)else QueuePlan.shuffled(list.drop(1))
                val ordered=if(shuffle==2)smartTail(listOf(selected),tail,librarySnapshot,favoritesSnapshot)else tail
                persistMix();list.take(1)+ordered
            }
            p.setMediaItems(actual.map{it.toMediaItem()},0,0L);p.prepare()
            if(activation==QueueActivation.Play)p.play()
        }
    }
    internal fun reconcile(source:List<Track>){cmd{p->
        val valid=source.filter{it.uri.isNotBlank()}.distinctBy{it.id}
        librarySnapshot=valid
        val indexed=valid.associateBy{it.id}
        val removed=knownLibrary-indexed.keys
        knownLibrary=indexed.keys
        for(i in p.mediaItemCount-1 downTo 0){
            val old=p.getMediaItemAt(i).asTrack()
            if (old.id in removed) {
                p.removeMediaItem(i)
            } else {
                val updated = indexed[old.id]
                if (updated != null && updated != old) {
                    p.replaceMediaItem(i, updated.toMediaItem())
                }
            }
        }
        if(p.mediaItemCount==0 && valid.isNotEmpty()){
            p.setMediaItems(valid.map{it.toMediaItem()},0,0L)
        }
    }}
    fun toggle(){cmd{p->if(p.playWhenReady && p.playbackState!=Player.STATE_ENDED)p.pause() else {
        if(p.playbackState==Player.STATE_ENDED)p.seekToDefaultPosition(0)
        if(p.playbackState==Player.STATE_IDLE)p.prepare();p.play()
    }}}
    fun pause(){cmd{it.pause()}}
    fun stop(){cmd{it.pause();it.stop()}}
    fun next(){cmd{p->if(p.mediaItemCount>1)p.seekToDefaultPosition((p.currentMediaItemIndex+1)%p.mediaItemCount)else if(p.mediaItemCount==1)p.seekTo(0)}}
    fun previous(){cmd{p->if(p.mediaItemCount>1)p.seekToDefaultPosition((p.currentMediaItemIndex+p.mediaItemCount-1)%p.mediaItemCount)else if(p.mediaItemCount==1)p.seekTo(0)}}
    fun seek(to:Long){cmd{p->val time=to.coerceIn(0,duration(p).coerceAtLeast(0));p.seekTo(time);positionMs=time}}
    fun select(at:Int){cmd{p->if(at in 0 until p.mediaItemCount){
        val next=p.currentMediaItemIndex+1
        val dest=if(at>next){p.moveMediaItem(at,next);next}else at
        p.seekToDefaultPosition(dest);if(p.playbackState==Player.STATE_IDLE)p.prepare();p.play()
    }}}
    fun remove(at:Int){cmd{p->if(at>p.currentMediaItemIndex && at<p.mediaItemCount){
        val id=p.getMediaItemAt(at).mediaId;p.removeMediaItem(at);picks=picks-id;extras=extras-id;naturalOrder=naturalOrder-id;persistMix()
    }}}
    fun move(from:Int,to:Int){cmd{p->val range=(p.currentMediaItemIndex+1) until p.mediaItemCount;if(from in range && to in range && from!=to){
        val a=p.getMediaItemAt(from).mediaId;val b=p.getMediaItemAt(to).mediaId;p.moveMediaItem(from,to)
        if(shuffle!=0 && a in naturalOrder && b in naturalOrder){
            naturalOrder=naturalOrder.toMutableList().apply{remove(a);add(indexOf(b)+(if(from<to)1 else 0),a)};persistMix()
        }
    }}}
    fun enqueue(track:Track,next:Boolean=false)=enqueueInternal(track,next,startOnEmpty=true)
    // A provider import can add a recording to the queue without starting playback.
    internal fun queueImported(track:Track,next:Boolean)=enqueueInternal(track,next,startOnEmpty=false)
    private fun enqueueInternal(track:Track,next:Boolean,startOnEmpty:Boolean){cmd{p->
        if(p.mediaItemCount==0){
            if(startOnEmpty)play(listOf(track),0)
            else if(track.uri.isNotBlank()){p.pause();p.addMediaItem(track.toMediaItem())}
            return@cmd
        }
        if(p.currentMediaItem?.mediaId==track.id)return@cmd
        val existing=(p.currentMediaItemIndex+1 until p.mediaItemCount).firstOrNull{p.getMediaItemAt(it).mediaId==track.id}
        val at=if(next)p.currentMediaItemIndex+1 else p.mediaItemCount
        if(existing!=null){if(next)p.moveMediaItem(existing,at.coerceAtMost(p.mediaItemCount-1))else return@cmd} else p.addMediaItem(at,track.toMediaItem())
        if(shuffle!=0){naturalOrder=if(next)listOf(track.id)+(naturalOrder-track.id) else (naturalOrder+track.id).distinct()
            picks=picks-track.id;extras=extras-track.id;persistMix()}
    }}
    fun cycleRepeat(){cmd{p->p.repeatMode=when(p.repeatMode){Player.REPEAT_MODE_OFF->Player.REPEAT_MODE_ALL;Player.REPEAT_MODE_ALL->Player.REPEAT_MODE_ONE;else->Player.REPEAT_MODE_OFF}}}
    private fun smartTail(played:List<Track>,rest:List<Track>,library:List<Track>,favorites:Set<String>):List<Track>{
        val current=played.lastOrNull() ?: return rest
        val profile=WaveProfile(app,AccountClient.get(app).profile.value?.optString("id") ?: "guest")
        val candidates=library.filter { it.uri.isNotBlank() && !it.uri.startsWith("content://"+app.packageName+".cloud") }
            .map { WSong(it.id,it.title,it.artist,(it.durationMs/1000).toInt(),genre=it.genre,year=it.year) }
        val preferred=library.filter{it.id in favorites}.map{it.artist}+listOf(current.artist)
        val ranked=WaveRank.plan(candidates,played.map{WaveRank.identity(it.title,it.artist)}.toSet(),
            profile.textSet("blocked"),emptyList(),profile.history(),preferred,Mood.Any,System.currentTimeMillis(),current.artist).map{it.id}
        val prevPicks=picks
        val run=played.takeLast(3).asReversed().takeWhile {it.id !in prevPicks}.size
        val mix=QueuePlan.mix(rest.map{it.id},ranked,played.map{it.id}.toSet(),preceding=run)
        picks=mix.picks+prevPicks.intersect(played.map{it.id}.toSet());extras=mix.picks-rest.map{it.id}.toSet()
        val byId=(library+rest).associateBy {it.id};return mix.upcoming.mapNotNull(byId::get)
    }
    fun randomizeUpcoming(){cmd{p->
        val i=p.currentMediaItemIndex+1;if(i<1 || p.mediaItemCount-i<2)return@cmd
        val played=(0 until i).map{p.getMediaItemAt(it).asTrack()}
        val rest=QueuePlan.shuffled((i until p.mediaItemCount).map{p.getMediaItemAt(it).asTrack()})
        val actual=if(shuffle==2)smartTail(played,rest.filterNot{it.id in extras},librarySnapshot,favoritesSnapshot)else rest
        if(shuffle==1)naturalOrder=actual.map{it.id}
        p.replaceMediaItems(i,p.mediaItemCount,actual.map{it.toMediaItem()});persistMix()
    }}
    fun cycleShuffle(library:List<Track>,favorites:Set<String>){cmd{p->
        val base=(0 until p.mediaItemCount).map{p.getMediaItemAt(it).asTrack()}
        if(base.isEmpty())return@cmd
        val boundary=p.currentMediaItemIndex+1
        val rest=base.drop(boundary)
        val arranged=when(shuffle){
            0->{naturalOrder=rest.map{it.id};shuffle=1;QueuePlan.shuffled(rest)}
            1->{shuffle=2;smartTail(base.take(boundary),rest,library,favorites)}
            else->{val byId=rest.associateBy{it.id};val restored=QueuePlan.restore(rest.map{it.id},naturalOrder,extras)
                picks=picks.intersect(setOf(base[boundary-1].id));extras=emptySet();shuffle=0;restored.mapNotNull(byId::get)}
        }
        p.replaceMediaItems(boundary,p.mediaItemCount,arranged.map{it.toMediaItem()});persistMix()
    }}
    private fun persistMix(){prefs.edit().putInt("shuffle",shuffle).putStringSet("picks",picks).putStringSet("extras",extras)
        .putString("original",JSONArray(naturalOrder).toString()).apply()}
    fun setSleep(minutes:Int)=onPlaybackThread{
        if(disposed)return@onPlaybackThread
        sleepUntil=if(minutes==0)0 else System.currentTimeMillis()+minutes.coerceIn(1,60)*60_000L
        app.visualPrefs().edit().putLong(SLEEP,sleepUntil).apply()
    }
    private fun readVolume()=audio.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat()/audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
    fun adjustSystemVolume(value:Float)=onPlaybackThread{
        if(disposed)return@onPlaybackThread
        val max=audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if(!audio.isVolumeFixed)runCatching{audio.setStreamVolume(AudioManager.STREAM_MUSIC,(value.coerceIn(0f,1f)*max+0.5f).toInt(),0)}
        volume=readVolume()
    }
    fun clearError()=onPlaybackThread{if(!disposed)error=null}
    fun release()=onPlaybackThread{
        if(disposed)return@onPlaybackThread
        disposed=true;pending.clear();handler.removeCallbacks(clock)
        player?.removeListener(listener);MediaController.releaseFuture(future);player=null
    }
}
@Composable fun rememberPlayback():PlaybackController {
    val context=LocalContext.current.applicationContext
    val ctl=remember(context){PlaybackController(context)}
    LaunchedEffect(ctl,context){
        dev.magictiles.android.library.LibraryStore.get(context).observeTracks().collect { ctl.reconcile(it) }
    }
    LaunchedEffect(ctl,context){
        dev.magictiles.android.library.LibraryStore.get(context).observeFavorites().collect {ctl.updateFavorites(it)}
    }
    val owner=androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner,ctl) {
        val obs=androidx.lifecycle.LifecycleEventObserver{_,event->when(event){
            androidx.lifecycle.Lifecycle.Event.ON_START->ctl.setVisible(true)
            androidx.lifecycle.Lifecycle.Event.ON_STOP->ctl.setVisible(false)
            else->Unit
        }}
        owner.lifecycle.addObserver(obs)
        onDispose {owner.lifecycle.removeObserver(obs)}
    }
    DisposableEffect(ctl){onDispose{ctl.release()}}
    return ctl
}
