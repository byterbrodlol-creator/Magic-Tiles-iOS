package dev.magictiles.android.player

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.settings.tr
import kotlin.math.*

@OptIn(ExperimentalFoundationApi::class)
@Composable internal fun NativeMiniPlayer(
    controller:PlaybackController,appearance:Appearance,onExpand:()->Unit,
    modifier:Modifier=Modifier,showArtwork:Boolean=true,onArtworkFrame:(Rect)->Unit={},onCardFrame:(Rect)->Unit={},
    onLift:(Float?)->Unit={},onMore:(()->Unit)?=null,classicLibraryMaterial:Boolean=false,
    liquidHorizontalInset:Boolean=true,compactBadge:Boolean=false,contextMenu:@Composable ()->Unit={}
){
    val track=controller.track ?: return
    val isApple=appearance!=Appearance.Spectrum
    val liquid=appearance==Appearance.IOS26
    val showProgress=setting("miniProgress",false)
    val vinyl=setting("vinylStyle",true)
    val vinylMotion=setting("vinylMotion",true)
    val progress=if(controller.durationMs>0)(controller.positionMs.toFloat()/controller.durationMs).coerceIn(0f,1f)else 0f
    val surface=when{
        liquid->Modifier.appleGlass()
        isApple&&classicLibraryMaterial->Modifier.appleClassicLibraryMaterial()
        isApple->Modifier.background(Color(0xff242424))
        vinyl->Modifier.background(vinylPlayerSurface)
        else->Modifier.background(Color(0xff242721))
    }
    val expand by rememberUpdatedState(onExpand);val lift by rememberUpdatedState(onLift)
    val frameArt by rememberUpdatedState(onArtworkFrame);val frameMini by rememberUpdatedState(onCardFrame)
    val label=tr("Playing now")+": "+track.title
    val moreLabel=tr("More")
    val left=if(liquid)15.dp else if(isApple)18.dp else 6.dp
    val right=if(isApple)10.dp else 6.dp
    val artwork=if(liquid)34.dp else if(isApple)42.dp else 37.dp
    val side=if(isApple)50.dp else 44.dp
    val fg=if(isApple)Color.White else spectrumPlayerText
    val accent=LocalMusicAccent.current ?: spectrumPlayerAccent(MaterialTheme.colorScheme.primary)
    Box(modifier.fillMaxWidth().then(if(liquid&&liquidHorizontalInset)Modifier.padding(horizontal=14.dp)else Modifier)){
        Box(Modifier.fillMaxWidth().height(if(liquid||!isApple)56.dp else 64.dp)
            .testTag("mini-player").onGloballyPositioned{frameMini(it.boundsInRoot())}
            .then(surface)){
            Row(Modifier.matchParentSize().padding(start=left,end=right),
                horizontalArrangement=Arrangement.spacedBy(if(isApple)0.dp else 4.dp),
                verticalAlignment=Alignment.CenterVertically){
                Row(Modifier.weight(1f).fillMaxHeight().combinedClickable(role=Role.Button,onClickLabel=label,
                    onLongClickLabel=if(onMore==null)null else moreLabel,onLongClick=onMore,onClick={expand()})
                    .testTag(if(isApple)"apple-player-open" else "spectrum-player-open")
                    .then(if(isApple)Modifier.pointerInput(controller,liquid){
                        var dx=0f;var dy=0f;var axis=0;val velocity=VelocityTracker()
                        detectDragGestures(onDragStart={dx=0f;dy=0f;axis=0;velocity.resetTracking()},
                            onDragCancel={lift(null)},onDragEnd={
                                if(axis==1 && abs(dx)>46.dp.toPx()){if(dx<0)controller.next()else controller.previous()}
                                if(axis==2){
                                    val projected=dy+velocity.calculateVelocity().y*.20f
                                    if(dy < -65.dp.toPx()||dy < -22.dp.toPx() && projected< -115.dp.toPx())expand()
                                }
                                lift(null)
                            }){c,delta->
                            dx+=delta.x;dy+=delta.y
                            if(axis==0&&max(abs(dx),abs(dy))>=10.dp.toPx())axis=if(abs(dx)>abs(dy))1 else 2
                            velocity.addPosition(c.uptimeMillis,Offset(dx,dy))
                            if(axis==2&&liquid&&dy<0)lift(-dy)
                            if(axis!=0)c.consume()
                        }
                    }else Modifier),
                    verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(if(isApple)12.dp else 7.dp)){
                    val sleeve=if(isApple)RoundedCornerShape(7.dp)else RectangleShape
                    val opened=!isApple&&vinyl&&vinylMotion&&controller.playing
                    val travel by animateDpAsState(if(opened)10.dp else 0.dp,tween(620,easing=playerEase),label="mini sleeve")
                    Box(Modifier.size(artwork).onGloballyPositioned{frameArt(it.boundsInRoot())},contentAlignment=Alignment.Center){
                        if(!isApple&&vinyl){
                            Box(Modifier.offset(x=travel).size(artwork*.88f).clip(CircleShape).background(Color.Black).border(.6.dp,Color.White.copy(alpha=.17f),CircleShape),contentAlignment=Alignment.Center){
                                Box(Modifier.size(artwork*.23f).background(accent,CircleShape))
                            }
                        }
                        if(showArtwork)Cover(track,Modifier.offset(x=-travel*.45f).matchParentSize().clip(sleeve))
                    }
                    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(if(isApple)5.dp else 3.dp)){
                        Row(horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
                            Text(track.title,color=fg,fontSize=if(isApple)16.sp else 13.sp,lineHeight=if(isApple)19.sp else 15.sp,
                                maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=if(isApple)FontWeight.Medium else FontWeight.Bold,
                                modifier=Modifier.weight(1f,false))
                            if(isApple && !(liquid&&compactBadge) && track.id in controller.picks)WavePickMark()
                        }
                        if(liquid&&compactBadge&&track.id in controller.picks)WavePickMark()
                        if(!isApple){
                            Row(horizontalArrangement=Arrangement.spacedBy(5.dp),verticalAlignment=Alignment.CenterVertically){
                                Text(track.artist,color=spectrumPlayerMuted,fontSize=11.sp,lineHeight=13.sp,maxLines=1,overflow=TextOverflow.Ellipsis,
                                    modifier=Modifier.weight(1f,false))
                                if(track.id in controller.picks)WavePickMark()
                            }
                        }else if(showProgress){
                            Canvas(Modifier.fillMaxWidth().height(2.dp).clip(CircleShape)){
                                drawRect(Color.White.copy(alpha=.17f))
                                drawRect(Color.White.copy(alpha=.76f),size=Size(size.width*progress,size.height))
                            }
                        }
                    }
                }
                NativePlayButton(controller.playing,23,Modifier.size(side),apple=isApple,scalePress=false,onClick=controller::toggle)
                NativeSkipButton(true,if(isApple)21 else 23,Modifier.size(side),apple=isApple,scalePress=false,click=controller::next)
            }
            if(isApple)Box(Modifier.align(Alignment.TopEnd)){contextMenu()}
            if(!isApple)Canvas(Modifier.align(Alignment.TopCenter).fillMaxWidth().height(2.dp)){
                drawRect(accent,size=Size(size.width*progress,size.height))
            }else if(!liquid&&!classicLibraryMaterial)HorizontalDivider(Modifier.align(Alignment.TopCenter),thickness=.5.dp,color=Color.White.copy(alpha=.14f))
        }
    }
}
