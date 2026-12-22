package dev.magictiles.android.settings

import android.content.SharedPreferences
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import org.json.JSONObject

internal data class WeeklyDoorway(
    val front:Boolean,
    val motion:Boolean,
    val compact:Boolean,
    val hideLaunchedAvatar:Boolean,
    val bannerBounds:Modifier,
    val onAvatarBounds:(Offset,Float)->Unit,
){
    val avatarBounds get()=Modifier.onGloballyPositioned{onAvatarBounds(it.positionInRoot(),it.size.width.toFloat())}
}

/** Same report and reveal compositor for Settings and the private Profile; only the anchors differ. */
@Composable internal fun WeeklyRecapSurface(
    profile:JSONObject?,p:SharedPreferences,reduced:Boolean,enabled:Boolean,reader:WeeklyReportReader?=null,
    handleTag:String="weekly.reveal.handle",launchAvatarInset:Dp=4.dp,launchAvatarRing:Dp?=null,
    onTravel:(Boolean,Float)->Unit={_,_->},
    content:@Composable (WeeklyDoorway)->Unit,
){
    val k=skin()
    var savedOpen by rememberSaveable(enabled){mutableStateOf(false)}
    val anim by prefBool(p,"weeklyMotion",true)
    val motion=anim&&!reduced
    var progress by remember(enabled){mutableFloatStateOf(if(savedOpen)1f else 0f)}
    var reveal by remember(enabled){mutableStateOf(WeeklyRevealState(savedOpen))}
    var appliedEpoch by remember(enabled){mutableLongStateOf(reveal.command.epoch)}
    val command=reveal.command
    val dragging=reveal.drag!=null
    fun currentFrame()=reveal.presentation(progress,appliedEpoch)
    fun update(next:WeeklyRevealState){reveal=next;savedOpen=next.command.open}
    // Compose can treat two unbound local function references as equal even
    // when disabling/re-enabling the doorway re-created their state delegates.
    val closeRecap:()->Unit={update(reveal.settle(false,currentFrame()))}
    LaunchedEffect(command,motion,dragging,k.glass,enabled){
        if(!dragging&&enabled){
            if(appliedEpoch!=command.epoch){
                command.start?.let{progress=it}
                appliedEpoch=command.epoch
            }
            val physics=WeeklyShellSpring(progress,command.open,k.glass)
            if(!motion)progress=physics.target
            else if(progress!=physics.target){
                var previous=withFrameNanos{it}
                while(progress!=physics.target){
                    val tick=withFrameNanos{it}
                    progress=physics.frame((tick-previous)/1_000_000_000.0)
                    previous=tick
                }
            }
        }
    }
    val u=if(enabled)currentFrame() else 0f
    val open=enabled&&command.open
    val travel by rememberUpdatedState(onTravel)
    SideEffect{travel(open||u>0f,u)}
    BackHandler(enabled=enabled&&reveal.ownsBack(u),onBack=closeRecap)
    val density=LocalDensity.current
    var rawBanner by remember{mutableStateOf<Rect?>(null)}
    var rootOffset by remember{mutableStateOf(Offset.Zero)}
    var avatar by remember{mutableStateOf<Pair<Offset,Float>?>(null)}
    var albumBackdrop by remember{mutableStateOf<String?>(null)}
    val reportState=rememberSaveableStateHolder()
    BoxWithConstraints(Modifier.fillMaxSize().onGloballyPositioned{rootOffset=it.positionInRoot()}){
        val banner=rawBanner?.translate(-rootOffset)?.let{b->
            with(density){Rect(b.left.toDp().value,b.top.toDp().value,b.right.toDp().value,b.bottom.toDp().value)}
        }
        val measured=(banner?.bottom?:0f).dp
        val metrics=weeklyShellGeometry(maxWidth.value,maxHeight.value,measured.value,u,k.apple)
        val fade=metrics.fade
        val chrome=weeklyAnchoredChrome(maxWidth.value,banner?.left?:0f,banner?.right?:maxWidth.value,metrics.inset,fade)
        val reportReady=u>=.999f && !dragging && open
        val front=u>0f
        val viewport=maxHeight
        LaunchedEffect(front){if(!front)albumBackdrop=null}
        val drag=Modifier.draggable(
            orientation=Orientation.Vertical,
            state=rememberDraggableState{px->update(reveal.move(with(density){px.toDp().value}))},
            onDragStarted={if(enabled)update(reveal.begin(currentFrame(),metrics.span))},
            onDragStopped={pxPerSecond->update(reveal.release(with(density){pxPerSecond.toDp().value}))},
        )
        Box(Modifier.fillMaxSize().graphicsLayer{alpha=1f-(fade*1.45f).coerceAtMost(1f)}
            .then(if(front)Modifier.clearAndSetSemantics{} else Modifier)){
            content(WeeklyDoorway(front,motion,metrics.landscape,front&&avatar!=null,
                Modifier.onGloballyPositioned{
                    rawBanner=Rect(it.positionInRoot(),Size(it.size.width.toFloat(),it.size.height.toFloat()))
                },{xy,side->avatar=if(side>0f)xy to side else null}))
        }
        if(front) {
            val shield=Modifier.matchParentSize().clickable(remember{MutableInteractionSource()},indication=null){}.clearAndSetSemantics{}
            if(reportReady)Box(shield)
            Box(Modifier.matchParentSize().background(k.base.copy(alpha=fade)).clearAndSetSemantics{})
            if(k.glass)WeeklyGlassBackdrop(albumBackdrop,fade,Modifier.matchParentSize())
            val corner=k.radius*(1f-fade)
            // Measure once at full report width/height. Only the reveal mask moves.
            Box(Modifier.offset(x=metrics.inset.dp,y=metrics.reportY.dp).width(metrics.width.dp)
                .height((viewport-64.dp).coerceAtLeast(0.dp)).drawWithContent {
                    val left=chrome.maskInset.dp.toPx().coerceAtMost(size.width*.5f)
                    val mask=Path().apply{addRoundRect(RoundRect(left,0f,size.width-left,
                        metrics.reportClip.dp.toPx().coerceAtMost(size.height),CornerRadius(corner.toPx())))}
                    clipPath(mask){this@drawWithContent.drawContent()}
                }.then(if(!reportReady)Modifier.clearAndSetSemantics{}else Modifier)){
                reportState.SaveableStateProvider("weekly.report") {
                    CompositionLocalProvider(LocalWeeklyRevealProgress provides u){
                        WeeklyPanel(p,systemMotionAllowed=!reduced,reader=reader,padding=metrics.padding.dp,
                            landscape=metrics.landscape,onBackdrop={albumBackdrop=it})
                    }
                }
            }
            Box(Modifier.offset(x=metrics.inset.dp).width(metrics.width.dp)){
                WeeklyRecapHeader(k,metrics.width.dp,metrics.padding.dp,metrics.headerFade,reportReady,drag,closeRecap)
            }
            val endX=metrics.inset+metrics.padding+18f
            val endY=32f
            avatar?.let{(origin,side)->
                val originalSize=with(density){side.toDp().value}.coerceAtLeast(1f)
                val first=origin-rootOffset
                val xCentre=with(density){first.x.toDp().value}+originalSize/2
                val yCentre=with(density){first.y.toDp().value}+originalSize/2
                val x=xCentre+(endX-xCentre)*fade-originalSize/2
                val y=yCentre+(endY-yCentre)*fade-originalSize/2
                val factor=(originalSize+(36f-originalSize)*fade)/originalSize
                val ring=launchAvatarRing?.value?:if(k.apple&&!k.glass)0f else 2f
                WeeklyProfileAvatar(profile,originalSize.dp,((ring+(1f-ring)*fade)/factor).dp,(launchAvatarInset.value*(1f-fade)/factor).dp,
                    Modifier.offset(x=x.dp,y=y.dp).graphicsLayer{scaleX=factor;scaleY=factor}
                        .clearAndSetSemantics{testTag="weekly.reveal.avatar.moving"})
            } ?: WeeklyProfileAvatar(profile,36.dp,1.dp,modifier=Modifier.absoluteOffset(x=(endX-18).dp,y=(endY-18).dp)
                .alpha(metrics.headerFade).clearAndSetSemantics{})
            if(!reportReady)Box(shield)
        }
        if(enabled&&(front||(banner!=null&&measured in 0.dp..maxHeight))){
            WeeklyHandleChrome(u,k,Modifier.absoluteOffset(x=chrome.handleX.dp,y=metrics.handleY.dp).size(width=148.dp,height=48.dp)
                .testTag(handleTag)
                .semantics{contentDescription=if(open)"Close recap handle" else "Open recap"}
                .clickable(interactionSource=remember{MutableInteractionSource()},indication=null){
                    update(reveal.settle(!reveal.command.open,currentFrame()))
                }.then(drag))
        }
    }
}
