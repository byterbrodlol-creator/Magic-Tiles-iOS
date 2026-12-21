package dev.magictiles.android.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import dev.magictiles.android.sources.ArtistAlbumOutcome
import dev.magictiles.android.sources.ArtistAlbumPhase
import dev.magictiles.android.sources.ArtistAlbumProgress
import dev.magictiles.android.sources.TelegramSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable internal fun ArtistAlbumImportDialog(
    artist:String,release:ArtistRelease,close:()->Unit,onSources:()->Unit
){
    val ctx=LocalContext.current
    val tg=remember(ctx){TelegramSource.get(ctx)}
    val telegram by tg.state.collectAsState()
    val handle=remember(tg){tg.configuredBot()}
    val scope=rememberCoroutineScope()
    val l=libraryLabels()
    var job by remember(artist,release){mutableStateOf<Job?>(null)}
    var preview by remember(artist,release){mutableStateOf<ArtistAlbumReference?>(null)}
    var progress by remember(artist,release){mutableStateOf<ArtistAlbumProgress?>(null)}
    var outcome by remember(artist,release){mutableStateOf<ArtistAlbumOutcome?>(null)}
    var failure by remember(artist,release){mutableStateOf("")}
    val ready=telegram.phase=="Ready"&&handle!=null
    fun run(block:suspend ()->Unit){
        if(job!=null)return
        failure=""
        val worker=scope.launch(start=CoroutineStart.LAZY) {
            try{block()}catch(_:TimeoutCancellationException){failure="Could not verify or download this album."}
            catch(e:CancellationException){throw e}
            catch(_:Exception){failure="Could not verify or download this album."}
            finally{progress=null;job=null}
        }
        job=worker;worker.start()
    }
    val ref=preview
    val stage=progress
    val result=outcome
    val saved=result?.saved ?: 0
    AlertDialog(
        onDismissRequest={if(job==null)close()},
        title={Text(l("Artist album download"))},
        text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(release.title+" · "+artist)
            if(ref==null){
                Text(l("Check the exact album in Deezer. This sends only the album and artist names; it does not contact Telegram."))
                if(job!=null)LinearProgressIndicator(Modifier.fillMaxWidth())
            }else{
                Text(l("Verified album order")+" · "+ref.tracks.size)
                LazyColumn(Modifier.fillMaxWidth().heightIn(max=180.dp),verticalArrangement=Arrangement.spacedBy(7.dp)){
                    itemsIndexed(ref.tracks,key={_,song->song.id}){index,t->
                        Text("${index+1}. ${t.title} · ${t.artist}",style=MaterialTheme.typography.bodySmall)
                    }
                }
                if(ready&&result==null)Text("@$handle · "+l("Send this album link to the configured Telegram bot for missing tracks. No paid downloads or channel joins."))
                if(!ready&&result==null)Text(l("Connect Telegram and choose a music bot in Sources first."))
            }
            if(stage!=null){
                val label=l(when(stage.phase){
                    ArtistAlbumPhase.Checking->"Checking for tracks already on this device"
                    ArtistAlbumPhase.Requesting->"Artist looking for album"
                    ArtistAlbumPhase.Waiting->"Artist waiting for album"
                    ArtistAlbumPhase.Saving->"Saving verified album tracks"
                })
                Text(label+" · ${stage.count}/${stage.total}")
                val fraction=telegram.fraction
                if(stage.phase==ArtistAlbumPhase.Saving&&fraction!=null){
                    LinearProgressIndicator(progress={((stage.count+fraction)/stage.total).coerceIn(0f,1f)},modifier=Modifier.fillMaxWidth())
                }else if(stage.phase==ArtistAlbumPhase.Waiting){
                    LinearProgressIndicator(progress={stage.count.toFloat().div(stage.total).coerceIn(0f,1f)},modifier=Modifier.fillMaxWidth())
                }else LinearProgressIndicator(Modifier.fillMaxWidth())
            }
            if(result!=null){
                if(saved>0)Text(l("Saved in your library")+" · $saved/${result.total}")
                if(saved<result.total)Text(l(if(result.dispatched)"Artist unmatched" else "Artist album unavailable"))
            }
            if(failure.isNotEmpty())Text(l(failure),color=MaterialTheme.colorScheme.error)
        }},
        confirmButton={
            if(job==null){
                when {
                    result!=null->TextButton(onClick=close){Text(l("Done"))}
                    ref==null->TextButton(onClick={run{
                        preview=ArtistCatalog.reference(release,artist)
                        if(preview==null)failure="Artist album metadata unavailable"
                    }}){Text(l("Verify album"))}
                    !ready->TextButton(onClick=onSources){Text(l("Wave Telegram setup"))}
                    else->TextButton(enabled=!telegram.busy,onClick={run{
                        val bot=requireNotNull(handle)
                        val account=tg.waveAccountIdentity()
                        outcome=tg.artistAlbum(bot,account,ref){step->withContext(Dispatchers.Main){progress=step}}
                    }}){Text(l("Artist album get all"))}
                }
            }
        },
        dismissButton={if(result==null)TextButton(onClick={job?.cancel();close()}){Text(l("Cancel"))}}
    )
}
