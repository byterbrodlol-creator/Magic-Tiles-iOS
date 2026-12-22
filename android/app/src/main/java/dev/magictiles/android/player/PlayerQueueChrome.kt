package dev.magictiles.android.player

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.platform.LocalDensity
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.tr

// Native/OfflinePlayerView.swift:136–142. All dimensions below are logical points/dp.
internal fun queueSheetHeight(height:Float)=minOf(height,maxOf(320f,height*.70f))
internal fun canShuffleQueue(tailCount:Int)=tailCount>=2
// A stable key even if an external MediaSession provides duplicated recordings.
internal fun queueRowKeys(ids:List<String>):List<String>{
    val occurrences=mutableMapOf<String,Int>()
    return ids.map{id->val n=occurrences[id]?:0;occurrences[id]=n+1;"$n:$id"}
}
internal fun canCycleQueue(id:String?)=id!=null&&!id.startsWith("catalog-temp:archive:")

@Composable internal fun SpectrumQueueOverlay(open:Boolean,reduced:Boolean,onClose:()->Unit,
    content:@Composable BoxScope.()->Unit){
    val state=remember{MutableTransitionState(false)}.also{it.targetState=open}
    val travel=rememberTransition(state,label="Spectrum queue sheet and scrim")
    if(!state.currentState&&!state.targetState&&state.isIdle)return
    val enter=tween<IntOffset>(360,easing=playerEase)
    val exit=tween<IntOffset>(240,easing=CubicBezierEasing(.42f,0f,.58f,1f))
    BoxWithConstraints(Modifier.fillMaxSize(),contentAlignment=Alignment.BottomCenter){
        val h=queueSheetHeight(maxHeight.value).dp
        val close=tr("Close")
        travel.AnimatedVisibility({it},enter=if(reduced)EnterTransition.None else fadeIn(tween(360,easing=playerEase)),
            exit=if(reduced)ExitTransition.None else fadeOut(tween(240)),modifier=Modifier.matchParentSize()){
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.55f)).clickable(
                interactionSource=remember{MutableInteractionSource()},indication=null,role=Role.Button,onClickLabel=close,onClick=onClose
            ).semantics{contentDescription=close})
        }
        travel.AnimatedVisibility({it},enter=if(reduced)EnterTransition.None else slideInVertically(enter){it},
            exit=if(reduced)ExitTransition.None else slideOutVertically(exit){it}){
            Box(Modifier.fillMaxWidth().height(h).testTag("spectrum-queue-sheet")
                // Catch taps on panel padding without claiming the buttons' events.
                .pointerInput(Unit){detectTapGestures{}},content=content)
        }
    }
}

@Composable private fun QueueMark(close:Boolean,size:Dp,tint:Color=Color.White,apple:Boolean=false){
    Canvas(Modifier.size(size)){
        val u=this.size.minDimension/24f
        fun line(x1:Int,y1:Int,x2:Int,y2:Int)=drawLine(tint,Offset(x1*u,y1*u),Offset(x2*u,y2*u),
            if(apple)2f*u else 1.8.dp.toPx(),if(apple)StrokeCap.Round else StrokeCap.Square)
        if(close){line(5,5,19,19);line(19,5,5,19)}else{line(12,3,12,21);line(3,12,21,12)}
    }
}

@Composable private fun ModeButton(label:String,stateText:String,value:Int,selected:Boolean,enabled:Boolean,
    reduced:Boolean,tag:String,onClick:()->Unit,content:@Composable BoxScope.()->Unit){
    val scale=remember{Animatable(1f)}
    var previous by remember{mutableIntStateOf(value)}
    LaunchedEffect(value,reduced){
        val changed=value!=previous
        previous=value
        if(reduced||!changed){scale.snapTo(1f);return@LaunchedEffect}
        scale.snapTo(.86f)
        scale.animateTo(1f,spring(dampingRatio=.48f,stiffness=470f))
    }
    PlayerTap(label,Modifier.size(44.dp).testTag(tag).semantics{stateDescription=stateText},enabled,selected,
        scalePress=!reduced,click=onClick){
        Box(Modifier.fillMaxSize().background(Color.White.copy(alpha=if(selected).28f else 0f),CircleShape),contentAlignment=Alignment.Center){
            Box(Modifier.graphicsLayer{scaleX=scale.value;scaleY=scale.value},contentAlignment=Alignment.Center,content=content)
        }
    }
}

// MusicAppearance.upcoming: four fixed placements. The glyph responds, not its hit target.
@Composable internal fun AppleQueueHeader(shuffle:Int,repeat:Int,enabled:Boolean,reduced:Boolean,onShuffle:()->Unit,
    onRepeat:()->Unit,onAdd:()->Unit){
    Row(Modifier.fillMaxWidth().heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically,
        horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Text(tr("Next"),Modifier.weight(1f),fontSize=17.sp,fontWeight=FontWeight.SemiBold,color=Color.White,
            maxLines=1,overflow=TextOverflow.Ellipsis)
        ModeButton(tr("Offline shuffle"),tr(if(shuffle==2)"Smart Shuffle" else if(shuffle!=0)"On" else "Off"),
            shuffle,shuffle!=0,enabled,reduced,"queue-shuffle",onShuffle){
            Box(Modifier.size(21.dp)){
                PlayerVector(PlayerGlyph.Shuffle,Modifier.fillMaxSize())
                if(shuffle==2)Canvas(Modifier.align(Alignment.TopEnd).offset(8.dp,(-7).dp).size(10.dp)){
                    val u=size.minDimension/10f
                    fun star(x:Float,y:Float,r:Float){
                        val p=Path().apply{moveTo(x*u,(y-r)*u);lineTo((x+r*.23f)*u,(y-r*.23f)*u)
                            lineTo((x+r)*u,y*u);lineTo((x+r*.23f)*u,(y+r*.23f)*u);lineTo(x*u,(y+r)*u)
                            lineTo((x-r*.23f)*u,(y+r*.23f)*u);lineTo((x-r)*u,y*u);lineTo((x-r*.23f)*u,(y-r*.23f)*u);close()}
                        drawPath(p,Color.White)
                    }
                    star(5.8f,5.6f,4f);star(2f,2f,1.8f)
                }
            }
        }
        ModeButton(tr("Offline repeat"),if(repeat==1)"1" else tr(if(repeat!=0)"On" else "Off"),
            repeat,repeat!=0,enabled,reduced,"queue-repeat",onRepeat){
            PlayerVector(PlayerGlyph.Repeat,Modifier.size(21.dp))
            if(repeat==1)Text("1",fontSize=8.sp,lineHeight=8.sp,fontWeight=FontWeight.Bold,color=Color.White,
                modifier=Modifier.clearAndSetSemantics{})
        }
        PlayerTap(tr("Offline add to queue"),Modifier.size(44.dp),scalePress=!reduced,click=onAdd){QueueMark(false,21.dp,apple=true)}
    }
}

@Composable internal fun SpectrumQueueHeader(vinyl:Boolean,accent:Color,count:Int,track:Track?,playing:Boolean,
    progress:()->Float,pick:Boolean,fadeAvailable:Boolean,onFade:()->Unit,onClose:()->Unit,onToggle:()->Unit,
    onNext:()->Unit,onShuffle:()->Unit){
    val reduced=!playerMotionAllowed()
    Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
        Box(Modifier.fillMaxWidth().padding(top=12.dp),contentAlignment=Alignment.Center){
            Spacer(Modifier.size(34.dp,4.dp).background(Color.White.copy(alpha=.35f),CircleShape))
        }
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
            Text(tr("Offline queue"),Modifier.weight(1f),fontSize=if(vinyl)26.sp else 24.sp,color=spectrumPlayerText,
                fontWeight=if(vinyl)FontWeight.Bold else FontWeight.Black,fontStyle=if(vinyl)FontStyle.Normal else FontStyle.Italic,
                maxLines=1,overflow=TextOverflow.Ellipsis)
            if(fadeAvailable){
                var expanded by remember(track?.id){mutableStateOf(false)}
                Box{
                    PlayerTap(track?.title.orEmpty(),Modifier.size(44.dp),scalePress=!reduced,click={expanded=true}){
                        PlayerVector(PlayerGlyph.More,Modifier.size(20.dp))
                    }
                    if(expanded) QueueOptions(false,{expanded=false}){
                        QueueOption(tr("Smart Crossfade")){expanded=false;onFade()}
                    }
                }
            }
            PlayerTap(tr("Close"),Modifier.size(44.dp),scalePress=!reduced,click=onClose){QueueMark(true,20.dp)}
        }
        if(track!=null){
            Text(tr("Playing now"),fontSize=11.sp,fontWeight=FontWeight.Bold,color=spectrumPlayerMuted)
            Box(Modifier.fillMaxWidth()){
                Row(Modifier.fillMaxWidth().padding(6.dp),verticalAlignment=Alignment.CenterVertically,
                    horizontalArrangement=Arrangement.spacedBy(4.dp)){
                    Row(Modifier.weight(1f).heightIn(min=44.dp).clickable(role=Role.Button,onClick=onClose),
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(7.dp)){
                        Cover(track,Modifier.size(37.dp))
                        Column(verticalArrangement=Arrangement.spacedBy(3.dp)){
                            Text(track.title,color=spectrumPlayerText,fontSize=13.sp,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(5.dp)){
                                Text(track.artist,Modifier.weight(1f,false),color=spectrumPlayerMuted,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                                if(pick)WavePickMark()
                            }
                        }
                    }
                    NativePlayButton(playing,23,Modifier.size(44.dp),apple=false,scalePress=!reduced,onClick=onToggle)
                    NativeSkipButton(true,23,Modifier.size(44.dp),apple=false,scalePress=!reduced,click=onNext)
                }
                Canvas(Modifier.fillMaxWidth().height(2.dp)){drawRect(accent,size=size.copy(width=size.width*progress().coerceIn(0f,1f)))}
            }
        }
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
            Text(tr("Next")+" / "+count,Modifier.weight(1f),color=spectrumPlayerMuted,fontSize=12.sp,
                fontWeight=FontWeight.Bold,fontFamily=FontFamily.Monospace)
            val canShuffle=canShuffleQueue(count)
            Row(Modifier.heightIn(min=44.dp).alpha(if(canShuffle)1f else .3f).clickable(
                enabled=canShuffle,role=Role.Button,interactionSource=remember{MutableInteractionSource()},indication=null,onClick=onShuffle),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){
                PlayerVector(PlayerGlyph.Shuffle,Modifier.size(19.dp),accent)
                Text(tr("Offline shuffle queue"),color=accent,fontSize=12.sp,fontWeight=FontWeight.Bold)
            }
        }
    }
}

@Composable internal fun SpectrumQueueAdd(onAdd:()->Unit){
    Row(Modifier.testTag("spectrum-queue-add").fillMaxWidth().heightIn(min=44.dp).background(spectrumPlayerBase)
        .clickable(interactionSource=remember{MutableInteractionSource()},indication=null,role=Role.Button,onClick=onAdd),
        horizontalArrangement=Arrangement.spacedBy(7.dp,Alignment.CenterHorizontally),verticalAlignment=Alignment.CenterVertically){
        QueueMark(false,19.dp);Text(tr("Offline add to queue"),color=spectrumPlayerText,fontSize=15.sp,fontWeight=FontWeight.Bold)
    }
}

// UIKit owns its menu presentation on iOS. Use a focusable native Compose popup, not
// a modal screen: choose below/above the tapped row, including rotated/short viewports.
internal fun queuePopupOffset(anchor:IntRect,viewport:IntSize,menu:IntSize,inset:Int,rtl:Boolean):IntOffset {
    val x=if(rtl)anchor.left else anchor.right-menu.width
    val below=anchor.bottom
    val above=anchor.top-menu.height
    val y=if(below+menu.height<=viewport.height-inset)below else above
    fun safe(value:Int,total:Int,used:Int):Int{
        val gap=minOf(inset,((total-used)/2).coerceAtLeast(0))
        return value.coerceIn(gap,(total-used-gap).coerceAtLeast(gap))
    }
    return IntOffset(safe(x,viewport.width,menu.width),safe(y,viewport.height,menu.height))
}

@Composable internal fun QueueOptions(apple:Boolean,onDismiss:()->Unit,content:@Composable ColumnScope.()->Unit){
    val inset=with(LocalDensity.current){8.dp.roundToPx()}
    val position=remember(inset){object:PopupPositionProvider{
        override fun calculatePosition(anchorBounds:IntRect,windowSize:IntSize,layoutDirection:LayoutDirection,
            popupContentSize:IntSize)=queuePopupOffset(anchorBounds,windowSize,popupContentSize,inset,layoutDirection==LayoutDirection.Rtl)
    }}
    Popup(position,onDismiss,properties=PopupProperties(focusable=true)){
        val shape=if(apple)RoundedCornerShape(14.dp)else RoundedCornerShape(6.dp)
        Column(Modifier.widthIn(min=180.dp,max=300.dp).width(IntrinsicSize.Max)
            .heightIn(max=300.dp).shadow(8.dp,shape).clip(shape).background(Color(0xff303033))
            .border(.5.dp,Color.White.copy(alpha=.14f),shape).verticalScroll(rememberScrollState()).padding(vertical=4.dp),
            content=content)
    }
}

@Composable internal fun QueueOption(label:String,modifier:Modifier=Modifier,enabled:Boolean=true,destructive:Boolean=false,
    onClick:()->Unit){
    Box(modifier.fillMaxWidth().heightIn(min=44.dp).clickable(enabled=enabled,role=Role.Button,onClick=onClick)
        .padding(horizontal=14.dp,vertical=5.dp),contentAlignment=Alignment.CenterStart){
        Text(label,color=(if(destructive)Color(0xffff6961)else Color.White).copy(alpha=if(enabled)1f else .38f),
            fontSize=16.sp)
    }
}

@Composable internal fun QueueRowMark(apple:Boolean){
    if(apple){PlayerVector(PlayerGlyph.More,Modifier.size(21.dp));return}
    Canvas(Modifier.size(18.dp)){
        val u=size.minDimension/24f
        for(y in listOf(6f,12f,18f))drawLine(spectrumPlayerMuted,Offset(4*u,y*u),Offset(20*u,y*u),
            1.8.dp.toPx(),StrokeCap.Square)
    }
}
@Composable internal fun QueueRemoveMark(){QueueMark(true,19.dp)}
