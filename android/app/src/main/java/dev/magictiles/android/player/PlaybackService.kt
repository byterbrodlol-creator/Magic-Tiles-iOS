package dev.magictiles.android.player

import dev.magictiles.android.model.isEphemeralTrackId

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Bundle
import android.content.SharedPreferences
import androidx.media3.session.CommandButton
import androidx.media3.session.SessionError
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import dev.magictiles.android.MainActivity
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.settings.MagicStrings
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collect
import com.google.common.util.concurrent.SettableFuture
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import dev.magictiles.android.sources.CloudPlaybackUri
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import dev.magictiles.android.settings.ListeningHistory
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors

internal const val PREFS = "native_player"
internal const val SLEEP = "sleepUntil"
internal fun Context.playerPrefs() = getSharedPreferences(PREFS, Context.MODE_PRIVATE)

/** The player belongs to the service, never to an Activity or a recomposing screen. */
@androidx.annotation.OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {
    private lateinit var player: ExoPlayer
    private lateinit var session: MediaSession
    private lateinit var history: ListeningHistory
    private lateinit var fades: FadeDeck
    private val musicAttributes=AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build()
    private val clock = Handler(Looper.getMainLooper())
    private val serviceScope=CoroutineScope(SupervisorJob()+Dispatchers.Main.immediate)
    private val favCommand=SessionCommand("dev.magictiles.android.FAVORITE_CURRENT",Bundle.EMPTY)
    private var favorites:Set<String> = emptySet()
    private var favoriteButton:Pair<String,Boolean>?=null
    private val prefWatch=SharedPreferences.OnSharedPreferenceChangeListener{_,key->if(key=="lockFavorite")refreshFavorite()}
    private fun refreshFavorite(){
        if(!::session.isInitialized)return
        val id=player.currentMediaItem?.mediaId
        val state=if(id==null || id.isEphemeralTrackId() || !visualPrefs().getBoolean("lockFavorite",true))null else id to (id in favorites)
        if(favoriteButton==state)return
        favoriteButton=state
        val lang=getSharedPreferences("interface",Context.MODE_PRIVATE).getString("language","system") ?: "system"
        val title=MagicStrings.translate(this,if(state?.second==true)"Remove from favorites" else "Add to favorites",if(lang=="system")resources.configuration.locales[0].language else lang)
        session.setMediaButtonPreferences(if(state==null)emptyList()else listOf(CommandButton.Builder(
            if(state.second)CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED
        ).setSessionCommand(favCommand).setDisplayName(title).build()))
    }
    private var lastSave = 0L
    private var previousPosition = 0L
    private var previousId: String? = null
    private val writer = Executors.newSingleThreadExecutor()

    private val tick = object: Runnable {
        override fun run() {
            val sleepAt = visualPrefs().getLong(SLEEP,0)
            if (sleepAt > 0 && System.currentTimeMillis() >= sleepAt) {
                player.pause()
                visualPrefs().edit().remove(SLEEP).apply()
            }
            sample()
            if(player.isPlaying && SystemClock.elapsedRealtime()-lastSave>=10_000) save(false)
            clock.postDelayed(this,1000)
        }
    }

    private val listener = object: Player.Listener {
        override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason:Int) {
            if(::fades.isInitialized)fades.invalidate()
            val old = oldPosition.mediaItem ?: return
            val new = newPosition.mediaItem
            if (old.mediaId == new?.mediaId && reason == Player.DISCONTINUITY_REASON_SEEK) {
                history.seek(old.asTrack(),oldPosition.positionMs,newPosition.positionMs,player.isPlaying,duration())
            } else if(old.mediaId != new?.mediaId || reason==Player.DISCONTINUITY_REASON_AUTO_TRANSITION) {
                val why=when {
                    reason==Player.DISCONTINUITY_REASON_AUTO_TRANSITION -> "natural"
                    reason==Player.DISCONTINUITY_REASON_SEEK && newPosition.mediaItemIndex > oldPosition.mediaItemIndex -> "next"
                    reason==Player.DISCONTINUITY_REASON_SEEK && newPosition.mediaItemIndex < oldPosition.mediaItemIndex -> "previous"
                    else -> "selection"
                }
                history.finish(why, oldPosition.positionMs)
                previousId = null
            }
        }
        override fun onTimelineChanged(timeline:androidx.media3.common.Timeline,reason:Int){
            if(::fades.isInitialized && reason==Player.TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED)fades.invalidate()
        }
        override fun onEvents(player: Player, events: Player.Events) {
            if(events.contains(Player.EVENT_MEDIA_ITEM_TRANSITION))refreshFavorite()
            if(::fades.isInitialized && events.containsAny(Player.EVENT_PLAYBACK_STATE_CHANGED,Player.EVENT_REPEAT_MODE_CHANGED,Player.EVENT_IS_PLAYING_CHANGED,Player.EVENT_PLAY_WHEN_READY_CHANGED,Player.EVENT_TIMELINE_CHANGED))fades.signal()
            if (events.containsAny(Player.EVENT_PLAY_WHEN_READY_CHANGED,Player.EVENT_POSITION_DISCONTINUITY,
                    Player.EVENT_MEDIA_ITEM_TRANSITION,Player.EVENT_PLAYBACK_STATE_CHANGED,Player.EVENT_IS_PLAYING_CHANGED)) sample()
            if (events.containsAny(Player.EVENT_TIMELINE_CHANGED,Player.EVENT_MEDIA_ITEM_TRANSITION,Player.EVENT_REPEAT_MODE_CHANGED)) save(true)
            else if (events.containsAny(Player.EVENT_POSITION_DISCONTINUITY,Player.EVENT_IS_PLAYING_CHANGED)) save(false)
        }
    }
    private fun duration() = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: player.currentMediaItem?.asTrack()?.durationMs ?: 0L
    private fun sample() {
        val track=player.currentMediaItem?.asTrack() ?: return
        previousId=track.id; previousPosition=player.currentPosition.coerceAtLeast(0)
        history.sample(track,previousPosition,player.isPlaying,duration())
        if(player.playbackState==Player.STATE_ENDED){ history.finish("natural",previousPosition); previousId=null }
    }

    private fun appController(controller:MediaSession.ControllerInfo)=controller.uid==applicationInfo.uid
    private fun approvedController(controller:MediaSession.ControllerInfo)=appController(controller)||controller.isTrusted

    override fun onCreate() {
        super.onCreate()
        history=ListeningHistory(this)
        player=buildPlayer(true)
        restore()
        val cb = object: MediaSession.Callback {
            override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
                if(!approvedController(controller)) return MediaSession.ConnectionResult.reject()
                val base = super.onConnect(session,controller)
                val safe=if(appController(controller))base.availablePlayerCommands else base.availablePlayerCommands.buildUpon()
                    .remove(Player.COMMAND_CHANGE_MEDIA_ITEMS).remove(Player.COMMAND_SET_MEDIA_ITEM).build()
                return MediaSession.ConnectionResult.AcceptedResultBuilder(session).setAvailablePlayerCommands(safe)
                    .setAvailableSessionCommands(base.availableSessionCommands.buildUpon().add(favCommand).build()).build()
            }
            override fun onCustomCommand(session:MediaSession,controller:MediaSession.ControllerInfo,customCommand:SessionCommand,args:Bundle):ListenableFuture<SessionResult>{
                if(customCommand!=favCommand)return super.onCustomCommand(session,controller,customCommand,args)
                val id=player.currentMediaItem?.mediaId
                if(id==null || id.isEphemeralTrackId() || !visualPrefs().getBoolean("lockFavorite",true))return Futures.immediateFuture(SessionResult(SessionError.ERROR_NOT_SUPPORTED))
                val result=SettableFuture.create<SessionResult>()
                serviceScope.launch{
                    val changed=runCatching { LibraryStore.get(this@PlaybackService).toggleFavorite(id) }.isSuccess
                    result.set(SessionResult(if(changed)SessionResult.RESULT_SUCCESS else SessionError.ERROR_UNKNOWN))
                };return result
            }
            override fun onPlaybackResumption(session:MediaSession,controller:MediaSession.ControllerInfo):ListenableFuture<MediaSession.MediaItemsWithStartPosition>{
                if(!approvedController(controller))return Futures.immediateFailedFuture(SecurityException("Untrusted media controller"))
                val bookmark=PlaybackBookmark.load(this@PlaybackService)
                    ?: return Futures.immediateFailedFuture(IllegalStateException("No saved playback queue"))
                return Futures.immediateFuture(MediaSession.MediaItemsWithStartPosition(bookmark.items,bookmark.index,bookmark.position))
            }
            override fun onAddMediaItems(session: MediaSession, controller:MediaSession.ControllerInfo, mediaItems: List<MediaItem>): ListenableFuture<List<MediaItem>> {
                val mapped=mediaItems.mapNotNull { item ->
                    val uri=item.requestMetadata.mediaUri ?: item.localConfiguration?.uri ?: return@mapNotNull null
                    if(uri.scheme !in setOf("https","content","file","android.resource")) return@mapNotNull null
                    item.buildUpon().setUri(uri).build()
                }
                return Futures.immediateFuture(mapped)
            }
        }
        session=MediaSession.Builder(this,player).setCallback(cb).apply {
            val intent=Intent(this@PlaybackService,MainActivity::class.java)
                .setAction(OPEN_PLAYBACK_ACTION).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            setSessionActivity(PendingIntent.getActivity(this@PlaybackService,0,intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        }.build()
        fades=FadeDeck(this,{player},::buildPlayer,::promote)
        player.addListener(listener);fades.signal()
        visualPrefs().registerOnSharedPreferenceChangeListener(prefWatch)
        serviceScope.launch { LibraryStore.get(this@PlaybackService).observeFavorites().collect {favorites=it;refreshFavorite()} }
        clock.post(tick)
    }
    private fun buildPlayer(focus:Boolean):ExoPlayer{
        // Resolve at open time on Media3's loader, not on the service/UI looper. The library
        // and session still identify the original resource; an absent compact copy is a no-op.
        val upstream=ResolvingDataSource.Factory(DefaultDataSource.Factory(this)){spec->
            val source=spec.uri.toString()
            val playable=CloudPlaybackUri.forPlayer(this,source)
            if(source==playable)spec else spec.withUri(Uri.parse(playable))
        }
        return ExoPlayer.Builder(this).setMediaSourceFactory(DefaultMediaSourceFactory(upstream)).build().apply{
        setAudioAttributes(musicAttributes,focus);setHandleAudioBecomingNoisy(true);setWakeMode(C.WAKE_MODE_LOCAL)
        volume=visualPrefs().getFloat("volume",1f).coerceIn(0f,1f)
        }
    }
    private fun promote(incoming:ExoPlayer){
        val outgoing=player
        history.finish("transition",outgoing.currentPosition);previousId=null
        outgoing.removeListener(listener);outgoing.volume=0f;outgoing.pause()
        outgoing.setAudioAttributes(musicAttributes,false)
        player=incoming;session.setPlayer(incoming);incoming.addListener(listener)
        incoming.setAudioAttributes(musicAttributes,true);incoming.play();outgoing.release()
        sample();save(true);refreshFavorite()
    }
    override fun onGetSession(controllerInfo:MediaSession.ControllerInfo) = session

    private fun restore() {
        val bookmark=PlaybackBookmark.load(this) ?: return
        player.setMediaItems(bookmark.items,bookmark.index,bookmark.position)
        player.repeatMode=bookmark.repeatMode
    }
    private fun save(full:Boolean) {
        val current=player.currentMediaItem?.mediaId
        // A temporary discovery is not a permanent local file. Preserve the previous bookmark.
        if(current?.isEphemeralTrackId()==true)return
        val at=player.currentPosition.coerceAtLeast(0); val repeat=player.repeatMode
        val resumeUri=player.currentMediaItem?.requestMetadata?.mediaUri?.toString()
        val list= if(full) (0 until player.mediaItemCount).map { player.getMediaItemAt(it).asTrack() }.filterNot{it.id.isEphemeralTrackId()} else null
        lastSave=SystemClock.elapsedRealtime()
        writer.execute {
            val edit=playerPrefs().edit().putString("current",current).putLong("position",at).putInt("repeat",repeat).putString(PlaybackBookmark.LOCATOR,resumeUri)
            if(list!=null) edit.putString("queue",JSONArray().apply { list.forEach { put(it.toJson()) } }.toString())
            edit.apply()
        }
    }
    override fun onDestroy() {
        clock.removeCallbacksAndMessages(null)
        previousId?.let { history.finish("stop",player.currentPosition.coerceAtLeast(0)) }
        save(true);fades.close();serviceScope.cancel();visualPrefs().unregisterOnSharedPreferenceChangeListener(prefWatch)
        player.removeListener(listener); session.release(); player.release(); writer.shutdown()
        super.onDestroy()
    }
}
