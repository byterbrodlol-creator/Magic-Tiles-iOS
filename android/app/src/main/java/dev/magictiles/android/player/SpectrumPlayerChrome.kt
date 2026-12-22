package dev.magictiles.android.player

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.zIndex
import androidx.media3.common.Player
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.library.MotionArtwork
import dev.magictiles.android.model.Track
import dev.magictiles.android.model.isEphemeralTrackId
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.*

@Composable internal fun SpectrumPlayerChrome(
    track:Track,ctl:PlaybackController,pane:PlayerPane,vinyl:Boolean,visible:Boolean,tint:Color,favorite:Boolean,
    library:List<Track>,favorites:Set<String>,onPane:(PlayerPane)->Unit,
    onArtist:()->Unit,onFavorite:()->Unit,onMore:()->Unit,
    favoriteAvailable:Boolean=!track.id.isEphemeralTrackId(),favoriteEnabled:Boolean=true,paneContent:@Composable BoxScope.(PlayerPane)->Unit
){
    val base=if(vinyl)vinylPlayerBase else spectrumPlayerBase
    val accent by animateColorAsState(tint,tween(500,easing=FastOutSlowInEasing),label="Spectrum artwork accent")
    val reduced=!playerMotionAllowed()
    BoxWithConstraints(Modifier.fillMaxSize().background(base),contentAlignment=Alignment.TopCenter){
        val width=minOf(maxWidth,540.dp)
        val showCover=pane!=PlayerPane.Lyrics
        Column(Modifier.width(width).fillMaxHeight()
            .then(if(pane==PlayerPane.Queue)Modifier.clearAndSetSemantics{} else Modifier)
            .then(if(showCover)Modifier.verticalScroll(rememberScrollState())else Modifier)){
            Spacer(Modifier.height(12.dp))
            if(showCover){
                SpectrumTrackStrip(ctl.index,ctl.queue.size,accent)
                SpectrumSleeves(track,ctl,vinyl,accent,base,visible&&pane==PlayerPane.Cover,reduced)
                SpectrumCaption(track,ctl,accent,vinyl,favorite,reduced,visible&&pane==PlayerPane.Cover,onArtist,onFavorite,onMore,favoriteAvailable,favoriteEnabled)
                SpectrumTimeline(ctl,accent,vinyl,Modifier.fillMaxWidth().padding(horizontal=16.dp))
                SpectrumControls(ctl,accent,vinyl,library,favorites)
                SpectrumQueueLink(ctl){onPane(PlayerPane.Queue)}
                SpectrumLyricsPreview(track,ctl,accent,vinyl){onPane(PlayerPane.Lyrics)}
                Spacer(Modifier.height(18.dp))
            }else{
                Row(Modifier.fillMaxWidth().padding(horizontal=16.dp).height(48.dp),verticalAlignment=Alignment.CenterVertically){
                    PlayerTap(tr("Offline back to player"),Modifier.size(44.dp),click={onPane(PlayerPane.Cover)}){
                        PlayerVector(PlayerGlyph.Chevron,Modifier.size(20.dp).rotate(180f))
                    }
                    Cover(track,Modifier.size(37.dp))
                    Column(Modifier.weight(1f).padding(horizontal=10.dp)){
                        Text(track.title,color=spectrumPlayerText,fontSize=14.sp,maxLines=1,fontWeight=FontWeight.Bold,overflow=TextOverflow.Ellipsis)
                        Text(track.artist,color=spectrumPlayerMuted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                    PlayerTap(tr("More"),Modifier.size(44.dp),click=onMore){PlayerVector(PlayerGlyph.More,Modifier.size(20.dp))}
                }
                Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal=16.dp)){paneContent(PlayerPane.Lyrics)}
                SpectrumControls(ctl,accent,vinyl,library,favorites)
            }
        }
        SpectrumQueueOverlay(pane==PlayerPane.Queue,reduced,{onPane(PlayerPane.Cover)}){paneContent(PlayerPane.Queue)}
    }
}

@Composable private fun SpectrumTrackStrip(index:Int,count:Int,accent:Color){
    Row(Modifier.fillMaxWidth().height(20.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically,
        horizontalArrangement=Arrangement.spacedBy(9.dp)){
        Canvas(Modifier.weight(1f).height(4.dp)){
            val n=count.coerceIn(1,100);val gap=min(3.dp.toPx(),size.width/n*.20f)
            val extra=if(n==1)0f else min(26.dp.toPx(),size.width*.23f)
            val bar=(size.width-(n-1)*gap-extra)/n
            val here=(index.coerceAtLeast(0)*n/count.coerceAtLeast(1)).coerceIn(0,n-1)
            var x=0f
            repeat(n){i->
                val w=bar+if(i==here)extra else 0f
                drawRect(if(i==here)accent else Color.White.copy(alpha=.16f),Offset(x,0f),Size(w,size.height))
                x+=w+gap
            }
        }
        Text("${if(count==0)0 else index+1}/$count",color=spectrumPlayerMuted,fontSize=11.sp,fontFamily=FontFamily.Monospace,maxLines=1)
    }
}

@Composable private fun SpectrumSleeves(track:Track,ctl:PlaybackController,vinyl:Boolean,accent:Color,base:Color,visible:Boolean,reduced:Boolean){
    val vinylMotion=setting("vinylMotion",true)
    val scope=rememberCoroutineScope()
    val drag=remember(track.id){mutableFloatStateOf(0f)}
    val transition=remember(track.id){Animatable(0f)}
    var settling by remember(track.id){mutableStateOf(false)}
    val neighbors=ctl.queue
    val index=ctl.index
    val prev=neighbors.getOrNull(index-1)
    val next=neighbors.getOrNull(index+1)
    BoxWithConstraints(Modifier.fillMaxWidth().clipToBounds().drawBehind{
        drawRect(Brush.radialGradient(listOf(playerMix(base,accent,.13f),base),Offset(size.width*.5f,size.height*.32f),size.width*.72f))
    },contentAlignment=Alignment.Center){
        val side=PlayerVisualGeometry.spectrumCover(maxWidth.value,vinyl).dp
        val step=maxWidth*(if(vinyl)1.04f else .77f)
        Box(Modifier.fillMaxWidth().height(side+22.dp).pointerInput(track.id,prev?.id,next?.id,reduced){
            var dx=0f
            detectHorizontalDragGestures(onDragStart={dx=0f},onDragCancel={drag.floatValue=0f},onDragEnd={
                if(!settling){
                    val direction=if(dx<0)1 else -1
                    val exists=if(direction>0)next!=null else prev!=null
                    val commit=exists&&abs(drag.floatValue)>min(size.width*.19f,76.dp.toPx())
                    val from=drag.floatValue
                    val target=if(commit)-direction*step.toPx() else 0f
                    if(reduced){
                        drag.floatValue=0f
                        if(commit){if(direction>0)ctl.next()else ctl.previous()}
                    }else scope.launch{
                        settling=true;transition.snapTo(from)
                        transition.animateTo(target,tween(if(commit)max(120,(290*(1-abs(from)/step.toPx())).toInt())else 215,easing=playerEase))
                        if(ctl.track?.id==track.id&&commit){if(direction>0)ctl.next()else ctl.previous()}
                        // Keep transport as the single queue authority even when previous restarts this track.
                        if(ctl.track?.id==track.id&&commit)transition.animateTo(0f,tween(205,easing=playerEase))
                        drag.floatValue=0f;settling=false
                    }
                }
            }){event,delta->
                if(!settling){dx+=delta;val existing=if(dx<0)next!=null else prev!=null
                    val edge=if(existing)step.toPx()else 18.dp.toPx()
                    drag.floatValue=dx.coerceIn(-edge,edge);event.consume()}
            }
        },contentAlignment=Alignment.Center){
            val dragPx=if(settling)transition.value else drag.floatValue
            val active=ctl.playing
            for((slot,song) in listOf(0 to track,-1 to prev,1 to next).distinctBy{it.second?.id}){
                if(song==null)continue
                key(slot,song.id){
                    val move=if(vinyl&&vinylMotion&&active)1f else 0f
                    val slide by animateFloatAsState(move,if(reduced)snap()else tween(360,easing=playerEase),label="record sleeve travel")
                    Box(Modifier.offset(x=step*slot).size(side).zIndex(if(slot==0)2f else 1f).graphicsLayer{
                        translationX=dragPx
                        val distance=(abs(slot+dragPx/step.toPx())).coerceAtMost(1f)
                        if(!vinyl){scaleX=1-distance*.06f;scaleY=scaleX;alpha=1-distance*.28f}
                    },contentAlignment=Alignment.Center){
                        if(vinyl){
                            Box(Modifier.offset(x=side*.27f*slide).size(side*.87f).clip(CircleShape).background(Color(0xff19191c)),contentAlignment=Alignment.Center){
                                Canvas(Modifier.fillMaxSize()){
                                    drawCircle(Brush.linearGradient(listOf(Color(0xff343637),Color(0xff111113),Color(0xff303135))))
                                    for(i in 10..27)drawCircle(Color.White.copy(alpha=if(i%3==0).15f else .065f),
                                        size.minDimension*.0181f*i,style=Stroke(.6.dp.toPx()))
                                }
                                VinylRotor(active&&slot==0,vinylMotion,visible&&slot==0,accent)
                            }
                        }
                        Box(Modifier.offset(x=if(vinyl)-side*.18f*slide else 0.dp).size(side).shadow(11.dp,RectangleShape)
                            .border(1.dp,Color.White.copy(alpha=if(vinyl).20f else .16f)).clip(RectangleShape)){
                            Cover(song,Modifier.matchParentSize())
                            if(vinyl&&slot==0&&active&&visible)MotionArtwork(track,Modifier.matchParentSize())
                        }
                        if(slot==0&&ctl.buffering)CircularProgressIndicator(Modifier.size(28.dp),color=accent,strokeWidth=2.dp)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable private fun SpectrumCaption(track:Track,ctl:PlaybackController,accent:Color,vinyl:Boolean,favorite:Boolean,reduced:Boolean,
    visible:Boolean,onArtist:()->Unit,onFavorite:()->Unit,onMore:()->Unit,favoriteAvailable:Boolean,favoriteEnabled:Boolean){
    val menu=tr("More")
    Row(Modifier.fillMaxWidth().padding(horizontal=16.dp).height(87.dp),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f)){
            Row(Modifier.height(39.dp).fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){
                Text(track.title,Modifier.weight(1f,false).combinedClickable(onClickLabel=menu,onClick=onMore,onLongClick=onMore)
                    .then(if(!reduced&&visible)Modifier.basicMarquee()else Modifier),
                    color=spectrumPlayerText,fontSize=30.sp,lineHeight=37.sp,fontWeight=FontWeight.Bold,
                    fontStyle=if(vinyl)FontStyle.Normal else FontStyle.Italic,maxLines=1,overflow=TextOverflow.Ellipsis)
                if(track.id in ctl.picks)WavePickMark()
            }
            Row(Modifier.fillMaxWidth().height(44.dp).clickable(enabled=track.artist.isNotBlank(),onClick=onArtist),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(5.dp)){
                Text(track.artist,Modifier.weight(1f,false),color=accent,fontSize=15.sp,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
                if(track.artist.isNotBlank())PlayerVector(PlayerGlyph.Chevron,Modifier.size(12.dp),accent)
            }
        }
        if(favoriteAvailable)PlayerTap(tr("Favorites"),Modifier.size(42.dp,48.dp).testTag("player-favorite"),
            enabled=favoriteEnabled,selected=favorite,click=onFavorite){
            PlayerVector(PlayerGlyph.Heart,Modifier.size(24.dp),if(favorite)accent else Color.White,filled=favorite)
        }
    }
}

@Composable private fun SpectrumControls(ctl:PlaybackController,accent:Color,vinyl:Boolean,library:List<Track>,favorites:Set<String>){
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal=16.dp).height(66.dp),contentAlignment=Alignment.Center){
        val compact=maxWidth<312.dp
        val outer=if(compact)44.dp else 48.dp
        val skip=if(compact)44.dp else 54.dp
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
            PlayerTap(tr(if(ctl.shuffle==2)"Smart Shuffle" else "Offline shuffle"),Modifier.size(outer,52.dp),selected=ctl.shuffle!=0,
                click={ctl.cycleShuffle(library,favorites)}){
                PlayerVector(PlayerGlyph.Shuffle,Modifier.size(24.dp),if(ctl.shuffle!=0)accent else Color.White,ctl.shuffle==2)
            }
            NativeSkipButton(false,27,Modifier.size(skip,52.dp),apple=false,click=ctl::previous)
            Spacer(Modifier.weight(1f))
            Box(Modifier.size(82.dp,54.dp).drawBehind{
                if(vinyl)drawRect(accent)else drawPath(Path().apply{
                    moveTo(size.width*.15f,0f);lineTo(size.width,0f);lineTo(size.width*.85f,size.height);lineTo(0f,size.height);close()
                },accent)
            }){NativePlayButton(ctl.playing,29,Modifier.matchParentSize(),apple=false,ink=spectrumInk(accent),onClick=ctl::toggle)}
            Spacer(Modifier.weight(1f))
            NativeSkipButton(true,27,Modifier.size(skip,52.dp),apple=false,click=ctl::next)
            PlayerTap(tr("Offline repeat"),Modifier.size(outer,52.dp),selected=ctl.repeatMode!=Player.REPEAT_MODE_OFF,click=ctl::cycleRepeat){
                PlayerVector(PlayerGlyph.Repeat,Modifier.size(24.dp),if(ctl.repeatMode!=Player.REPEAT_MODE_OFF)accent else Color.White,ctl.repeatMode==Player.REPEAT_MODE_ONE)
            }
        }
    }
}

@Composable private fun SpectrumQueueLink(ctl:PlaybackController,onOpen:()->Unit){
    val next=ctl.queue.getOrNull(ctl.index+1)
    val line=Color.White.copy(alpha=.13f)
    Column(Modifier.fillMaxWidth().padding(start=16.dp,end=16.dp,top=4.dp)){
        HorizontalDivider(thickness=1.dp,color=line)
        Row(Modifier.fillMaxWidth().heightIn(min=54.dp).testTag("spectrum-queue-link").clickable(role=Role.Button,onClick=onOpen).padding(horizontal=2.dp),
            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
            Cover(next,Modifier.size(35.dp))
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(2.dp)){
                Text(tr("Offline queue"),color=spectrumPlayerText,fontSize=14.sp,lineHeight=16.sp,fontWeight=FontWeight.Bold)
                Text(tr("Next track"),color=spectrumPlayerMuted,fontSize=11.sp,lineHeight=13.sp)
            }
            Text((ctl.queue.size-ctl.index-1).coerceAtLeast(0).toString(),color=spectrumPlayerMuted,fontSize=12.sp,fontFamily=FontFamily.Monospace)
            PlayerVector(PlayerGlyph.Chevron,Modifier.size(18.dp).rotate(180f),Color.White)
        }
        HorizontalDivider(thickness=1.dp,color=line)
    }
}

@Composable private fun SpectrumLyricsPreview(track:Track,ctl:PlaybackController,accent:Color,vinyl:Boolean,open:()->Unit){
    val context=LocalContext.current.applicationContext
    val store=remember(context){LibraryStore.get(context)}
    var lines by remember(track.id){mutableStateOf<PlaybackLyrics?>(null)}
    LaunchedEffect(context,track.id,track.uri){
        store.observeLyrics(track.id).collectLatest{saved->
            val raw=saved ?: readLyrics(context,track)
            lines=withContext(Dispatchers.Default){PlaybackLyrics.parse(raw)}
        }
    }
    val index by remember(ctl){derivedStateOf{lines?.visibleAt(ctl.positionMs) ?: -1}}
    val display=lines?.lines.orEmpty().drop((index-1).coerceAtLeast(0)).take(3)
    val lyricsLabel=tr("Lyrics")
    Column(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=14.dp).heightIn(min=200.dp)
        .background(if(vinyl)vinylPlayerSurface else Color.White.copy(alpha=.045f)).border(1.dp,Color.White.copy(alpha=.13f))
        .testTag("open-player-lyrics").clickable(role=Role.Button,onClickLabel=lyricsLabel,onClick=open).padding(10.dp)){
        Row(Modifier.fillMaxWidth().height(34.dp),verticalAlignment=Alignment.CenterVertically){
            Text(lyricsLabel,Modifier.weight(1f),color=accent,fontSize=12.sp,fontWeight=FontWeight.Bold)
            PlayerVector(PlayerGlyph.Expand,Modifier.size(19.dp),spectrumPlayerText)
        }
        if(display.isEmpty())Text(tr("No lyrics available"),color=spectrumPlayerMuted,fontSize=15.sp)
        else display.forEachIndexed{i,line->
            Text(line.text,color=if((index-1).coerceAtLeast(0)+i==index)spectrumPlayerText else spectrumPlayerMuted,
                fontSize=20.sp,fontWeight=FontWeight.Bold,lineHeight=24.sp,maxLines=2,overflow=TextOverflow.Ellipsis,
                modifier=Modifier.padding(vertical=3.dp))
        }
    }
}
