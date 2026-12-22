package dev.magictiles.android.player

import android.content.Context
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.library.MotionArtwork
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.Track
import dev.magictiles.android.model.isEphemeralTrackId
import dev.magictiles.android.settings.tr
import kotlin.math.*

internal fun LayoutCoordinates.playerFrame()=Rect(positionInRoot(),Size(size.width.toFloat(),size.height.toFloat()))

internal enum class PlayerPane { Cover,Lyrics,Queue }
internal val appleTint=Color(1f,.19f,.33f)
internal val spectrumPlayerText=Color(0xfff4f4f1)
internal val spectrumPlayerMuted=Color(0xffa6a8ad)
internal val spectrumPlayerBase=Color(0xff111310)
internal val vinylPlayerBase=Color(0xff141519)
internal val vinylPlayerSurface=Color(0xff1b1d21)

internal fun playerMix(a:Color,b:Color,p:Float):Color{
    val t=p.coerceIn(0f,1f)
    return Color(a.red+(b.red-a.red)*t,a.green+(b.green-a.green)*t,a.blue+(b.blue-a.blue)*t,a.alpha+(b.alpha-a.alpha)*t)
}
internal fun spectrumPlayerAccent(color:Color):Color{
    val base=Color(0xff242721).luminance()
    for(i in 0..40){val candidate=playerMix(color,Color.White,i/40f);if((candidate.luminance()+.05)/(base+.05)>=4.5)return candidate}
    return Color.White
}

@Composable internal fun playerMotionAllowed():Boolean{
    val context=LocalContext.current
    val current by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsState()
    // Never start the perpetual artwork/backdrop animation while backgrounded.
    return current.isAtLeast(Lifecycle.State.RESUMED) &&
        Settings.Global.getFloat(context.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)>0f &&
        (context.getSystemService(Context.POWER_SERVICE) as? PowerManager)?.isPowerSaveMode!=true
}

@Composable internal fun AppleMusicBackdrop(source:Color,moving:Boolean,modifier:Modifier=Modifier) {
    val tint=animateColorAsState(source,tween(460,easing=FastOutSlowInEasing),label="artwork backdrop hue")
    val phase=remember{Animatable(0f)}
    val active=moving && playerMotionAllowed()
    LaunchedEffect(active){
        if(!active){phase.animateTo(0f,tween(300,easing=LinearOutSlowInEasing));return@LaunchedEffect}
        phase.animateTo(1f,infiniteRepeatable(tween(13_000,easing=FastOutSlowInEasing),RepeatMode.Reverse))
    }
    Canvas(modifier){
        val color=tint.value
        val upper=playerMix(Color(.13f,.13f,.13f),color,.47f)
        val low=playerMix(Color(.09f,.09f,.09f),color,.18f)
        drawRect(Brush.linearGradient(listOf(upper,low),Offset.Zero,Offset(size.width,size.height)))
        val p=phase.value
        val centre=center+Offset((-72+150*p).dp.toPx(),(-230+196*p).dp.toPx())
        drawRect(Brush.radialGradient(listOf(color.copy(alpha=.35f),color.copy(alpha=0f)),centre,420.dp.toPx()))
    }
}

@Composable internal fun ApplePlayerChrome(
    track:Track,controller:PlaybackController,appearance:Appearance,pane:PlayerPane,favorite:Boolean,
    onPane:(PlayerPane)->Unit,onLibrary:()->Unit,onClose:()->Unit,onArtist:()->Unit,
    onFavorite:()->Unit,onMore:()->Unit,moreMenu:@Composable ()->Unit={},modifier:Modifier=Modifier,showHero:Boolean=true,
    favoriteAvailable:Boolean=!track.id.isEphemeralTrackId(),favoriteEnabled:Boolean=true,
    onArtworkFrame:(Rect)->Unit={},
    onDismissTravel:(Float?)->Unit={},paneContent:@Composable BoxScope.()->Unit
){
    val backLabel=tr("Back")
    val reduced=!playerMotionAllowed()
    val liquid=appearance==Appearance.IOS26
    val snapMotion=if(reduced)snap<Dp>() else spring(dampingRatio=.92f,stiffness=255f)
    val coverState=rememberUpdatedState(onArtworkFrame)
    val dragState=rememberUpdatedState(onDismissTravel)
    val paneRise=with(LocalDensity.current){10.dp.roundToPx()}
    BoxWithConstraints(modifier.fillMaxSize(),contentAlignment=Alignment.TopCenter){
        val width=minOf(maxWidth,PlayerVisualGeometry.APPLE_CONTENT_MAX.dp)
        val compact=maxHeight<PlayerVisualGeometry.APPLE_COMPACT_HEIGHT.dp
        val short=maxHeight<460.dp
        val scroll=rememberScrollState()
        Column((if(short)Modifier.verticalScroll(scroll)else Modifier).width(width).then(if(short)Modifier.height(510.dp)else Modifier.fillMaxHeight()),
            horizontalAlignment=Alignment.CenterHorizontally){
            Box(Modifier.fillMaxWidth().height(44.dp).testTag("apple-player-grabber")
                .appleDismissGesture(controller,false,onClose,dragState.value).clickable(onClickLabel=backLabel,role=Role.Button,onClick=onClose).semantics{contentDescription=backLabel},
                contentAlignment=Alignment.Center){
                Box(Modifier.size(if(liquid)40.dp else 35.dp,5.dp).background(Color.White.copy(alpha=.52f),CircleShape))
            }
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()){
                val g=PlayerVisualGeometry.appleStage(maxWidth.value,maxHeight.value,compact)
                val imageSide=if(pane==PlayerPane.Cover)g.coverSide*(if(!controller.playing&&!reduced).84f else 1f)else 52f
                val side by animateDpAsState(imageSide.dp,snapMotion,label="sleeve side")
                val x by animateDpAsState((if(pane==PlayerPane.Cover)(maxWidth.value-imageSide)/2 else 24f).dp,snapMotion,label="sleeve x")
                val y by animateDpAsState((if(pane==PlayerPane.Cover)(g.artworkHeight-imageSide)/2 else 2f).dp,snapMotion,label="sleeve y")
                val titleY by animateDpAsState((if(pane==PlayerPane.Cover)g.headerTop else 0f).dp,snapMotion,label="header slide")
                val leading by animateDpAsState(if(pane==PlayerPane.Cover)32.dp else 88.dp,snapMotion,label="header lead")
                val radius by animateDpAsState(if(pane==PlayerPane.Cover)12.dp else 7.dp,snapMotion,label="sleeve corners")
                Box(Modifier.fillMaxWidth().height(g.artworkHeight.dp)
                    .then(if(pane==PlayerPane.Cover)Modifier.appleDismissGesture(controller,true,onClose,dragState.value)else Modifier))
                androidx.compose.animation.AnimatedVisibility(pane!=PlayerPane.Cover,Modifier.fillMaxSize().padding(top=64.dp),
                    enter=if(reduced)EnterTransition.None else fadeIn(tween(180,delayMillis=240))+
                        slideInVertically(tween(180,delayMillis=240)){paneRise},
                    exit=if(reduced)ExitTransition.None else fadeOut(tween(75))){
                    Box(Modifier.fillMaxSize().clip(RectangleShape),content= paneContent)
                }
                ApplePlayerMeta(track,pane,controller,favorite,onArtist,onFavorite,onMore,moreMenu,favoriteAvailable,favoriteEnabled,Modifier.offset(y=titleY).height(56.dp)
                    .fillMaxWidth().padding(start=leading,end=22.dp))
                val sleeveMotion=remember{Animatable(0f)}
                val moving=pane==PlayerPane.Cover&&controller.playing&&!reduced&&showHero
                LaunchedEffect(moving){
                    if(!moving){sleeveMotion.animateTo(0f,tween(300,easing=LinearOutSlowInEasing));return@LaunchedEffect}
                    sleeveMotion.animateTo(1f,infiniteRepeatable(tween(12_000,easing=FastOutSlowInEasing),RepeatMode.Reverse))
                }
                val sleeveShape=RoundedCornerShape(radius)
                Box(Modifier.offset(x=x,y=y).size(side).onGloballyPositioned{coverState.value(it.playerFrame())}
                    .testTag(if(pane==PlayerPane.Cover)"apple-player-large-cover" else "apple-player-artwork")
                    .then(if(pane!=PlayerPane.Cover) Modifier.clickable(onClickLabel=tr("Offline back to player"),role=Role.Button){onPane(PlayerPane.Cover)}
                    else Modifier.semantics{contentDescription=track.title})
                    .graphicsLayer{alpha=if(showHero)1f else 0f}
                    .shadow(22.dp,sleeveShape).clip(sleeveShape)){
                    Cover(track,Modifier.matchParentSize().graphicsLayer{
                        val z=1f+sleeveMotion.value*.035f;scaleX=z;scaleY=z
                    })
                    if(showHero&&controller.playing&&pane==PlayerPane.Cover)MotionArtwork(track,Modifier.matchParentSize())
                }
            }
            AppleTimeline(controller,Modifier.fillMaxWidth().padding(horizontal=32.dp))
            Spacer(Modifier.height(2.dp))
            Row(Modifier.fillMaxWidth().height(if(compact)64.dp else 90.dp),horizontalArrangement=Arrangement.spacedBy(
                if(compact)22.dp else 34.dp,Alignment.CenterHorizontally),verticalAlignment=Alignment.CenterVertically){
                val skip=if(compact)28 else 34;val play=if(compact)42 else 52
                NativeSkipButton(false,skip,Modifier.size((skip+25).dp,(skip+16).dp),appleStageGlyph=true,click=controller::previous)
                NativePlayButton(controller.playing,play,Modifier.size((play+22).dp,(play+16).dp),
                    appleStageGlyph=true,onClick=controller::toggle)
                NativeSkipButton(true,skip,Modifier.size((skip+25).dp,(skip+16).dp),appleStageGlyph=true,click=controller::next)
            }
            Spacer(Modifier.height(2.dp))
            AppleVolume(controller,Modifier.fillMaxWidth().padding(horizontal=30.dp))
            Spacer(Modifier.height(2.dp))
            val toolbar=if(liquid)Modifier.clip(CircleShape).background(Color.Black.copy(alpha=.25f))
                .border(.75.dp,Color.White.copy(alpha=.14f),CircleShape)else Modifier
            Row(toolbar.padding(horizontal=15.dp,vertical=4.dp),
                horizontalArrangement=Arrangement.spacedBy(if(compact||width<360.dp)40.dp else 58.dp),verticalAlignment=Alignment.CenterVertically){
                ApplePaneAction(PlayerGlyph.Lyrics,tr("Lyrics"),pane==PlayerPane.Lyrics,Modifier.testTag("open-player-lyrics")){
                    onPane(if(pane==PlayerPane.Lyrics)PlayerPane.Cover else PlayerPane.Lyrics)
                }
                ApplePaneAction(PlayerGlyph.Library,tr("Music library"),true,action=onLibrary)
                ApplePaneAction(PlayerGlyph.Queue,tr("Queue"),pane==PlayerPane.Queue,Modifier.testTag("apple-pane-queue")){
                    onPane(if(pane==PlayerPane.Queue)PlayerPane.Cover else PlayerPane.Queue)
                }
            }
            Spacer(Modifier.height(if(compact)2.dp else 12.dp))
        }
    }
}

@Composable private fun ApplePlayerMeta(track:Track,pane:PlayerPane,controller:PlaybackController,favorite:Boolean,
                                      artist:()->Unit,like:()->Unit,more:()->Unit,moreMenu:@Composable ()->Unit,
                                      favoriteAvailable:Boolean,favoriteEnabled:Boolean,modifier:Modifier){
    val titleSize by animateFloatAsState(if(pane==PlayerPane.Cover)21f else 17f,tween(300,easing=playerEase),label="title type")
    val artistSize by animateFloatAsState(if(pane==PlayerPane.Cover)20f else 15f,tween(300,easing=playerEase),label="artist type")
    Row(modifier,verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)){
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){
                Text(track.title,color=Color.White,fontSize=titleSize.sp,lineHeight=(titleSize+3).sp,letterSpacing=0.sp,
                    fontWeight=if(pane==PlayerPane.Cover)FontWeight.Bold else FontWeight.Medium,maxLines=1,overflow=TextOverflow.Ellipsis,modifier=Modifier.weight(1f,false))
                if(track.id in controller.picks)WavePickMark()
            }
            Text(track.artist,color=Color.White.copy(alpha=.72f),fontSize=artistSize.sp,lineHeight=(artistSize+2).sp,
                letterSpacing=0.sp,maxLines=1,overflow=TextOverflow.Ellipsis,modifier=Modifier.clickable(enabled=track.artist.isNotBlank(),onClick=artist))
        }
        if(favoriteAvailable)PlayerTap(tr("Favorites"),Modifier.size(44.dp).testTag("player-favorite"),
            enabled=favoriteEnabled,selected=favorite,click=like){
            PlayerVector(PlayerGlyph.Star,Modifier.size(24.dp),filled=favorite)
        }
        Box(Modifier.size(44.dp)){
            PlayerTap(track.title,Modifier.matchParentSize().testTag("apple-player-more"),click=more){
                PlayerVector(PlayerGlyph.More,Modifier.size(23.dp))
            }
            moreMenu()
        }
    }
}

@Composable private fun ApplePaneAction(icon:PlayerGlyph,label:String,chosen:Boolean,modifier:Modifier=Modifier,action:()->Unit){
    PlayerTap(label,modifier.size(44.dp),selected=chosen,click=action){
        PlayerVector(icon,Modifier.size(25.dp),Color.White.copy(alpha=if(chosen)1f else .70f),
            filled=chosen&&icon==PlayerGlyph.Lyrics)
    }
}

private fun Modifier.appleDismissGesture(controller:PlaybackController,skip:Boolean,onDismiss:()->Unit,travel:(Float?)->Unit)=
    pointerInput(controller,skip){
        var dx=0f;var dy=0f;var axis=0;val velocity=VelocityTracker()
        detectDragGestures(onDragStart={dx=0f;dy=0f;axis=0;velocity.resetTracking()},onDragCancel={travel(null)},onDragEnd={
            val projected=dy+velocity.calculateVelocity().y*.20f
            if(axis==2&&(dy>100.dp.toPx()||dy>32.dp.toPx()&&projected>220.dp.toPx()))onDismiss()
            else if(skip&&axis==1&&abs(dx)>65.dp.toPx()){
                if(dx<0)controller.next() else controller.previous()
            };travel(null)
        }){c,delta->
            dx+=delta.x;dy+=delta.y
            if(axis==0&&max(abs(dx),abs(dy))>=12.dp.toPx())axis=if(abs(dx)>abs(dy))1 else 2
            velocity.addPosition(c.uptimeMillis,Offset(dx,dy))
            if(axis==2&&dy>0)travel(dy);if(axis!=0)c.consume()
        }
    }

@Composable internal fun WavePickMark(){
    Row(Modifier.clip(CircleShape).background(Color.White.copy(alpha=.16f)).padding(horizontal=5.dp,vertical=2.dp),
        horizontalArrangement=Arrangement.spacedBy(3.dp),verticalAlignment=Alignment.CenterVertically){
        Canvas(Modifier.size(10.dp)){for(i in 0..4){
            val h=(if(i%2==0).48f else .80f)*size.height
            drawLine(Color.White,Offset(size.width*(i+.5f)/5,center.y-h/2),Offset(size.width*(i+.5f)/5,center.y+h/2),1.dp.toPx())
        }}
        Text(tr("Wave"),color=Color.White,fontSize=10.sp,fontWeight=FontWeight.SemiBold,maxLines=1)
    }
}
