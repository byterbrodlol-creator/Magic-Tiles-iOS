package dev.magictiles.android.player

import dev.magictiles.android.model.isEphemeralTrackId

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

internal const val OPEN_PLAYBACK_ACTION = "dev.magictiles.android.action.OPEN_PLAYBACK"

internal data class PlaybackBookmark(
    val items:List<MediaItem>, val index:Int, val position:Long, val repeatMode:Int
){
    companion object {
        const val LOCATOR="resumeLocator"
        fun load(context:Context):PlaybackBookmark?=runCatching {
            val prefs=context.playerPrefs();val data=JSONArray(prefs.getString("queue","[]") ?: "[]")
            val items=(0 until data.length()).mapNotNull{index->runCatching{data.getJSONObject(index).track()}.getOrNull()}
                .filter{it.uri.isNotBlank() && !it.id.isEphemeralTrackId()}.map{it.toMediaItem()}
            if(items.isEmpty())return null
            val index=items.indexOfFirst{it.mediaId==prefs.getString("current",null)}
            val duration=items.getOrNull(index)?.mediaMetadata?.extras?.getLong("durationMs") ?: 0L
            val stored=prefs.getLong("position",0).coerceAtLeast(0)
            val position=if(index<0 || duration>0 && stored>=duration)0L else stored
            PlaybackBookmark(items,index.coerceAtLeast(0),position,
                prefs.getInt("repeat",Player.REPEAT_MODE_OFF).coerceIn(Player.REPEAT_MODE_OFF,Player.REPEAT_MODE_ALL))
        }.getOrNull()
    }
}

/** Cold starts are for system media-key events and a still-readable local bookmark only.
 * An expired cloud token, missing cached stream, or empty service must not start a FGS. */
@OptIn(UnstableApi::class)
class PlaybackButtonReceiver:BroadcastReceiver(){
    override fun onReceive(context:Context,intent:Intent){
        if(intent.action!=Intent.ACTION_MEDIA_BUTTON)return
        val prefs=context.playerPrefs()
        val id=prefs.getString("current",null) ?: return
        if(id.isEphemeralTrackId())return
        val raw=prefs.getString(PlaybackBookmark.LOCATOR,null) ?: return
        val uri=Uri.parse(raw)
        // The user library copies imports to app-private files. External streams and
        // ephemeral previews remain resumable only when reopening the player normally.
        if(uri.scheme!="file" || uri.path?.let(::File)?.let{it.isFile && it.length()>0L}!=true)return
        MediaButtonReceiver().onReceive(context,intent)
    }
}
