package dev.magictiles.android.library

import android.content.Context
import android.content.Intent
import android.media.*
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.sp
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
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.settings.WeeklyArtworkCache
import dev.magictiles.android.settings.artistArtKey
import dev.magictiles.android.settings.rememberWeeklyArtwork
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable internal fun ArtistProfile(
    name:String,local:List<Track>,onPlay:(List<Track>,Int)->Unit,
    related:(String)->Unit,onSources:()->Unit,onBack:()->Unit,localRow:@Composable (Track,Int)->Unit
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
    var about by rememberSaveable(name){mutableStateOf(false)}
    var albumRetry by remember(name){mutableIntStateOf(0)}
    val spectrum=LocalAppearance.current==Appearance.Spectrum
    val papers=if(spectrum)librarySpectrumBase else Color.Black
    val accent=libraryAccent()
    val followed=remember(ctx){ctx.getSharedPreferences("library-artist-ui",0)}
    val artistKey=name.trim().lowercase(java.util.Locale.ROOT)
    var following by remember(artistKey){mutableStateOf(artistKey in followed.getStringSet("following",emptySet()).orEmpty())}
    fun follow(){
        val revised=followed.getStringSet("following",emptySet()).orEmpty().toMutableSet()
        following=if(artistKey in revised){revised.remove(artistKey);false}else{revised.add(artistKey);true}
        followed.edit().putStringSet("following",revised).apply()
    }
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
    LaunchedEffect(release,albumRetry){val id=release?.id ?:return@LaunchedEffect;album=null;error=""
        try{album=ArtistCatalog.album(id)}catch(e:CancellationException){throw e}catch(e:Exception){error=l("Could not load catalog");album=emptyList()}
    }
    fun store(url:String){runCatching{ctx.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))}.onFailure{error=l("Could not open link")}}
    val actionRow:@Composable (ArtistSong,Boolean)->Unit={song,albumRow->
        val index=local.indexOfFirst{artistAudioMatches(song,it.title,it.artist,it.durationMs)}
        ArtistCatalogActionRow(song,local.getOrNull(index),albumRow,
            play={if(index>=0){showAll=false;onPlay(local,index)}},
            preview={if(song.sample!=null){showAll=false;preview=song}},
            download={importSong=song},
            openStore={song.store?.let(::store)})
    }
    val scroll=rememberLazyListState()
    val info=fetched
    Box(Modifier.fillMaxSize().background(papers)){
        LazyColumn(Modifier.fillMaxSize(),state=scroll,contentPadding=PaddingValues(bottom=20.dp),
            verticalArrangement=Arrangement.spacedBy(16.dp)){
            item("hero"){
                Box {
                    ArtistLibraryHero(name,cachedPortrait?:local.firstOrNull()?.artworkUri,local.firstOrNull()?.genre.orEmpty(),
                        offset={if(scroll.firstVisibleItemIndex==0)scroll.firstVisibleItemScrollOffset else 0},
                        onPlay=if(local.isEmpty())null else {{onPlay(local,0)}})
                    if(!spectrum) Row(Modifier.align(Alignment.TopEnd).padding(14.dp).clip(CircleShape)
                        .background(Color.Black.copy(alpha=.45f)).clickable(onClick=::follow,role=androidx.compose.ui.semantics.Role.Button)
                        .heightIn(min=40.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically,
                        horizontalArrangement=Arrangement.spacedBy(8.dp)){
                        Icon(if(following)Icons.Default.Check else Icons.Default.Add,null,Modifier.size(18.dp),tint=Color.White)
                        Text(l(if(following)"Artist following" else "Artist follow"),color=Color.White,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
                    }
                }
            }
            if(spectrum)item("follow"){
                TextButton(onClick=::follow,modifier=Modifier.padding(horizontal=16.dp).heightIn(min=44.dp)){
                    Text(l(if(following)"Artist following" else "Artist follow"),color=accent,fontWeight=FontWeight.Bold)
                }
            }
            if(loading)item{LibraryTransferRail(modifier=Modifier.padding(horizontal=16.dp))}
            if(info!=null&&info.songs.isNotEmpty()){
                item("popular-heading"){
                    Row(Modifier.fillMaxWidth().padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically){
                        Text(l("Artist popular"),Modifier.weight(1f).semantics{heading()},
                            color=Color.White,fontSize=22.sp,fontWeight=FontWeight.Bold)
                        TextButton(onClick={showAll=true},modifier=Modifier.heightIn(min=44.dp)){
                            Text(l("Artist all"),color=accent,fontSize=12.sp,fontWeight=FontWeight.Bold)
                        }
                    }
                }
                items(info.songs.take(5),key={"apple:"+it.id}){song->
                    Box(Modifier.padding(horizontal=16.dp)){ actionRow(song,false) }
                }
            }
            if(info!=null&&info.releases.isNotEmpty()){
                item {Text(l("Artist releases"),Modifier.padding(horizontal=16.dp).semantics{heading()},
                    color=Color.White,fontSize=22.sp,fontWeight=FontWeight.Bold)}
                items(info.releases,key={"album:"+it.id}){a->
                    Box(Modifier.padding(horizontal=16.dp)){LibRow(a.title,a.year,Icons.Filled.Album,onClick={release=a})}
                }
            }
            item("local-heading"){Text(l("Artist in library"),Modifier.padding(horizontal=16.dp).semantics{heading()},
                color=Color(.96f,.96f,.93f),fontSize=22.sp,fontWeight=FontWeight.Bold)}
            if(local.isEmpty())item { Text(l("Artist empty"),Modifier.padding(horizontal=16.dp),color=Color.White.copy(alpha=.6f),fontSize=13.sp) }
            itemsIndexed(local,key={_,t->t.id}){i,t-> Box(Modifier.padding(horizontal=16.dp)){localRow(t,i)} }
            item("about"){Column(Modifier.padding(horizontal=16.dp)){
                val shape=RoundedCornerShape(if(spectrum)0.dp else 16.dp)
                Row(Modifier.fillMaxWidth().clip(shape).background(if(spectrum)librarySpectrumSurface else Color(0xFF151515))
                    .border(1.dp,Color.White.copy(alpha=.09f),shape).clickable{about=!about}
                    .heightIn(min=48.dp).padding(horizontal=14.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(l("Artist about"),Modifier.weight(1f),fontSize=15.sp,fontWeight=FontWeight.Bold,color=Color.White)
                    Icon(if(about)Icons.Default.Remove else Icons.Default.Add,null,Modifier.size(18.dp),tint=accent)
                }
                if(about)Column(Modifier.padding(vertical=12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
                    if(!optIn || error.isNotEmpty() || info?.failed==true){
                        Text(l("The online artist profile looks up this artist on iTunes, Wikipedia and Deezer."),fontSize=13.sp,color=Color.White.copy(alpha=.6f))
                        if(error.isNotEmpty())Text(error,color=MaterialTheme.colorScheme.error,fontSize=13.sp)
                        TextButton(onClick={optIn=true;attempt++},enabled=!loading){Text(l(if(optIn)"Retry" else "View artist profile"),color=accent)}
                    }
                    info?.bio?.let{bio->Text(bio,color=Color.White,fontSize=15.sp)}
                    info?.wiki?.let{link->TextButton(onClick={store(link)}){Text("Wikipedia ↗",color=accent)}}
                    if(!loading&&info!=null&&!info.failed&&info.songs.isEmpty()&&info.releases.isEmpty()&&info.bio.isNullOrEmpty()){
                        Text(l("No results"),fontSize=13.sp,color=Color.White)
                    }
                }
            }}
            if(info!=null&&info.related.isNotEmpty()){
                item{Text(l("Similar artists"),Modifier.padding(horizontal=16.dp),fontSize=22.sp,fontWeight=FontWeight.Bold,color=Color.White)}
                items(info.related,key={"related:"+it}){artist->
                    Box(Modifier.padding(horizontal=16.dp)){LibRow(artist,icon=Icons.Filled.Mic,onClick={related(artist)})}
                }
            }
        }
        ArtistBack(onBack,Modifier.align(Alignment.TopStart).padding(12.dp))
    }
    release?.let{selected->if(preview==null&&importSong==null&&importAlbum==null)ArtistAlbumPage(close={release=null}){
        LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(horizontal=16.dp,vertical=22.dp),
            verticalArrangement=Arrangement.spacedBy(14.dp)){
            item("album-header"){
                ArtistAlbumVisualTitle(selected.title,name)
            }
            if(selected.count in 1..50)item("album-get-all"){
                ArtistGetAll(enabled=true,onClick={importAlbum=selected})
            }
            item("album-conditions"){
                Column(verticalArrangement=Arrangement.spacedBy(14.dp)){
                    Text(l("Artist album playlist detail"),color=Color.White.copy(alpha=.60f),fontSize=12.sp,lineHeight=16.sp)
                    Text(l("Save only audio you have permission to use."),color=Color.White,fontSize=12.sp,lineHeight=16.sp)
                }
            }
            val songs=album
            if(songs==null)item("album-catalog-loading"){LibraryTransferRail()}
            else if(songs.isEmpty())item("album-catalog-retry"){
                TextButton(onClick={albumRetry++}){Text(l("Artist retry"),color=accent,fontSize=17.sp)}
            }else {
                if(selected.count>songs.size)item("artist-album-partial-catalog"){
                    val label=String.format(java.util.Locale.getDefault(),l("Artist tracks listed").replace("%lld","%d"),songs.size,selected.count)
                    Text(label,color=Color.White.copy(alpha=.6f),fontSize=12.sp)
                }
                items(songs,key={"release:"+it.id}){song->actionRow(song,true)}
            }
        }
    }}
    if(showAll&&info!=null&&preview==null&&importSong==null)ArtistAlbumPage(close={showAll=false}){
        Text(l("Artist all"),Modifier.padding(horizontal=16.dp,vertical=8.dp).semantics{heading()},
            fontSize=22.sp,fontWeight=FontWeight.Bold,color=Color.White)
        LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
            items(info.songs,key={it.id}){song->actionRow(song,false)}
        }
    }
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
