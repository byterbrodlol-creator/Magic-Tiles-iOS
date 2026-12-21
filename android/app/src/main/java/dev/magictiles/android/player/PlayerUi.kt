package dev.magictiles.android.player

import android.content.Context
import android.content.SharedPreferences
import android.graphics.drawable.BitmapDrawable
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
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
import androidx.compose.ui.geometry.Offset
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
import dev.magictiles.android.library.MotionArtwork
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.*
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.currentCoroutineContext
import kotlin.math.*

private val White=Color.White
private val Soft=White.copy(alpha=.65f)
private val panel=Color(0xff24232b)
private enum class Pane { Cover, Lyrics, Queue }
internal fun msLabel(ms:Long):String {
    val s=(ms/1000).coerceAtLeast(0)
    return if(s>=3600) "%d:%02d:%02d".format(s/3600,s/60%60,s%60) else "%d:%02d".format(s/60,s%60)
}
@Composable private fun setting(key:String,default:Boolean):Boolean{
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
@Composable private fun Cover(track:Track?,modifier:Modifier=Modifier,onColor:((Color)->Unit)?=null) {
    val uri=track?.artworkUri
    Box(modifier.background(Brush.linearGradient(listOf(Color(0xff40384a),Color(0xff292534)))),contentAlignment=Alignment.Center){
        Icon(Icons.Default.MusicNote,null,tint=Soft,modifier=Modifier.fillMaxSize(.36f))
        if(uri!=null){
            val context=LocalContext.current
            val req=remember(uri,onColor!=null){ImageRequest.Builder(context).data(uri).allowHardware(onColor==null).crossfade(170).build()}
            AsyncImage(req,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop,onSuccess={s->
                if(onColor!=null){
                    val bm=(s.result.drawable as? BitmapDrawable)?.bitmap
                    if(bm!=null && bm.width>0 && bm.height>0){
                        var r=0f;var g=0f;var b=0f;var weight=0f
                        for(y in 1..5)for(x in 1..5){
                            val col=bm.getPixel((bm.width*x/6).coerceIn(0,bm.width-1),(bm.height*y/6).coerceIn(0,bm.height-1))
                            val cr=android.graphics.Color.red(col)/255f;val cg=android.graphics.Color.green(col)/255f;val cb=android.graphics.Color.blue(col)/255f
                            val w=.2f+maxOf(cr,cg,cb)-minOf(cr,cg,cb)
                            r+=cr*w;g+=cg*w;b+=cb*w;weight+=w
                        }
                        onColor(Color(r/weight,g/weight,b/weight))
                    }
                }
            })
        }
    }
}

@Composable fun MiniPlayer(controller:PlaybackController,onExpand:()->Unit){
    val track=controller.track ?: return
    val appearance=LocalAppearance.current
    val radius=if(appearance==Appearance.Spectrum)17 else 36
    Surface(color=if(appearance==Appearance.IOS18)Color(0xff28272b) else panel.copy(alpha=.96f),
        contentColor=White,shape=RoundedCornerShape(radius.dp),
        modifier=Modifier.fillMaxWidth().padding(horizontal=10.dp,vertical=4.dp).testTag("mini-player")){
        Column {
            Row(Modifier.fillMaxWidth().heightIn(min=56.dp).clickable(onClick=onExpand).padding(horizontal=10.dp),verticalAlignment=Alignment.CenterVertically){
                Cover(track,Modifier.size(42.dp).clip(RoundedCornerShape(8.dp)))
                Column(Modifier.weight(1f).padding(horizontal=10.dp)){
                    Text(track.title,color=White,maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.SemiBold)
                    if(appearance==Appearance.Spectrum && track.artist.isNotBlank())Text(track.artist,color=Soft,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
                if(track.id in controller.picks)Icon(Icons.Default.AutoAwesome,"Wave",tint=MaterialTheme.colorScheme.primary,modifier=Modifier.size(14.dp))
                action(if(controller.playing)Icons.Default.Pause else Icons.Default.PlayArrow,tr(if(controller.playing)"Pause" else "Play"),size=30){controller.toggle()}
                action(Icons.Default.SkipNext,tr("Next"),size=29){controller.next()}
            }
            if(setting("miniProgress",false)&&controller.durationMs>0)LinearProgressIndicator(progress={controller.positionMs.toFloat()/controller.durationMs},modifier=Modifier.fillMaxWidth().height(2.dp))
        }
    }
}

@Composable fun PlayerScreen(controller:PlaybackController,onSources:()->Unit={},onClose:()->Unit){
    val track=controller.track
    val ctx=LocalContext.current
    val store=remember(ctx){LibraryStore.get(ctx)}
    val favs by remember(store){store.observeFavorites()}.collectAsState(initial=emptySet())
    val library by remember(store){store.observeTracks()}.collectAsState(initial=emptyList())
    val appearance=LocalAppearance.current;val scope=rememberCoroutineScope()
    var pane by rememberSaveable {mutableStateOf(Pane.Cover)}
    var menu by remember{mutableStateOf(false)};var sleep by remember{mutableStateOf(false)}
    var playlist by remember{mutableStateOf(false)};var fade by remember{mutableStateOf(false)};var artist by rememberSaveable{mutableStateOf("")}
    val vinyl=setting("vinylStyle",true)&&appearance==Appearance.Spectrum
    val artworkVisible=artist.isEmpty() && !menu && !fade && !sleep && !playlist
    val fadeAvailable=rememberLocalAnalysisAvailable(track,menu)
    var artColor by remember(track?.artworkUri){mutableStateOf(Color(0xff54444c))}
    val upper by animateColorAsState(if(appearance==Appearance.Spectrum) Color(0xff131418) else lerp(Color(0xff292428),artColor,.78f),label="art background")
    BackHandler { if(artist.isNotEmpty())artist="" else if(pane!=Pane.Cover)pane=Pane.Cover else onClose() }
    BoxWithConstraints(Modifier.fillMaxSize().testTag("full-player").background(Brush.verticalGradient(listOf(upper,lerp(upper,Color.Black,.55f))))){
        val compact=maxHeight<530.dp
        Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal=if(compact)12.dp else 22.dp).padding(bottom=6.dp),horizontalAlignment=Alignment.CenterHorizontally){
            Box(Modifier.fillMaxWidth().height(if(compact)32.dp else 44.dp).clickable(role=Role.Button,onClickLabel=tr("Close"),onClick=onClose),contentAlignment=Alignment.Center){
                Box(Modifier.width(38.dp).height(5.dp).clip(CircleShape).background(White.copy(alpha=.5f)))
            }
            if(track==null){
                Box(Modifier.weight(1f),contentAlignment=Alignment.Center){Column(horizontalAlignment=Alignment.CenterHorizontally){Icon(Icons.Default.Album,null,modifier=Modifier.size(88.dp),tint=Soft);Text(tr("Offline empty library"),color=White);TextButton(onClick=onClose){Text(tr("Library"))}}}
                return@Column
            }
            if(appearance==Appearance.Spectrum && pane==Pane.Cover)TrackIndicator(controller.index,controller.queue.size)
            if(pane!=Pane.Cover){
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                    val coverDesc=tr("Offline back to player")
                    Cover(track,Modifier.size(58.dp).clip(RoundedCornerShape(9.dp)).clickable(onClickLabel=coverDesc){pane=Pane.Cover})
                    Column(Modifier.weight(1f).padding(horizontal=10.dp)){
                        Text(track.title,color=White,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                        Text(track.artist,color=Soft,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                    action(Icons.Default.MoreHoriz,tr("More")){menu=true}
                }
            }
            when(pane){
                Pane.Cover->{
                    if(compact){
                        Row(Modifier.weight(1f).fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(16.dp)){
                            ArtworkStage(track,controller,vinyl,artworkVisible,Modifier.fillMaxHeight().weight(.7f),onClose){artColor=it}
                            Column(Modifier.weight(1f)){
                                TrackTitle(track,track.id in favs,{scope.launch{store.toggleFavorite(track.id)}},{menu=true},{artist=track.artist})
                                SeekRow(controller,appearance==Appearance.Spectrum);Transport(controller,library,favs)
                                if(appearance!=Appearance.Spectrum)VolumeRow(controller)
                            }
                        }
                    } else {
                        ArtworkStage(track,controller,vinyl,artworkVisible,Modifier.fillMaxWidth().weight(1f),onClose){artColor=it}
                        TrackTitle(track,track.id in favs,{scope.launch{store.toggleFavorite(track.id)}},{menu=true},{artist=track.artist})
                        SeekRow(controller,appearance==Appearance.Spectrum)
                        Transport(controller,library,favs)
                                if(appearance!=Appearance.Spectrum)VolumeRow(controller)
                    }
                }
                Pane.Lyrics->{Box(Modifier.weight(1f).fillMaxWidth()){LyricsPane(track,controller)};Transport(controller)}
                Pane.Queue->{Box(Modifier.weight(1f).fillMaxWidth()){QueuePane(controller,library,favs)};Transport(controller)}
            }
            if(appearance==Appearance.Spectrum && pane==Pane.Cover) {
                val next=controller.queue.getOrNull(controller.index+1)
                HorizontalDivider(color=White.copy(alpha=.14f))
                Row(Modifier.fillMaxWidth().heightIn(min=52.dp).clickable{pane=Pane.Queue},verticalAlignment=Alignment.CenterVertically){
                    Cover(next,Modifier.size(35.dp))
                    Column(Modifier.weight(1f).padding(horizontal=10.dp)){Text(tr("Offline queue"),color=White,fontWeight=FontWeight.Bold);Text(tr("Next track"),color=Soft,fontSize=11.sp)}
                    Text(((controller.queue.size-controller.index-1).coerceAtLeast(0)).toString(),color=Soft)
                    Icon(Icons.Default.ChevronRight,null,tint=Soft)
                }
                HorizontalDivider(color=White.copy(alpha=.14f))
                TextButton(onClick={pane=Pane.Lyrics},modifier=Modifier.fillMaxWidth().testTag("open-player-lyrics")){Text(tr("Lyrics"))}
            } else Row(Modifier.padding(vertical=4.dp).clip(CircleShape).background(White.copy(alpha=.09f)).padding(horizontal=20.dp),
                horizontalArrangement=Arrangement.spacedBy(16.dp),verticalAlignment=Alignment.CenterVertically){
                action(Icons.Default.Lyrics,tr("Lyrics"),pane==Pane.Lyrics){pane=if(pane==Pane.Lyrics)Pane.Cover else Pane.Lyrics}
                action(Icons.Default.Album,tr("Playing now"),pane==Pane.Cover){pane=Pane.Cover}
                action(Icons.Default.QueueMusic,tr("Offline queue"),pane==Pane.Queue){pane=if(pane==Pane.Queue)Pane.Cover else Pane.Queue}
            }
        }
        if(artist.isNotEmpty())Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
            Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal=16.dp)){
                Row(verticalAlignment=Alignment.CenterVertically){IconButton(onClick={artist=""}){Icon(Icons.Default.Close,tr("Close"))};Text(artist,style=MaterialTheme.typography.titleLarge)}
                key(artist){
                    val artistTracks=library.filter{it.artist.equals(artist,true)}
                    ArtistProfile(artist,artistTracks,controller::play,{artist=it},onSources={artist="";onSources()}){song,index->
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
        controller.error?.let{msg->AlertDialog(onDismissRequest=controller::clearError,title={Text(tr("Offline playback failed"))},text={Text(msg)},confirmButton={TextButton(onClick=controller::clearError){Text(tr("Close"))}})}
    }
}

@Composable private fun ArtworkStage(track:Track,ctl:PlaybackController,vinyl:Boolean,visible:Boolean,modifier:Modifier,onClose:()->Unit,onColor:(Color)->Unit){
    val motion=setting("vinylMotion",true)
    val pct by animateFloatAsState(if(vinyl&&motion&&ctl.playing).19f else 0f,label="record offset")
    var dx by remember(track.id){mutableFloatStateOf(0f)};var dy by remember(track.id){mutableFloatStateOf(0f)}
    val ox by animateFloatAsState(dx,animationSpec=if(dx==0f)spring(stiffness=550f)else snap(),label="cover gesture")
    val oy by animateFloatAsState(dy,animationSpec=if(dy==0f)spring(stiffness=550f)else snap(),label="dismiss gesture")
    BoxWithConstraints(modifier.padding(vertical=8.dp).pointerInput(track.id) {
        var axis=0;var x=0f;var y=0f
        detectDragGestures(onDragStart={axis=0;x=0f;y=0f},onDragCancel={dx=0f;dy=0f},onDragEnd={
            if(axis==1 && abs(x)>42.dp.toPx()){if(x<0)ctl.next()else ctl.previous()}
            if(axis==2 && y>70.dp.toPx())onClose()
            dx=0f;dy=0f
        }){change,delta->
            x+=delta.x;y+=delta.y
            if(axis==0 && max(abs(x),abs(y))>5.dp.toPx())axis=if(abs(x)>abs(y))1 else 2
            if(axis==1)dx=(x*.48f).coerceIn(-size.width*.25f,size.width*.25f)
            if(axis==2)dy=(y*.4f).coerceIn(0f,size.height*.28f)
            if(axis!=0)change.consume()
        }
    }.graphicsLayer{translationX=ox;translationY=oy},contentAlignment=Alignment.Center){
        val side=minOf(maxHeight,maxWidth/(if(vinyl)1.25f else 1f),500.dp).coerceAtLeast(1.dp)
        if(vinyl){
            Box(Modifier.offset(x=side*pct).size(side*.94f).clip(CircleShape).background(Color(0xff15151b)),contentAlignment=Alignment.Center){
                Canvas(Modifier.fillMaxSize()){ for(i in 4..23)drawCircle(White.copy(alpha=if(i%3==0).15f else .07f),size.minDimension*.0205f*i,style=androidx.compose.ui.graphics.drawscope.Stroke(.7.dp.toPx())) }
                VinylRotor(track,ctl.playing,motion,visible)
            }
        }
        Box(Modifier.offset(x=-side*pct*.55f).size(side).shadow(10.dp,RoundedCornerShape(if(vinyl)4.dp else 12.dp)).clip(RoundedCornerShape(if(vinyl)4.dp else 12.dp))){
            Cover(track,Modifier.fillMaxSize(),onColor)
            if(ctl.playing)MotionArtwork(track,Modifier.fillMaxSize())
        }
        if(ctl.buffering)CircularProgressIndicator(modifier=Modifier.size(34.dp),color=White)
    }
}
/**
 * Only the label layer observes the frame clock. Grooves, artwork and controls aren't
 * recomposed for the rotor. Suspension keeps its last phase and discards elapsed idle time.
 */
@Composable private fun VinylRotor(track:Track,playing:Boolean,motion:Boolean,visible:Boolean){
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
    Cover(track,Modifier.fillMaxSize(.33f).graphicsLayer{rotationZ=rotation.floatValue}.clip(CircleShape))
}
@Composable private fun TrackTitle(t:Track,favorite:Boolean,toggle:()->Unit,more:()->Unit,openArtist:()->Unit){
    Row(Modifier.fillMaxWidth().padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f)){
            Text(t.title,color=White,fontSize=22.sp,fontWeight=FontWeight.Bold,maxLines=2,overflow=TextOverflow.Ellipsis)
            if(t.artist.isNotBlank())Text(t.artist,modifier=Modifier.clickable(onClick=openArtist).padding(vertical=4.dp),color=Soft,fontSize=17.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        action(if(favorite)Icons.Default.Star else Icons.Default.StarBorder,tr("Add to favorites"),favorite,24){toggle()}
        action(Icons.Default.MoreHoriz,tr("More"),size=22){more()}
    }
}
@Composable private fun TrackIndicator(index:Int,count:Int){
    val active=MaterialTheme.colorScheme.primary
    Row(Modifier.fillMaxWidth().padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Canvas(Modifier.weight(1f).height(4.dp)){
            val n=count.coerceIn(1,100);val gap=minOf(3.dp.toPx(),size.width/n*.2f)
            val extra=if(n==1)0f else minOf(26.dp.toPx(),size.width*.21f)
            val item=(size.width-(n-1)*gap-extra)/n
            val selectedIndex=((index.coerceAtLeast(0).toFloat()/count.coerceAtLeast(1))*n).toInt().coerceIn(0,n-1)
            var x=0f
            repeat(n){i->val w=if(i==selectedIndex)item+extra else item;drawRect(if(i==selectedIndex)active else White.copy(alpha=.16f),Offset(x,0f),androidx.compose.ui.geometry.Size(w,size.height));x+=w+gap}
        }
        Text((if(count==0)0 else index+1).toString()+"/"+count,color=Soft,fontSize=11.sp)
    }
}
@Composable private fun Transport(c:PlaybackController,library:List<Track>?=null,favorites:Set<String> =emptySet()){
    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly,verticalAlignment=Alignment.CenterVertically){
        val spectrum=LocalAppearance.current==Appearance.Spectrum && library!=null
        if(spectrum)action(if(c.shuffle==2)Icons.Default.AutoAwesome else Icons.Default.Shuffle,tr(if(c.shuffle==2)"Smart Shuffle" else "Offline shuffle"),c.shuffle!=0){c.cycleShuffle(library.orEmpty(),favorites)}
        SkipAction(false,if(spectrum)28 else 38,c::previous)
        if(spectrum)Surface(onClick=c::toggle,color=MaterialTheme.colorScheme.primary,shape=RectangleShape,modifier=Modifier.size(76.dp,52.dp)){
            Box(contentAlignment=Alignment.Center){Icon(if(c.playing)Icons.Default.Pause else Icons.Default.PlayArrow,tr(if(c.playing)"Pause" else "Play"),modifier=Modifier.size(32.dp),tint=MaterialTheme.colorScheme.onPrimary)}
        } else action(if(c.playing)Icons.Default.Pause else Icons.Default.PlayArrow,tr(if(c.playing)"Pause" else "Play"),size=46){c.toggle()}
        SkipAction(true,if(spectrum)28 else 38,c::next)
        if(spectrum)action(if(c.repeatMode==androidx.media3.common.Player.REPEAT_MODE_ONE)Icons.Default.RepeatOne else Icons.Default.Repeat,tr("Offline repeat"),c.repeatMode!=androidx.media3.common.Player.REPEAT_MODE_OFF){c.cycleRepeat()}
    }
}
@Composable private fun SkipAction(forward:Boolean,side:Int,click:()->Unit){
    var tap by remember{mutableIntStateOf(0)}
    val anim=remember{Animatable(0f)}
    LaunchedEffect(tap){if(tap>0){anim.snapTo(0f);anim.animateTo(1f,tween(75));anim.animateTo(0f,tween(145))}}
    IconButton(onClick={tap++;click()},modifier=Modifier.size(48.dp)) {
        Icon(if(forward)Icons.Default.SkipNext else Icons.Default.SkipPrevious,tr(if(forward)"Next" else "Previous"),tint=White,
            modifier=Modifier.size(side.dp).graphicsLayer{
                translationX=(if(forward)1 else -1)*3.dp.toPx()*anim.value
                scaleX=1f-anim.value*.1f;scaleY=scaleX
            })
    }
}
@Composable private fun VolumeRow(c:PlaybackController){
    val volume=tr("Volume")
    Row(Modifier.fillMaxWidth().padding(vertical=2.dp),horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
        Icon(Icons.Default.VolumeDown,null,tint=Soft,modifier=Modifier.size(18.dp))
        Slider(c.volume,c::adjustSystemVolume,modifier=Modifier.weight(1f).heightIn(min=42.dp).semantics{contentDescription=volume},
            colors=SliderDefaults.colors(thumbColor=White,activeTrackColor=Soft,inactiveTrackColor=White.copy(alpha=.2f)))
        Icon(Icons.Default.VolumeUp,null,tint=Soft,modifier=Modifier.size(18.dp))
    }
}
@Composable private fun SeekRow(c:PlaybackController,canReveal:Boolean){
    var draft by remember(c.track?.id){mutableStateOf<Float?>(null)}
    var wave by rememberSaveable(canReveal){mutableStateOf(false)}
    val ctx=LocalContext.current.applicationContext;val track=c.track
    val uri=track?.uri;val id=track?.id
    var peaks by remember(uri,id,wave,canReveal){mutableStateOf<FloatArray?>(null)}
    LaunchedEffect(ctx,uri,id,wave,canReveal){
        if(uri!=null && id!=null && canReveal && wave){
            val local=LocalAnalysisInput.resolve(ctx,uri,id)
            if(local!=null)peaks=LocalWaveform.load(ctx,local.toString())
        }
    }
    val dur=c.durationMs
    val frac=draft ?: if(dur<=0)0f else (c.positionMs.toFloat()/dur).coerceIn(0f,1f)
    val seek=tr("Offline seek");val toggleWave=tr("Offline waveform")
    val gestures=if(canReveal)Modifier.pointerInput(Unit) {
        var dy=0f
        detectVerticalDragGestures(onDragStart={dy=0f},onDragEnd={if(abs(dy)>18.dp.toPx())wave=dy<0f}){change,delta->dy+=delta;change.consume()}
    }.semantics { customActions=listOf(CustomAccessibilityAction(toggleWave){wave=!wave;true}) } else Modifier
    Column(Modifier.fillMaxWidth().then(gestures)){
        Box(Modifier.fillMaxWidth().height(38.dp),contentAlignment=Alignment.Center){
            val bars=peaks
            if(bars!=null && wave && canReveal)Canvas(Modifier.fillMaxSize().padding(horizontal=8.dp,vertical=3.dp)){
                val step=size.width/bars.size;bars.forEachIndexed{i,p->val x=(i+.5f)*step
                    drawLine(if(i.toFloat()/bars.size<=frac)White else Soft.copy(alpha=.35f),Offset(x,size.height),Offset(x,size.height*(1f-p.coerceIn(.035f,1f))),strokeWidth=step*.65f)
                }
            }
            val hidden=wave && canReveal && bars!=null
            Slider(value=frac,onValueChange={draft=it},onValueChangeFinished={draft?.let{c.seek((it*dur).toLong())};draft=null},enabled=dur>0,
                modifier=Modifier.fillMaxWidth().testTag("player-seek").semantics{contentDescription=seek},
                colors=SliderDefaults.colors(thumbColor=if(hidden)Color.Transparent else White,activeTrackColor=if(hidden)Color.Transparent else Soft,inactiveTrackColor=if(hidden)Color.Transparent else White.copy(alpha=.22f)))
        }
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
            Text(msLabel(if(draft!=null)(frac*dur).toLong() else c.positionMs),color=Soft,fontSize=11.sp)
            if(canReveal)android.net.Uri.parse(c.track?.uri.orEmpty()).lastPathSegment?.substringAfterLast('.', "")?.uppercase()?.takeIf{it.length in 2..6 && it.all(Char::isLetterOrDigit)}?.let {Text(it,color=Soft,fontSize=10.sp,fontWeight=FontWeight.Bold)}
            Text("−"+msLabel((dur-if(draft!=null)(frac*dur).toLong() else c.positionMs).coerceAtLeast(0)),color=Soft,fontSize=11.sp)
        }
    }
}

@Composable private fun QueuePane(ctl:PlaybackController,library:List<Track>,favorites:Set<String>){
    var add by rememberSaveable{mutableStateOf(false)}
    val tail=ctl.queue.drop((ctl.index+1).coerceAtLeast(0))
    Column{
        Row(Modifier.fillMaxWidth().padding(top=8.dp),verticalAlignment=Alignment.CenterVertically){
            Text(tr("Offline queue"),Modifier.weight(1f),fontSize=24.sp,fontWeight=FontWeight.Bold,color=White)
            action(Icons.Default.Add,tr("Offline add to queue")){add=true}
            action(if(ctl.shuffle==2)Icons.Default.AutoAwesome else Icons.Default.Shuffle,tr(if(ctl.shuffle==2)"Smart Shuffle" else "Offline shuffle"),ctl.shuffle!=0){ctl.cycleShuffle(library,favorites)}
            action(if(ctl.repeatMode==androidx.media3.common.Player.REPEAT_MODE_ONE)Icons.Default.RepeatOne else Icons.Default.Repeat,tr("Offline repeat"),ctl.repeatMode!=androidx.media3.common.Player.REPEAT_MODE_OFF){ctl.cycleRepeat()}
        }
        if(tail.size>1)TextButton(onClick=ctl::randomizeUpcoming){Text(tr("Offline shuffle queue"))}
        if(tail.isEmpty())Text(tr("Offline empty queue"),color=Soft,modifier=Modifier.padding(vertical=12.dp))
        LazyColumn(Modifier.fillMaxSize()){
            itemsIndexed(tail,key={i,t->t.id+":"+i}){index,t->
                var edit by remember{mutableStateOf(false)}
                val at=ctl.index+1+index
                Row(Modifier.fillMaxWidth().clickable{ctl.select(at)}.heightIn(min=56.dp),verticalAlignment=Alignment.CenterVertically){
                    Cover(t,Modifier.size(42.dp).clip(RoundedCornerShape(7.dp)))
                    Column(Modifier.weight(1f).padding(horizontal=8.dp)){
                        Text(t.title,color=White,maxLines=1,overflow=TextOverflow.Ellipsis)
                        Text(t.artist,color=Soft,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                    if(t.id in ctl.picks)Icon(Icons.Default.AutoAwesome,"Wave",tint=Soft,modifier=Modifier.size(16.dp))
                    Box {
                        IconButton(onClick={edit=true},modifier=Modifier.pointerInput(t.id,at,tail.size) {
                            var dy=0f
                            detectVerticalDragGestures(onDragStart={dy=0f},onDragEnd={
                                val step=(dy/56.dp.toPx()).roundToInt()
                                if(step!=0)ctl.move(at,(at+step).coerceIn(ctl.index+1,ctl.queue.lastIndex))
                            }){change,delta->dy+=delta;change.consume()}
                        }){Icon(Icons.Default.DragHandle,tr("More"),tint=Soft)}
                        DropdownMenu(expanded=edit,onDismissRequest={edit=false}){
                            DropdownMenuItem(text={Text("↑")},onClick={ctl.move(at,at-1);edit=false},enabled=index>0)
                            DropdownMenuItem(text={Text("↓")},onClick={ctl.move(at,at+1);edit=false},enabled=index<tail.lastIndex)
                            DropdownMenuItem(text={Text(tr("Remove"))},onClick={ctl.remove(at);edit=false})
                        }
                    }
                }
            }
        }
    }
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
@Composable private fun LyricsPane(track:Track,ctl:PlaybackController){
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
                    Text(label,fontSize=if(time!=null)26.sp else 20.sp,fontWeight=if(time!=null)FontWeight.Bold else FontWeight.Medium,
                        color=if(time==null || chosen)White else Soft,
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
