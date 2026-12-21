package dev.magictiles.android.player

import android.content.Context
import android.content.SharedPreferences
import android.graphics.drawable.BitmapDrawable
import android.graphics.Bitmap
import coil.imageLoader
import coil.request.SuccessResult
import androidx.compose.ui.geometry.Rect
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import coil.request.ImageRequest
import dev.magictiles.android.library.MetadataLookup
import dev.magictiles.android.library.ArtistProfile
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.*
import dev.magictiles.android.settings.tr
import dev.magictiles.android.wave.WavePreviewSaves
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.currentCoroutineContext
import kotlin.math.*

private val White=Color.White
private val Soft=White.copy(alpha=.65f)
internal fun msLabel(ms:Long):String {
    val s=(ms/1000).coerceAtLeast(0)
    return if(s>=3600) "%d:%02d:%02d".format(s/3600,s/60%60,s%60) else "%d:%02d".format(s/60,s%60)
}
@Composable internal fun setting(key:String,default:Boolean):Boolean{
    val c=LocalContext.current
    val p=remember(c){c.getSharedPreferences("magic.settings",Context.MODE_PRIVATE)}
    var v by remember(p,key){mutableStateOf(p.getBoolean(key,default))}
    DisposableEffect(p,key){val l=SharedPreferences.OnSharedPreferenceChangeListener{_,k->if(k==key)v=p.getBoolean(key,default)}
        p.registerOnSharedPreferenceChangeListener(l);onDispose{p.unregisterOnSharedPreferenceChangeListener(l)}}
    return v
}
@Composable private fun action(icon:ImageVector,desc:String,active:Boolean=false,size:Int=24,enabled:Boolean=true,click:()->Unit){
    IconButton(onClick=click,enabled=enabled,modifier=Modifier.size(max(48,size+8).dp).semantics{if(active)selected=true}) {
        Icon(icon,desc,tint=if(!enabled)Soft.copy(alpha=.25f) else if(active)MaterialTheme.colorScheme.primary else White,modifier=Modifier.size(size.dp))
    }
}
@Composable internal fun Cover(track:Track?,modifier:Modifier=Modifier) {
    val uri=track?.artworkUri
    val context=LocalContext.current
    Box(modifier.background(Brush.linearGradient(listOf(Color(0xff40384a),Color(0xff292534)))),contentAlignment=Alignment.Center){
        Icon(Icons.Default.MusicNote,null,tint=Soft,modifier=Modifier.fillMaxSize(.36f))
        if(uri!=null){
            val req=remember(context,uri){ImageRequest.Builder(context).data(uri).crossfade(170).build()}
            AsyncImage(req,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
        }
    }
}

@Composable internal fun musicArtworkTint(track:Track?):Color? {
    val context=LocalContext.current.applicationContext
    val uri=track?.artworkUri
    var tint by remember(uri){mutableStateOf<Color?>(null)}
    LaunchedEffect(context,uri){
        if(uri!=null){
            val image=context.imageLoader.execute(ImageRequest.Builder(context).data(uri).size(64).allowHardware(false).build()) as? SuccessResult
            val bitmap=(image?.drawable as? BitmapDrawable)?.bitmap
            if(bitmap!=null){
                tint=withContext(Dispatchers.Default){
                    val w=bitmap.width.coerceAtMost(64);val h=bitmap.height.coerceAtMost(64)
                    val swatch=Bitmap.createScaledBitmap(bitmap,w,h,true)
                    try{
                        val pixels=IntArray(w*h)
                        swatch.getPixels(pixels,0,w,0,0,w,h)
                        val rgb=PlayerCoverColor.accent(pixels)
                        Color(rgb.r.toFloat(),rgb.g.toFloat(),rgb.b.toFloat())
                    }finally{if(swatch!==bitmap)swatch.recycle()}
                }
            }
        }
    }
    return tint
}

@Composable fun MiniPlayer(controller:PlaybackController,onExpand:()->Unit,modifier:Modifier=Modifier){
    NativeMiniPlayer(controller,LocalAppearance.current,onExpand,modifier)
}

@Composable fun PlayerScreen(
    controller:PlaybackController,onSources:()->Unit={},onLibrary:(()->Unit)?=null,onSettings:(()->Unit)?=null,
    drawAppleBackdrop:Boolean=true,drawAppleArtwork:Boolean=true,onAppleArtworkFrame:(Rect)->Unit={},
    onAppleBackdropTint:(Color)->Unit={},onAppleDismissTravel:(Float?)->Unit={},onClose:()->Unit
){
    val track=controller.track
    val ctx=LocalContext.current
    val store=remember(ctx){LibraryStore.get(ctx)}
    val favs by remember(store){store.observeFavorites()}.collectAsState(initial=emptySet())
    val library by remember(store){store.observeTracks()}.collectAsState(initial=emptyList())
    val appearance=LocalAppearance.current;val scope=rememberCoroutineScope()
    var pane by rememberSaveable {mutableStateOf(PlayerPane.Cover)}
    var menu by remember{mutableStateOf(false)};var sleep by remember{mutableStateOf(false)}
    var playlist by remember{mutableStateOf(false)};var fade by remember{mutableStateOf(false)};var artist by rememberSaveable{mutableStateOf("")}
    val vinyl=setting("vinylStyle",true)&&appearance==Appearance.Spectrum
    val artworkVisible=artist.isEmpty() && !menu && !fade && !sleep && !playlist
    val fadeAvailable=rememberLocalAnalysisAvailable(track,menu)
    val coverTint=musicArtworkTint(track)
    var appleColor by remember{mutableStateOf(Color(.30f,.30f,.30f))}
    LaunchedEffect(coverTint){if(coverTint!=null){appleColor=coverTint;onAppleBackdropTint(coverTint)}}
    val accent=LocalMusicAccent.current ?: coverTint?.let(::spectrumPlayerAccent) ?: Color(0xffa4ef4f)
    val playing=controller.playing
    val tempFavorite=wavePlayerSaveState(track)
    var favoriteError by remember(track?.id){mutableStateOf<String?>(null)}
    BackHandler { if(artist.isNotEmpty())artist="" else if(pane!=PlayerPane.Cover)pane=PlayerPane.Cover else onClose() }
    Box(Modifier.fillMaxSize().testTag("full-player")){
        if(appearance!=Appearance.Spectrum && drawAppleBackdrop)AppleMusicBackdrop(appleColor,playing,Modifier.matchParentSize())
        if(track==null){
            Box(Modifier.matchParentSize().background(if(vinyl)vinylPlayerBase else spectrumPlayerBase),contentAlignment=Alignment.Center){
                Column(horizontalAlignment=Alignment.CenterHorizontally){
                    Icon(Icons.Default.Album,null,Modifier.size(88.dp),tint=Soft)
                    Text(tr("Offline empty library"),color=White)
                    TextButton(onClick=onLibrary ?: onClose){Text(tr("Library"))}
                }
            }
        }else{
            val waveAllowed=tempFavorite!=null
            val favoriteAvailable=!track.id.isEphemeralTrackId() || waveAllowed
            val favoriteEnabled=!waveAllowed || tempFavorite?.busy==false
            val toggleFavorite:()->Unit={scope.launch{
                try{
                    if(waveAllowed)WavePreviewSaves.get(ctx).save(track,favorite=true)
                    else if(!track.id.isEphemeralTrackId())store.toggleFavorite(track.id)
                }catch(e:CancellationException){throw e}catch(e:Exception){favoriteError=e.localizedMessage.orEmpty()}
            }}
            val changePane:(PlayerPane)->Unit={pane=it}
            val favorite=(tempFavorite?.savedId ?: track.id) in favs
            if(appearance==Appearance.Spectrum){
                SpectrumPlayerChrome(track,controller,pane,vinyl,artworkVisible,accent,favorite,library,favs,
                    changePane,{artist=track.artist},toggleFavorite,{menu=true},favoriteAvailable,favoriteEnabled){
                    if(pane==PlayerPane.Lyrics)LyricsPane(track,controller)
                    if(pane==PlayerPane.Queue)QueuePane(controller,library,favs)
                }
            }else{
                val appleActions=remember{AppleTrackMenu()}
                ApplePlayerChrome(track,controller,appearance,pane,favorite,changePane,onLibrary ?: onClose,onClose,
                    {artist=track.artist},toggleFavorite,{appleActions.open(track)},
                    moreMenu={appleActions.Anchor(controller,onLibrary ?: onClose,onSettings)},showHero=drawAppleArtwork,
                    favoriteAvailable=favoriteAvailable,favoriteEnabled=favoriteEnabled,
                    onArtworkFrame=onAppleArtworkFrame,onDismissTravel=onAppleDismissTravel){
                    Box(Modifier.fillMaxSize().padding(horizontal=24.dp)){
                        if(pane==PlayerPane.Lyrics)LyricsPane(track,controller,apple=true)
                        if(pane==PlayerPane.Queue)QueuePane(controller,library,favs,apple=true)
                    }
                }
            }
        }
        if(artist.isNotEmpty())Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
            Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal=16.dp)){
                Row(verticalAlignment=Alignment.CenterVertically){IconButton(onClick={artist=""}){Icon(Icons.Default.Close,tr("Close"))};Text(artist,style=MaterialTheme.typography.titleLarge)}
                key(artist){
                    val artistTracks=library.filter{it.artist.equals(artist,true)}
                    ArtistProfile(artist,artistTracks,controller::play,{artist=it},onSources={artist="";onSources()},onBack={artist=""}){song,index->
                        ListItem(
                            headlineContent={Text(song.title)},
                            supportingContent={Text(song.album.ifBlank{song.artist})},
                            modifier=Modifier.clickable{controller.play(artistTracks,index);artist=""}
                        )
                    }
                }
            }
        }
        if(menu && track!=null) AlertDialog(onDismissRequest={menu=false},title={Text(track.title)},text={Column{
            TextButton(onClick={menu=false;playlist=true}){Text(tr("Add to playlist"))}
            if(fadeAvailable && controller.durationMs>=100)TextButton(onClick={menu=false;fade=true}){Text(tr("Smart Crossfade"))}
            TextButton(onClick={menu=false;sleep=true}){Text(tr("Offline sleep timer"))}
            TextButton(onClick={scope.launch{store.toggleFavorite(track.id)};menu=false}){Text(tr(if(track.id in favs)"Remove from favorites" else "Add to favorites"))}
            TextButton(onClick={controller.cycleShuffle(library,favs);menu=false}){Text(tr(if(controller.shuffle==2)"Smart Shuffle" else "Offline shuffle"))}
        }},confirmButton={TextButton(onClick={menu=false}){Text(tr("Done"))}})
        if(fade && track!=null)FadeEditor(track,controller.durationMs){fade=false}
        if(playlist && track!=null)PlaylistDialog(track.id,store){playlist=false}
        if(sleep) AlertDialog(onDismissRequest={sleep=false},title={Text(tr("Offline sleep timer"))},text={Column {
            for(n in listOf(0,5,10,15,30,45,60)) TextButton(onClick={controller.setSleep(n);sleep=false}){Text(if(n==0)tr("Off")else tr("Offline minutes %lld").replace("%lld",n.toString()))}
        }},confirmButton={TextButton(onClick={sleep=false}){Text(tr("Cancel"))}})
        favoriteError?.let{msg->AlertDialog(onDismissRequest={favoriteError=null},title={Text(tr("Audio import failed"))},
            text={Text(msg)},confirmButton={TextButton(onClick={favoriteError=null}){Text(tr("Close"))}})}
        controller.error?.let{msg->AlertDialog(onDismissRequest=controller::clearError,title={Text(tr("Offline playback failed"))},text={Text(msg)},confirmButton={TextButton(onClick=controller::clearError){Text(tr("Close"))}})}
    }
}

/**
 * Only the label layer observes the frame clock. Grooves, artwork and controls aren't
 * recomposed for the rotor. Suspension keeps its last phase and discards elapsed idle time.
 */
@Composable internal fun VinylRotor(playing:Boolean,motion:Boolean,visible:Boolean,accent:Color){
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    val context=LocalContext.current
    val resolver=context.contentResolver
    val animatorScale=android.provider.Settings.Global.ANIMATOR_DURATION_SCALE
    fun systemMotion()=android.provider.Settings.Global.getFloat(resolver,animatorScale,1f)>0f
    var animationsEnabled by remember(resolver){mutableStateOf(systemMotion())}
    DisposableEffect(resolver){
        val obs=object:android.database.ContentObserver(android.os.Handler(android.os.Looper.getMainLooper())){
            override fun onChange(selfChange:Boolean){animationsEnabled=systemMotion()}
        }
        resolver.registerContentObserver(android.provider.Settings.Global.getUriFor(animatorScale),false,obs)
        animationsEnabled=systemMotion()
        onDispose{resolver.unregisterContentObserver(obs)}
    }
    val current by lifecycle.currentStateFlow.collectAsState()
    val shown=visible && current.isAtLeast(Lifecycle.State.RESUMED)
    val motionProfile=remember{VinylPhase()}
    val rotation=remember{mutableFloatStateOf(0f)}
    LaunchedEffect(playing,motion,shown,animationsEnabled){
        if(!shown || !motion || !animationsEnabled){motionProfile.hold();return@LaunchedEffect}
        val durationScale=currentCoroutineContext()[MotionDurationScale]
        var prior:Long?=null
        while(playing || motionProfile.isMoving){
            withFrameNanos{now->
                val scale=durationScale?.scaleFactor ?: 1f
                if(scale<=0f){prior=null;motionProfile.hold()}
                else{
                    val elapsed=prior?.let{(now-it)/1_000_000_000.0/scale} ?: 0.0
                    rotation.floatValue=motionProfile.advance(elapsed,playing)
                    prior=now
                }
            }
        }
    }
    val ink=spectrumInk(accent)
    Box(Modifier.fillMaxSize(.37f).graphicsLayer{rotationZ=rotation.floatValue}.clip(CircleShape).background(accent),
        contentAlignment=Alignment.Center){
        Column(horizontalAlignment=Alignment.CenterHorizontally){
            Text("SPECTRUM",color=ink,fontSize=8.sp,lineHeight=10.sp,fontWeight=FontWeight.Bold,maxLines=1)
            Spacer(Modifier.size(6.dp).background(Color(0xff19191c),CircleShape))
            Text("33⅓ RPM",color=ink,fontSize=6.sp,lineHeight=8.sp,fontWeight=FontWeight.Medium,maxLines=1)
        }
    }
}
@Composable private fun QueuePane(ctl:PlaybackController,library:List<Track>,favorites:Set<String>,apple:Boolean=false){
    var add by rememberSaveable{mutableStateOf(false)}
    val tail=ctl.queue.drop((ctl.index+1).coerceAtLeast(0))
    var editFade by remember{mutableStateOf<Track?>(null)}
    Column{
        Row(Modifier.fillMaxWidth().padding(top=8.dp),verticalAlignment=Alignment.CenterVertically){
            Text(tr(if(apple)"Next" else "Offline queue"),Modifier.weight(1f),fontSize=if(apple)17.sp else 24.sp,
                fontWeight=FontWeight.Bold,color=White)
            if(!apple&&ctl.track!=null){
                val current=ctl.track
                val fade=rememberLocalAnalysisAvailable(current,true)
                if(fade&&ctl.durationMs>=100)action(Icons.Default.Tune,tr("Smart Crossfade")){editFade=current}
            }
            if(apple){
                action(if(ctl.shuffle==2)Icons.Default.AutoAwesome else Icons.Default.Shuffle,tr(if(ctl.shuffle==2)"Smart Shuffle" else "Offline shuffle"),ctl.shuffle!=0){ctl.cycleShuffle(library,favorites)}
                action(if(ctl.repeatMode==androidx.media3.common.Player.REPEAT_MODE_ONE)Icons.Default.RepeatOne else Icons.Default.Repeat,tr("Offline repeat"),ctl.repeatMode!=androidx.media3.common.Player.REPEAT_MODE_OFF){ctl.cycleRepeat()}
            }
            action(Icons.Default.Add,tr("Offline add to queue")){add=true}
        }
        if(!apple)TextButton(onClick=ctl::randomizeUpcoming,enabled=tail.size>1){Text(tr("Offline shuffle queue"))}
        if(tail.isEmpty())Text(tr(if(apple)"No results" else "Offline empty queue"),color=Soft,modifier=Modifier.padding(vertical=12.dp))
        LazyColumn(Modifier.fillMaxSize()){
            itemsIndexed(tail,key={i,t->t.id+":"+i}){index,t->
                val at=ctl.index+1+index
                QueueTrackRow(t,ctl,at,index,tail.size,apple){editFade=t}
            }
        }
    }
    editFade?.let{pick->FadeEditor(pick,if(ctl.track?.id==pick.id)ctl.durationMs else pick.durationMs){editFade=null}}
    if(add){
        var query by rememberSaveable{mutableStateOf("")}
        AlertDialog(onDismissRequest={add=false},title={Text(tr("Offline add to queue"))},text={Column{
            OutlinedTextField(query,{query=it},label={Text(tr("Search"))},singleLine=true)
            LazyColumn(Modifier.heightIn(max=340.dp)){
                items(library.filter{(it.title+" "+it.artist).contains(query,true)},key={it.id}){t->
                    Row(Modifier.fillMaxWidth().padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically){
                        Column(Modifier.weight(1f).clickable{ctl.enqueue(t);add=false}){Text(t.title,maxLines=1,overflow=TextOverflow.Ellipsis);Text(t.artist,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)}
                        IconButton(onClick={ctl.enqueue(t,true);add=false}){Icon(Icons.Default.PlaylistPlay,tr("Offline play next"))}
                        IconButton(onClick={ctl.enqueue(t);add=false}){Icon(Icons.Default.PlaylistAdd,tr("Offline add to queue"))}
                    }
                }
            }
        }},confirmButton={TextButton(onClick={add=false}){Text(tr("Done"))}})
    }
}
@OptIn(ExperimentalFoundationApi::class,ExperimentalMaterial3Api::class)
@Composable private fun QueueTrackRow(t:Track,ctl:PlaybackController,at:Int,index:Int,count:Int,apple:Boolean,onFade:()->Unit){
    var edit by remember(t.id){mutableStateOf(false)}
    val fade=rememberLocalAnalysisAvailable(t,edit)&&t.durationMs>=100
    val temporary=t.id.isEphemeralTrackId()
    val more=tr("More")
    val select:()->Unit={val real=ctl.queue.indexOfFirst{it.id==t.id};if(real>ctl.index)ctl.select(real)}
    val remove:()->Unit={val real=ctl.queue.indexOfFirst{it.id==t.id};if(real>ctl.index)ctl.remove(real)}
    val content:@Composable ()->Unit={
        Row(Modifier.fillMaxWidth().heightIn(min=56.dp),verticalAlignment=Alignment.CenterVertically){
            Row(Modifier.weight(1f).fillMaxHeight().combinedClickable(role=Role.Button,onClick=select,
                onLongClick={edit=true},onLongClickLabel=more).heightIn(min=56.dp),verticalAlignment=Alignment.CenterVertically){
                Cover(t,Modifier.size(if(apple)42.dp else 37.dp).clip(if(apple)RoundedCornerShape(7.dp)else RectangleShape))
                Column(Modifier.weight(1f).padding(horizontal=8.dp)){
                    Text(t.title,color=White,fontSize=if(apple)16.sp else 14.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    Text(t.artist,color=Soft,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
                if(t.id in ctl.picks)WavePickMark()
            }
            Box{
                IconButton(onClick={edit=true},modifier=Modifier.testTag("queue-row-actions-${t.id}").pointerInput(t.id,at,count) {
                    var dy=0f
                    detectVerticalDragGestures(onDragStart={dy=0f},onDragEnd={
                        val step=(dy/56.dp.toPx()).roundToInt()
                        if(step!=0&&ctl.queue.getOrNull(at)?.id==t.id&&at>ctl.index)
                            ctl.move(at,(at+step).coerceIn(ctl.index+1,ctl.queue.lastIndex))
                    }){change,delta->dy+=delta;change.consume()}
                }){Icon(if(apple)Icons.Default.MoreHoriz else Icons.Default.DragHandle,more,tint=Soft)}
                DropdownMenu(expanded=edit,onDismissRequest={edit=false}){
                    if(fade)DropdownMenuItem(text={Text(tr("Smart Crossfade"))},onClick={edit=false;onFade()})
                    if(!temporary)DropdownMenuItem(text={Text(tr("Offline play next"))},modifier=Modifier.testTag("queue-play-next"),onClick={edit=false;ctl.enqueue(t,true)})
                    if(!apple){
                        DropdownMenuItem(text={Text("↑")},onClick={if(ctl.queue.getOrNull(at)?.id==t.id)ctl.move(at,at-1);edit=false},enabled=index>0)
                        DropdownMenuItem(text={Text("↓")},onClick={if(ctl.queue.getOrNull(at)?.id==t.id)ctl.move(at,at+1);edit=false},enabled=index<count-1)
                    }
                    DropdownMenuItem(text={Text(tr("Remove"),color=MaterialTheme.colorScheme.error)},onClick={edit=false;remove()})
                }
            }
        }
    }
    if(apple){
        val currentRemove by rememberUpdatedState(remove)
        val swipe=rememberSwipeToDismissBoxState(confirmValueChange={value->
            if(value==SwipeToDismissBoxValue.EndToStart)currentRemove()
            // Queue identity drives removal; never keep a recycled row dismissed.
            false
        })
        SwipeToDismissBox(state=swipe,enableDismissFromStartToEnd=false,backgroundContent={
            if(swipe.targetValue==SwipeToDismissBoxValue.EndToStart)Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.error),
                contentAlignment=Alignment.CenterEnd){Text(tr("Remove"),Modifier.padding(end=16.dp),color=MaterialTheme.colorScheme.onError)}
        }){content()}
    }else content()
}

@Composable private fun PlaylistDialog(trackId:String,store:LibraryStore,onClose:()->Unit){
    val lists by remember(store){store.observePlaylists()}.collectAsState(initial=emptyList())
    val scope=rememberCoroutineScope()
    var name by remember{mutableStateOf("")}
    AlertDialog(onDismissRequest=onClose,title={Text(tr("Add to playlist"))},text={Column{
        LazyColumn(Modifier.heightIn(max=250.dp)){
            items(lists,key={it.id}){p->TextButton(onClick={scope.launch{store.addToPlaylist(p.id,listOf(trackId));onClose()}}){Text(p.name)}}
        }
        OutlinedTextField(name,{name=it},label={Text(tr("Playlist name"))},singleLine=true)
    }},confirmButton={TextButton(enabled=name.isNotBlank(),onClick={scope.launch{store.savePlaylist(name,listOf(trackId));onClose()}}){Text(tr("Save"))}},dismissButton={TextButton(onClick=onClose){Text(tr("Cancel"))}})
}
@Composable private fun LyricsPane(track:Track,ctl:PlaybackController,apple:Boolean=false){
    val ctx=LocalContext.current.applicationContext;val store=remember(ctx){LibraryStore.get(ctx)}
    var raw by remember(track.id,track.uri){mutableStateOf<String?>(null)}
    LaunchedEffect(track.id,track.uri){
        store.observeLyrics(track.id).collectLatest{saved->raw=saved ?: readLyrics(ctx,track)}
    }
    var document by remember(raw){mutableStateOf<PlaybackLyrics?>(null)}
    LaunchedEffect(raw){raw?.let{original->document=withContext(Dispatchers.Default){PlaybackLyrics.parse(original)}}}
    val state=rememberLazyListState();val scope=rememberCoroutineScope();val wordMode=setting("wordMode",false)
    val active by remember(document,ctl){derivedStateOf{document?.visibleAt(ctl.positionMs) ?: -1}}
    var manualUntil by remember(track.id){mutableLongStateOf(0)}
    var dragging by remember(track.id){mutableStateOf(false)}
    var edit by remember(track.id){mutableStateOf(false)};var loadingLyrics by remember(track.id){mutableStateOf(false)};var lyricError by remember(track.id){mutableStateOf<String?>(null)}
    val drag=state.interactionSource
    LaunchedEffect(drag,track.id){
        drag.interactions.collect{event->
            when(event){
                is androidx.compose.foundation.interaction.DragInteraction.Start->dragging=true
                is androidx.compose.foundation.interaction.DragInteraction.Stop,is androidx.compose.foundation.interaction.DragInteraction.Cancel->{
                    dragging=false;manualUntil=android.os.SystemClock.elapsedRealtime()+3500
                }
                else->Unit
            }
        }
    }
    LaunchedEffect(active,manualUntil,dragging){
        if(active>=0 && !dragging){
            val wait=manualUntil-android.os.SystemClock.elapsedRealtime();if(wait>0)delay(wait)
            val index=(active-1).coerceAtLeast(0)
            if(abs(index-state.firstVisibleItemIndex)>3)state.scrollToItem(index) else state.animateScrollToItem(index)
        }
    }
    Column{
        Row(Modifier.fillMaxWidth().padding(top=8.dp),verticalAlignment=Alignment.CenterVertically){
            Text(tr("Lyrics"),Modifier.weight(1f),fontSize=24.sp,fontWeight=FontWeight.Bold,color=White)
            action(Icons.Default.Edit,tr("Edit song")){edit=true}
        }
        val timed=document
        if(timed==null)CircularProgressIndicator(modifier=Modifier.padding(16.dp))
        else if(timed.lines.isEmpty())Column(Modifier.padding(vertical=16.dp)){
            Text(tr("No lyrics available"),color=Soft)
            if(track.title.isNotBlank() && track.artist.isNotBlank())TextButton(enabled=!loadingLyrics,onClick={
                loadingLyrics=true;lyricError=null
                scope.launch{
                    try {
                        val lyric=MetadataLookup.lyrics(track.title,track.artist,track.album,track.durationMs)
                        if(raw.isNullOrBlank() && store.lyrics(track.id).isNullOrBlank()){store.setLyrics(track.id,lyric);raw=lyric}
                    }catch(e:kotlinx.coroutines.CancellationException){throw e}
                    catch(e:Exception){lyricError=e.localizedMessage ?: "No matching lyrics"}
                    finally{loadingLyrics=false}
                }
            }){Text(tr("Find lyrics online")+" · LRCLIB")}
            if(loadingLyrics)LinearProgressIndicator(Modifier.fillMaxWidth())
            lyricError?.let{Text(it,color=Soft,fontSize=12.sp)}
        }
        else {
            if(wordMode){
                if(timed.hasVisualWords)Text(tr("Offline visual word animation"),fontSize=12.sp,color=Soft)
                else if(timed.lines.none{it.at!=null})Text(tr("Offline no word times"),fontSize=12.sp,color=Soft)
            }
            LazyColumn(state=state,contentPadding=PaddingValues(vertical=14.dp)){
                itemsIndexed(timed.lines){i,line->
                    val time=line.at
                    val chosen=i==active
                    val words=timed.words[i]
                    val label=if(chosen && wordMode && words.isNotEmpty()){
                        val current by remember(timed,i,ctl){derivedStateOf{timed.highlightedEnd(i,ctl.positionMs)}}
                        remember(line.text,current){buildAnnotatedString{
                            append(line.text)
                            if(current>0)addStyle(SpanStyle(color=White),0,current)
                            if(current<line.text.length)addStyle(SpanStyle(color=Soft),current,line.text.length)
                        }}
                    }else AnnotatedString(line.text.ifBlank{"♪"})
                    val tap=if(time!=null && line.text.isNotBlank())Modifier.clickable{
                        dragging=false;manualUntil=0;ctl.seek(time)
                    }else Modifier
                    Text(label,fontSize=if(time!=null){if(apple)29.sp else 26.sp}else 20.sp,
                        lineHeight=if(apple)35.sp else 31.sp,fontWeight=if(time!=null)FontWeight.Bold else FontWeight.Medium,
                        color=if(time==null || chosen)White else if(apple)White.copy(alpha=.45f) else Soft,
                        modifier=Modifier.fillMaxWidth().testTag("lyric-line-$i").then(tap)
                            .semantics{if(time!=null)selected=chosen}.heightIn(min=44.dp).padding(vertical=9.dp))
                }
            }
        }
    }
    if(edit){
        var draft by remember{mutableStateOf(raw.orEmpty())}
        AlertDialog(onDismissRequest={edit=false},title={Text(tr("Lyrics"))},text={OutlinedTextField(draft,{draft=it},modifier=Modifier.fillMaxWidth().height(220.dp))},
            confirmButton={TextButton(onClick={scope.launch{store.setLyrics(track.id,draft);raw=draft;edit=false}}){Text(tr("Save"))}},
            dismissButton={TextButton(onClick={edit=false}){Text(tr("Cancel"))}})
    }
}
