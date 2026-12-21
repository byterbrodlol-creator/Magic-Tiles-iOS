package dev.magictiles.android.player

import dev.magictiles.android.model.isEphemeralTrackId
import dev.magictiles.android.model.Track

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaButtonReceiver
import org.json.JSONArray
import java.io.File
import java.util.concurrent.Executors

internal const val OPEN_PLAYBACK_ACTION = "dev.magictiles.android.action.OPEN_PLAYBACK"

internal data class PlaybackBookmark(
    val items:List<MediaItem>, val index:Int, val position:Long, val repeatMode:Int
){
    companion object {
        const val LOCATOR="resumeLocator"
        fun load(context:Context):PlaybackBookmark?=runCatching {
            val values=context.playerPrefs().all
            val data=JSONArray(values["queue"] as? String ?: "[]")
            val queue=(0 until data.length()).mapNotNull{index->runCatching{data.getJSONObject(index).track()}.getOrNull()}
            PlaybackBookmarkSnapshot(queue,values["current"] as? String,values["position"] as? Long ?: 0L,
                values["repeat"] as? Int ?: Player.REPEAT_MODE_OFF,values[LOCATOR] as? String).restore()
        }.getOrNull()
    }
}

internal data class PlaybackBookmarkSnapshot(
    val queue:List<Track>,val current:String?,val position:Long,val repeatMode:Int,val locator:String?
){
    fun restore():PlaybackBookmark?{
        val queue=queue.filter{it.uri.isNotBlank() && !it.id.isEphemeralTrackId()}
        if(queue.isEmpty())return null
        val index=queue.indexOfFirst{it.id==current}
        val duration=queue.getOrNull(index)?.durationMs ?: 0L
        val at=if(index<0 || duration>0 && position>=duration)0L else position.coerceAtLeast(0)
        return PlaybackBookmark(queue.map{it.toMediaItem()},index.coerceAtLeast(0),at,
            repeatMode.coerceIn(Player.REPEAT_MODE_OFF,Player.REPEAT_MODE_ALL))
    }
}

/** Process-wide writer: Android may recreate the service before its prior disk work finishes. */
internal object PlaybackBookmarkPersistence {
    private val writes=BookmarkWriteJournal<PlaybackBookmarkSnapshot>(Executors.newSingleThreadExecutor())
    val serviceOwner get()=writes.owner
    fun open()=writes.open()
    fun close(owner:Long)=writes.close(owner)
    fun restore(ctx:Context):PlaybackBookmark? {
        val live=writes.latest
        // A live empty snapshot means "cleared"; do not fall back to an older on-disk queue.
        return if(live==null)PlaybackBookmark.load(ctx) else live.restore()
    }
    fun resumeHint(ctx:Context):Pair<String,String>?{
        val live=writes.latest
        val id:String?
        val locator:String?
        if(live!=null){id=live.current;locator=live.locator}
        else {
            val values=ctx.playerPrefs().all
            id=values["current"] as? String;locator=values[PlaybackBookmark.LOCATOR] as? String
        }
        return if(id==null || locator==null)null else id to locator
    }
    fun hasSnapshot()=writes.latest!=null
    fun save(ctx:Context,owner:Long,queue:List<Track>?,id:String?,at:Long,repeat:Int,locator:String?){
        val app=ctx.applicationContext
        writes.publish(owner,{previous->PlaybackBookmarkSnapshot(queue ?: previous?.queue.orEmpty(),id,at,repeat,locator)}){snapshot->
            val edit=app.playerPrefs().edit().putString("current",snapshot.current).putLong("position",snapshot.position)
                .putInt("repeat",snapshot.repeatMode).putString(PlaybackBookmark.LOCATOR,snapshot.locator)
            if(queue!=null)edit.putString("queue",JSONArray().apply{snapshot.queue.forEach{put(it.toJson())}}.toString())
            edit.apply()
        }
    }
}

/** Cold starts are for system media-key events and a still-readable local bookmark only.
 * An expired cloud token, missing cached stream, or empty service must not start a FGS. */
@OptIn(UnstableApi::class)
class PlaybackButtonReceiver:BroadcastReceiver(){
    override fun onReceive(context:Context,intent:Intent){
        if(intent.action!=Intent.ACTION_MEDIA_BUTTON)return
        val (id,raw)=PlaybackBookmarkPersistence.resumeHint(context) ?: return
        if(id.isEphemeralTrackId())return
        val uri=Uri.parse(raw)
        // The user library copies imports to app-private files. External streams and
        // ephemeral previews remain resumable only when reopening the player normally.
        if(uri.scheme!="file" || uri.path?.let(::File)?.let{it.isFile && it.length()>0L}!=true)return
        MediaButtonReceiver().onReceive(context,intent)
    }
}
