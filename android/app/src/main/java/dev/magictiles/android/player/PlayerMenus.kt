package dev.magictiles.android.player

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import dev.magictiles.android.library.LibraryDialog
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import dev.magictiles.android.model.isEphemeralTrackId
import dev.magictiles.android.settings.tr
import dev.magictiles.android.wave.WavePreviewSaves
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Stable internal class AppleTrackMenu {
    var target by mutableStateOf<Track?>(null);private set
    var popup by mutableStateOf(false);private set
    var detail by mutableStateOf<PlayerMenuItem?>(null);private set
    fun open(track:Track){target=track;detail=null;popup=true}
    fun close(){popup=false;detail=null;target=null}
    fun show(action:PlayerMenuItem){popup=false;detail=action}
}

/** A single implementation at the mini long press and full ellipsis anchors. */
@Composable internal fun AppleTrackMenu.Anchor(ctl:PlaybackController,onLibrary:(()->Unit)?,onSettings:(()->Unit)?){
    val scope=rememberCoroutineScope()
    var failure by remember{mutableStateOf<String?>(null)}
    failure?.let{message->
        AlertDialog(onDismissRequest={failure=null;close()},title={Text(tr("Offline playback failed"))},
            text={Text(message)},confirmButton={TextButton(onClick={failure=null;close()}){Text(tr("Close"))}})
    }
    val track=target ?: return
    val context=LocalContext.current.applicationContext
    val store=remember(context){LibraryStore.get(context)}
    var saved by remember(track.id){mutableStateOf<Track?>(null)}
    val temporary=track.id.isEphemeralTrackId()
    val wave=wavePlayerSaveState(track)
    val favorites by remember(store){store.observeFavorites()}.collectAsState(emptySet())
    LaunchedEffect(store,track.id){if(!temporary)saved=store.findTrack(track.id)}
    LaunchedEffect(ctl.track?.id,popup){if(popup&&ctl.track?.id!=track.id)close()}
    val fade=rememberLocalAnalysisAvailable(track,popup||detail==PlayerMenuItem.Fade)
    val duration=if(ctl.track?.id==track.id)ctl.durationMs else track.durationMs
    val canFade=fade&&duration>=100
    val upcoming=(ctl.queue.size-ctl.index-1).coerceAtLeast(0)
    val available=applePlayerActions(upcoming,saved!=null,canFade,temporary,onLibrary!=null,onSettings!=null,verifiedWave=wave!=null)
    fun perform(block:suspend ()->Unit){scope.launch{
        try{block()}catch(c:CancellationException){throw c}catch(e:Exception){failure=e.localizedMessage.orEmpty()}
    }}
    DropdownMenu(popup,{close()},Modifier.testTag("apple-track-actions")){
        available.forEach{item->
            val key=item.action.key
            if(item.action==PlayerMenuItem.Library && available.any{it.action==PlayerMenuItem.Mix})HorizontalDivider()
            val selected=(wave?.savedId ?: track.id) in favorites
            val icon=when(item.action){
                PlayerMenuItem.Mix->Icons.Default.Shuffle
                PlayerMenuItem.Fade->Icons.Default.Tune
                PlayerMenuItem.Playlist->Icons.Default.PlaylistAdd
                PlayerMenuItem.Favorite->if(selected)Icons.Default.Star else Icons.Default.StarBorder
                PlayerMenuItem.Edit->Icons.Default.Edit
                PlayerMenuItem.Library->Icons.Default.LibraryMusic
                PlayerMenuItem.Settings->Icons.Default.Settings
            }
            DropdownMenuItem(text={Text(tr(key))},leadingIcon={Icon(icon,null)},enabled=item.enabled&&(item.action!=PlayerMenuItem.Favorite||wave?.busy!=true),
                modifier=Modifier.testTag("apple-action-${item.action.name.lowercase(java.util.Locale.ROOT)}"),onClick={
                    if(ctl.track?.id!=track.id){close();return@DropdownMenuItem}
                    when(item.action){
                        PlayerMenuItem.Mix->{close();ctl.randomizeUpcoming()}
                        PlayerMenuItem.Fade,PlayerMenuItem.Playlist,PlayerMenuItem.Edit->show(item.action)
                        PlayerMenuItem.Favorite->{close();perform{
                            if(wave!=null)WavePreviewSaves.get(context).save(track,favorite=true)
                            else if(!temporary)store.toggleFavorite(track.id)
                        }}
                        PlayerMenuItem.Library->{close();onLibrary?.invoke()}
                        PlayerMenuItem.Settings->{close();onSettings?.invoke()}
                    }
                })
        }
    }
    when(detail){
        PlayerMenuItem.Edit,PlayerMenuItem.Playlist->saved?.let{local->
            val playlists by remember(store){store.observePlaylists()}.collectAsState(emptyList())
            LibraryDialog(if(detail==PlayerMenuItem.Edit)"Edit metadata" else "Add to playlist",local.id,store,
                mapOf(local.id to local),playlists,emptyList(),null,perform={operation->
                    // The dialog invokes close before handing back an operation. Scope the write
                    // above the disappearing popup so navigation never cancels a confirmed edit.
                    perform(operation)
                },close={close()})
        }
        PlayerMenuItem.Fade->if(canFade)FadeEditor(track,duration){close()}
        else->Unit
    }

}
