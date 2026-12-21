package dev.magictiles.android.library

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import dev.magictiles.android.sources.TelegramSource
import dev.magictiles.android.wave.WaveRank
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlin.math.abs

/** Don't fall back to a live, remixed, remastered or unknown version when a recording is specified. */
internal fun artistAudioMatches(song:ArtistSong,title:String,artist:String,durationMs:Long?):Boolean {
    val expectedTitle=WaveRank.norm(song.title)
    val expectedArtist=WaveRank.norm(song.artist)
    return expectedTitle.isNotEmpty()&&expectedArtist.isNotEmpty()&&
        WaveRank.norm(title)==expectedTitle&&WaveRank.norm(artist)==expectedArtist&&
        (song.durationMs<=0||durationMs==null||durationMs>0&&abs(durationMs-song.durationMs)<=12_000)
}

@Composable internal fun ArtistImportDialog(song:ArtistSong,close:()->Unit,onSources:()->Unit){
    val ctx=LocalContext.current
    val tg=remember(ctx){TelegramSource.get(ctx)}
    val state by tg.state.collectAsState()
    val handle=remember(tg){tg.lastBot()}
    val scope=rememberCoroutineScope()
    val l=libraryLabels()
    var job by remember(song){mutableStateOf<Job?>(null)}
    var message by remember(song){mutableStateOf("")}
    var stage by remember(song){mutableIntStateOf(0)}
    var saved by remember(song){mutableStateOf(false)}
    val ready=state.phase=="Ready"
    fun start(){
        if(job!=null||saved||!ready||state.busy)return
        val worker=scope.launch(start=CoroutineStart.LAZY) {
            try{
                require(tg.lastBot()==handle)
                val who=tg.waveAccountIdentity()
                stage=1
                val q=(song.title+" "+song.artist).trim()
                require(WaveRank.validQuery(q))
                val match=tg.artistSuggestions(handle,q).filter{
                    artistAudioMatches(song,it.title,it.artist,it.seconds.takeIf{sec->sec>0}?.times(1000L))
                }.singleOrNull()
                if(match==null){message="No unambiguous saveable version was returned.";return@launch}
                stage=2
                val a=tg.artistResolve(handle,match,who)
                if(a==null||!artistAudioMatches(song,a.title,a.artist,a.duration*1000L)){
                    message="No unambiguous saveable version was returned.";return@launch
                }
                stage=3
                tg.artistDownload(handle,a,who)
                saved=true
                message="Recording saved in your library."
            }catch(_:TimeoutCancellationException){message="Could not import this Telegram recording."}
            catch(e:CancellationException){throw e}
            catch(_:Exception){message="Could not import this Telegram recording."}
            finally{stage=0;job=null}
        }
        job=worker;worker.start()
    }
    AlertDialog(
        onDismissRequest={if(job==null)close()},
        title={Text(l("Artist download"))},
        text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(song.title+" · "+song.artist)
            Text("@"+handle)
            Text(l("Telegram will receive the track title and artist. Only an exact, saveable match will be imported."),
                style=MaterialTheme.typography.bodyMedium)
            if(!ready)Text(l("Artist login"))
            if(stage!=0){
                val fraction=state.fraction
                if(stage==3&&fraction!=null)LinearProgressIndicator(progress={fraction},modifier=Modifier.fillMaxWidth())
                else LinearProgressIndicator(Modifier.fillMaxWidth())
                Text(l(when(stage){1->"Checking the Telegram catalog";2->"Waiting for the selected recording";else->"Downloading the verified recording"}))
            }
            if(message.isNotEmpty())Text(l(message))
        }},
        confirmButton={
            if(saved)TextButton(onClick=close){Text(l("Done"))}
            else if(job==null){
                if(ready)TextButton(enabled=!state.busy,onClick={message="";start()}){Text(l("Artist download"))}
                else TextButton(onClick=onSources){Text(l("Wave Telegram setup"))}
            }
        },
        dismissButton={if(!saved)TextButton(onClick={
            job?.cancel();close()
        }){Text(l("Cancel"))}}
    )
}
