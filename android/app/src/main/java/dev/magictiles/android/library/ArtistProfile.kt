package dev.magictiles.android.library

import android.content.Context
import android.content.Intent
import android.media.*
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.R
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.WeeklyArt
import dev.magictiles.android.settings.WeeklyArtworkCache
import dev.magictiles.android.settings.artistArtKey
import dev.magictiles.android.settings.rememberWeeklyArtwork
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable internal fun ArtistProfile(
    name:String,local:List<Track>,onPlay:(List<Track>,Int)->Unit,
    related:(String)->Unit,onSources:()->Unit,localRow:@Composable (Track,Int)->Unit
){
    val l=libraryLabels(); val ctx=LocalContext.current;val lang=LocalConfiguration.current.locales[0].language
    var loading by rememberSaveable(name){mutableStateOf(false)}
    var optIn by rememberSaveable(name){mutableStateOf(false)}
    var fetched by remember(name){mutableStateOf<ArtistInfo?>(null)}
    var attempt by rememberSaveable(name){mutableIntStateOf(0)}
    var release by remember(name){mutableStateOf<ArtistRelease?>(null)}
    var album by remember(name){mutableStateOf<List<ArtistSong>?>(null)}
    var showAll by rememberSaveable(name){mutableStateOf(false)}
    var preview by remember(name){mutableStateOf<ArtistSong?>(null)}
    var importSong by remember(name){mutableStateOf<ArtistSong?>(null)}
    var importAlbum by remember(name){mutableStateOf<ArtistRelease?>(null)}
    var error by remember(name){mutableStateOf("")}
    LaunchedEffect(name,attempt,optIn){if(optIn){
        loading=true;error=""
        try{fetched=ArtistCatalog.load(name,local.firstOrNull()?.title.orEmpty(),lang)}catch(e:CancellationException){throw e}
        catch(e:Exception){error=l("Could not load catalog")}finally{loading=false}
    }}
    val cache=remember{WeeklyArtworkCache.get(ctx)}
    val cachedPortrait=rememberWeeklyArtwork(emptyList())[artistArtKey(name)]
    LaunchedEffect(name,optIn,fetched?.portrait) {
        val link=fetched?.portrait
        if(optIn&&link!=null)withContext(Dispatchers.IO){
            if(!cache.hasPortrait(name))ArtistCatalog.portrait(link)?.let{cache.retainPortrait(name,it)}
        }
    }
    LaunchedEffect(release){val id=release?.id ?:return@LaunchedEffect;album=null;error=""
        try{album=ArtistCatalog.album(id)}catch(e:CancellationException){throw e}catch(e:Exception){error=l("Could not load catalog");album=emptyList()}
    }
    fun store(url:String){runCatching{ctx.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))}.onFailure{error=l("Could not open link")}}
    fun choose(song:ArtistSong){
        val idx=local.indexOfFirst{artistAudioMatches(song,it.title,it.artist,it.durationMs)}
        if(idx>=0)onPlay(local,idx)else preview=song
    }
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(bottom=32.dp)){
        if(cachedPortrait!=null)item("portrait"){
            Row(Modifier.fillMaxWidth().padding(vertical=12.dp),horizontalArrangement=Arrangement.Center){
                WeeklyArt(cachedPortrait,112.dp,true)
            }
        }
        if(local.isNotEmpty()){
            item{Text(l("In your library"),Modifier.padding(vertical=8.dp),fontWeight=FontWeight.Bold)}
            itemsIndexed(local,key={_,t->t.id}){i,t->localRow(t,i)}
        }
        if(!optIn || error.isNotEmpty() || fetched?.failed==true)item{Column(Modifier.padding(vertical=12.dp)){
            Text(l("The online artist profile looks up this artist on iTunes, Wikipedia and Deezer."),style=MaterialTheme.typography.bodySmall)
            if(error.isNotEmpty())Text(error,color=MaterialTheme.colorScheme.error)
            Button(onClick={optIn=true;attempt++},enabled=!loading){Text(l(if(optIn)"Retry" else "View artist profile"))}
        }}
        if(loading)item{LinearProgressIndicator(Modifier.fillMaxWidth())}
        val info=fetched
        if(info!=null){
            info.bio?.let{bio->item{Column(Modifier.fillMaxWidth().padding(vertical=10.dp)){Text(bio);info.wiki?.let{link->TextButton(onClick={store(link)}){Text("Wikipedia ↗")}}}}}
            if(info.songs.isNotEmpty()){
                item{Text(l("Top songs"),Modifier.padding(vertical=10.dp),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold)}
                items(if(showAll)info.songs else info.songs.take(5),key={"apple:"+it.id}){song->LibRow(song.title,song.album,Icons.Filled.MusicNote,onClick={choose(song)})}
                if(info.songs.size>5)item{TextButton(onClick={showAll=!showAll}){Text(l(if(showAll)"Show less" else "Show all"))}}
            }
            if(info.releases.isNotEmpty()){
                item{Text(l("Artist releases"),Modifier.padding(vertical=10.dp),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold)}
                items(info.releases,key={"album:"+it.id}){a->LibRow(a.title,a.year,Icons.Filled.Album,onClick={release=a})}
            }
            if(info.related.isNotEmpty()){
                item{Text(l("Similar artists"),Modifier.padding(vertical=10.dp),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold)}
                items(info.related,key={"artist:"+it}){artist->LibRow(artist,icon=Icons.Filled.Mic,onClick={related(artist)})}
            }
            if(!loading&&!info.failed&&info.songs.isEmpty()&&info.releases.isEmpty()&&info.bio.isNullOrEmpty())item {Text(l("No results"),Modifier.padding(vertical=12.dp))}
        }
    }
    release?.let{selected->if(preview==null&&importSong==null&&importAlbum==null)AlertDialog(onDismissRequest={release=null},title={Text(selected.title)},text={
        if(album==null)LinearProgressIndicator(Modifier.fillMaxWidth())else LazyColumn(Modifier.heightIn(max=450.dp)){
            if(album.orEmpty().isEmpty())item{Text(error.ifEmpty{l("No results")})}
            items(album.orEmpty(),key={it.id}){s->LibRow(s.title,s.artist,Icons.Filled.MusicNote,onClick={choose(s)})}
        }
    },confirmButton={
        if(selected.count in 1..50)TextButton(onClick={importAlbum=selected}){Text(l("Artist album download"))}
    },dismissButton={TextButton(onClick={release=null}){Text(l("Close"))}})}
    preview?.let{song->ArtistPreview(song,close={preview=null},visit={song.store?.let(::store)},download={preview=null;importSong=song})}
    importSong?.let{song->ArtistImportDialog(song,close={importSong=null},onSources={importSong=null;onSources()})}
    importAlbum?.let{selected->ArtistAlbumImportDialog(name,selected,close={importAlbum=null},onSources={importAlbum=null;onSources()})}
}

@Composable private fun ArtistPreview(song:ArtistSong,close:()->Unit,visit:()->Unit,download:()->Unit){
    val l=libraryLabels();val ctx=LocalContext.current;val owner=LocalLifecycleOwner.current
    val audio=remember(ctx){ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager}
    val attrs=remember{AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()}
    var playing by remember(song){mutableStateOf(false)};var loading by remember(song){mutableStateOf(false)}
    var failed by remember(song){mutableStateOf(false)};var player by remember(song){mutableStateOf<MediaPlayer?>(null)}
    fun stop(){val p=player;player=null;loading=false;playing=false;runCatching{p?.release()}}
    val focus=remember(song){AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(attrs).setOnAudioFocusChangeListener{if(it<0)stop()}.build()}
    DisposableEffect(owner,song){ val obs=LifecycleEventObserver{_,event->if(event==Lifecycle.Event.ON_STOP){stop();audio.abandonAudioFocusRequest(focus)}}
        owner.lifecycle.addObserver(obs);onDispose{owner.lifecycle.removeObserver(obs);stop();audio.abandonAudioFocusRequest(focus)}}
    AlertDialog(onDismissRequest=close,title={Text(song.title)},text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
        Text(song.artist)
        if(song.sample!=null)Button(onClick={
            if(playing||loading){stop();audio.abandonAudioFocusRequest(focus)}
            else if(audio.requestAudioFocus(focus)==AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                val p=MediaPlayer();player=p;loading=true;failed=false
                try {p.setAudioAttributes(attrs);p.setDataSource(song.sample)
                    p.setOnPreparedListener{mp->if(mp===player){loading=false;playing=true;mp.start()}}
                    p.setOnCompletionListener{stop();audio.abandonAudioFocusRequest(focus)}
                    p.setOnErrorListener{_,_,_-> failed=true;stop();audio.abandonAudioFocusRequest(focus);true}
                    p.prepareAsync()
                } catch(e:Exception){failed=true;stop();audio.abandonAudioFocusRequest(focus)}
            }else failed=true
        }){Text(l(if(playing||loading)"Pause" else "Preview"))}
        if(loading)LinearProgressIndicator(Modifier.fillMaxWidth())
        if(failed)Text(l("Track unavailable"),color=MaterialTheme.colorScheme.error)
        if(song.sample!=null)Text(l("Artist preview courtesy"),style=MaterialTheme.typography.bodySmall)
        TextButton(onClick=download){ Text(l("Artist download")) }
        if(song.store!=null)Image(painterResource(R.drawable.artist_itunes_badge),"iTunes ↗",Modifier.width(130.dp).height(44.dp).clickable(onClick=visit))
    }},confirmButton={TextButton(onClick=close){Text(l("Close"))}})
}
