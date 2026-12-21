package dev.magictiles.android.library

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.ui.unit.sp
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
    val accent=libraryAccent()
    val secondary=androidx.compose.ui.graphics.Color.White.copy(alpha=.60f)
    val white=androidx.compose.ui.graphics.Color.White
    ArtistAlbumPage(close,canDismiss=job==null){
        Column(Modifier.fillMaxSize().padding(horizontal=16.dp)){
            LazyColumn(Modifier.weight(1f).fillMaxWidth(),contentPadding=PaddingValues(vertical=22.dp),
                verticalArrangement=Arrangement.spacedBy(14.dp)){
                item("selection"){ArtistAlbumVisualTitle(release.title,artist)}
                if(ref==null){
                    item("metadata-disclosure"){
                        Text(l("Check the exact album in Deezer. This sends only the album and artist names; it does not contact Telegram."),
                            color=secondary,fontSize=13.sp,lineHeight=18.sp)
                    }
                    if(job!=null)item("metadata-progress"){LibraryTransferRail()}
                }else{
                    item("verification"){Text(l("Verified album order")+" · "+ref.tracks.size,color=white,fontSize=17.sp)}
                    itemsIndexed(ref.tracks,key={_,song->song.id}){index,t->
                        Row(Modifier.fillMaxWidth().heightIn(min=46.dp),horizontalArrangement=Arrangement.spacedBy(10.dp)){
                            Text((index+1).toString().padStart(2,'0'),Modifier.width(24.dp),color=secondary,fontSize=12.sp)
                            Column(Modifier.weight(1f)){
                                Text(t.title,color=white,fontSize=15.sp)
                                Text(t.artist,color=secondary,fontSize=13.sp)
                            }
                        }
                    }
                }
            }
            // Stable footer keeps the rail and cancel/result controls visible above the navigation inset.
            Column(Modifier.fillMaxWidth().padding(bottom=12.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
                if(ref!=null&&result==null){
                    Text(if(ready)"@$handle · "+l("Send this album link to the configured Telegram bot for missing tracks. No paid downloads or channel joins.")
                        else l("Connect Telegram and choose a music bot in Sources first."),color=secondary,fontSize=12.sp,lineHeight=16.sp)
                }
                if(stage!=null){
                    val label=l(when(stage.phase){
                        ArtistAlbumPhase.Checking->"Checking for tracks already on this device"
                        ArtistAlbumPhase.Requesting->"Artist looking for album"
                        ArtistAlbumPhase.Waiting->"Artist waiting for album"
                        ArtistAlbumPhase.Saving->"Saving verified album tracks"
                    })
                    Column(Modifier.fillMaxWidth().background(librarySpectrumSurface).padding(horizontal=12.dp,vertical=6.dp),
                        verticalArrangement=Arrangement.spacedBy(3.dp)){
                        Row(Modifier.heightIn(min=44.dp),verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){
                            Text(label+" · ${stage.count}/${stage.total}",Modifier.weight(1f),fontSize=13.sp,color=white)
                            TextButton(onClick={job?.cancel();close()}){Text(l("Cancel"),color=accent)}
                        }
                        val fraction=when(stage.phase){
                            ArtistAlbumPhase.Saving->telegram.fraction?.let{((stage.count+it)/stage.total).coerceIn(0f,1f)}
                            ArtistAlbumPhase.Waiting->stage.count.toFloat().div(stage.total).coerceIn(0f,1f)
                            else->null
                        }
                        LibraryTransferRail(fraction)
                    }
                } else if(job!=null)TextButton(onClick={job?.cancel();close()}){Text(l("Cancel"),color=accent)}
                if(result!=null){
                    if(saved>0)Text(l("Saved in your library")+" · $saved/${result.total}",color=white,fontSize=13.sp)
                    if(saved<result.total)Text(l(if(result.dispatched)"Artist unmatched" else "Artist album unavailable"),color=secondary,fontSize=13.sp)
                }
                if(failure.isNotEmpty())Text(l(failure),color=MaterialTheme.colorScheme.error,fontSize=13.sp)
                if(job==null)when{
                    result!=null->TextButton(onClick=close){Text(l("Done"),color=accent)}
                    ref==null->ArtistGetAll(enabled=true,label=l("Verify album"),onClick={run{
                        preview=ArtistCatalog.reference(release,artist)
                        if(preview==null)failure="Artist album metadata unavailable"
                    }})
                    !ready->TextButton(onClick=onSources){Text(l("Wave Telegram setup"),color=accent)}
                    else->ArtistGetAll(enabled=!telegram.busy,onClick={run{
                        val bot=requireNotNull(handle)
                        val account=tg.waveAccountIdentity()
                        outcome=tg.artistAlbum(bot,account,ref){step->withContext(Dispatchers.Main){progress=step}}
                    }})
                }
            }
        }
    }
}
