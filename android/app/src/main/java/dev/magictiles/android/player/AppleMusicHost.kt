package dev.magictiles.android.player

import android.os.Build
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import androidx.compose.ui.text.font.FontWeight
import dev.magictiles.android.library.AppleLibraryMark
import dev.magictiles.android.library.AppleLibrarySymbol
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.launch
import kotlin.math.*

internal val LocalMusicAccent=staticCompositionLocalOf<Color?>{null}
private data class GlassBackdrop(val layer:GraphicsLayer,val origin:Offset)
private val LocalMusicGlass=staticCompositionLocalOf<GlassBackdrop?>{null}

/** Keep Classic's material within the Library's app-owned drawing pass, not the system insets. */
internal fun classicLibraryUnderlaps(appearance:Appearance,hasTrack:Boolean):Boolean =
    appearance==Appearance.IOS18&&hasTrack&&Build.VERSION.SDK_INT>=31

internal fun ContentDrawScope.recordClassicLibraryUnderlay(layer:GraphicsLayer,dimensions:IntSize){
    // DrawScope's overload retargets this ContentDrawScope to the layer canvas.
    // GraphicsLayer.record(density, direction, size) alone doesn't move drawContent().
    layer.record(size=dimensions){this@recordClassicLibraryUnderlay.drawContent()}
}

@Composable internal fun Modifier.appleClassicLibraryMaterial():Modifier {
    val backdrop=LocalMusicGlass.current
    val neutral=MaterialTheme.colorScheme.surface
    var topLeft by remember{mutableStateOf(Offset.Zero)}
    return onGloballyPositioned{topLeft=it.positionInRoot()}.drawWithContent {
        drawRect(neutral)
        if(backdrop!=null)clipRect {
            val offset=backdrop.origin-topLeft
            translate(offset.x,offset.y){drawLayer(backdrop.layer)}
            // Damp the actual scrolled album/list, never a global cover colour.
            drawRect(neutral.copy(alpha=.78f))
        }
        drawContent()
        drawRect(Color.White.copy(alpha=.14f),size=Size(size.width,1f))
    }
}

/** A topmost hit target for bare dock areas; actual child controls still own every gesture. */
internal fun Modifier.classicLibraryDockBarrier():Modifier=pointerInput(Unit){
    awaitPointerEventScope { while(true)awaitPointerEvent(PointerEventPass.Final) }
}

/** Draw the actual library/settings pixels behind each capsule on Android 12+, never a black dock backing. */
@Composable internal fun Modifier.appleGlass():Modifier{
    val backdrop=LocalMusicGlass.current
    var topLeft by remember{mutableStateOf(Offset.Zero)}
    return onGloballyPositioned{topLeft=it.positionInRoot()}.drawWithContent {
        val corner=size.height*.5f
        val path=Path().apply{addRoundRect(RoundRect(Rect(Offset.Zero,size),CornerRadius(corner)))}
        clipPath(path){
            if(backdrop!=null){
                val offset=backdrop.origin-topLeft
                translate(offset.x,offset.y){drawLayer(backdrop.layer)}
                drawRect(Color.Black.copy(alpha=.48f))
            }else{
                drawRect(Color(0xff242424).copy(alpha=.76f))
            }
            drawRect(Brush.verticalGradient(listOf(Color.White.copy(alpha=.08f),Color.White.copy(alpha=.045f))))
            this@drawWithContent.drawContent()
        }
        drawPath(path,Color.White.copy(alpha=.13f),style=androidx.compose.ui.graphics.drawscope.Stroke(.75.dp.toPx()))
    }
}

/**
 * Apple music tabs own a persistent sheet/hero around the library or Settings.
 * The shell supplies background screens, and no library, settings, or media session is duplicated.
 */
@Composable fun AppleMusicHost(
    playback:PlaybackController,appearance:Appearance,tab:Int,recapOpen:Boolean,onTab:(Int)->Unit,
    onGame:()->Unit,onSources:()->Unit,recapTravel:Float=0f,content:@Composable (visibleTab:Int,dockInset:Dp)->Unit
){
    val motion=playerMotionAllowed()
    val liquid=appearance==Appearance.IOS26
    var origin by rememberSaveable{mutableIntStateOf(if(tab==2)2 else 0)}
    val expanded=tab==1 && playback.track!=null
    if(tab!=1 && origin!=tab)SideEffect{origin=if(tab==2)2 else 0}
    val stage=remember{Animatable(if(expanded)1f else 0f)}
    val scope=rememberCoroutineScope()
    var interactive by remember{mutableStateOf<Float?>(null)}
    val openValue by rememberUpdatedState(expanded)
    val menu=remember{AppleTrackMenu()}
    val recap=if(tab==2 && !expanded)max(recapTravel.coerceIn(0f,1f),if(recapOpen&&!motion)1f else 0f)else 0f
    val dockActive=!expanded && recap<.01f
    LaunchedEffect(dockActive){if(!dockActive)menu.close()}
    val p=(interactive ?: stage.value).coerceIn(0f,1f)
    LaunchedEffect(expanded,motion){
        if(!motion)stage.snapTo(if(expanded)1f else 0f)
        else stage.animateTo(if(expanded)1f else 0f,spring(dampingRatio=.92f,stiffness=239f))
    }
    var host by remember{mutableStateOf(Rect.Zero)}
    var mini by remember{mutableStateOf(Rect.Zero)}
    var miniArt by remember{mutableStateOf(Rect.Zero)}
    var largeArt by remember{mutableStateOf(Rect.Zero)}
    var palette by remember{mutableStateOf(Color(.30f,.30f,.30f))}
    val busy=expanded || p>0.0001f || interactive!=null
    val flying=motion && p in .0001f.. .9999f && miniArt.width>0 && largeArt.width>0 && host.width>0
    val last=if(tab==2)2 else if(tab==0)0 else origin
    val adaptiveDock=remember{AppleCompactDockState()}
    val compact=liquid&&last==0&&adaptiveDock.compact
    SideEffect{adaptiveDock.acceptsScroll=liquid&&tab==0&&!busy}
    val foreground=rememberGraphicsLayer()
    val blur=rememberGraphicsLayer()
    val density=LocalDensity.current
    val classicMaterial=!liquid&&last==0&&playback.track!=null
    val classicUnderlap=classicMaterial&&classicLibraryUnderlaps(appearance,true)
    val nativeBlur=Build.VERSION.SDK_INT>=31&&(liquid||classicUnderlap)
    val backdropEffect=remember(nativeBlur,density,liquid){
        if(nativeBlur){
            val radius=with(density){(if(liquid)12 else 52).dp.toPx()}
            BlurEffect(radius,radius,TileMode.Clamp)
        }else null
    }
    SideEffect{blur.renderEffect=backdropEffect}
    fun settle(){
        val at=interactive ?: return
        scope.launch {
            stage.snapTo(at)
            interactive=null
            stage.animateTo(if(openValue)1f else 0f,spring(dampingRatio=.92f,stiffness=239f))
        }
    }
    fun choose(next:Int) {
        if(next==1 && playback.track==null)onTab(0)else onTab(next)
    }
    fun travel(amount:Float?,closing:Boolean){
        if(!motion)return
        if(amount==null)settle() else {
            val range=(mini.center.y-host.top).takeIf{it>0f} ?: host.height.coerceAtLeast(1f)
            interactive=(if(closing)1f-amount/range else amount/range).coerceIn(0f,1f)
        }
    }
    val dockHeight=(if(liquid)72 else 52).dp+(if(playback.track==null)0 else 64).dp
    // Only shade the underlap plus a blur margin; don't run the broad Classic effect over the whole scene.
    val backdropTop=if(classicUnderlap)(host.height-with(density){(dockHeight+156.dp).toPx()}).roundToInt().coerceAtLeast(0) else 0
    Box(Modifier.fillMaxSize().background(Color.Black).onGloballyPositioned{host=it.boundsInRoot()}){
        Box(Modifier.fillMaxSize().then(if(nativeBlur&&p<.26f)Modifier.drawWithContent {
            val underlay=this
            val dimensions=IntSize(size.width.roundToInt(),size.height.roundToInt())
            if(classicUnderlap)recordClassicLibraryUnderlay(foreground,dimensions)
            else foreground.record(this,layoutDirection,dimensions){underlay.drawContent()}
            drawLayer(foreground)
            val band=IntSize(dimensions.width,(dimensions.height-backdropTop).coerceAtLeast(1))
            blur.record(this,layoutDirection,band){translate(top=-backdropTop.toFloat()){drawLayer(foreground)}}
        }else Modifier)){
            // The held Library keeps its scroll owner across the mini→player hero.
            CompositionLocalProvider(LocalAppleCompactDock provides if(liquid&&last==0)adaptiveDock else null){
                content(last,dockHeight)
            }
        }
        if(recap<.999f || busy) {
            CompositionLocalProvider(LocalMusicGlass provides if(nativeBlur&&p<.26f)
                GlassBackdrop(blur,host.topLeft+Offset(0f,backdropTop.toFloat())) else null){
                val dockSurface=Modifier.align(Alignment.BottomCenter).fillMaxWidth().graphicsLayer{
                    alpha=(1-p/.26f).coerceIn(0f,1f)*(1-recap)
                    translationY=66.dp.toPx()*recap
                }.then(if(expanded||recap>.01f)Modifier.semantics{invisibleToUser()}else Modifier)
                val miniCard:@Composable (liquidInset:Boolean)->Unit={liquidInset->
                    NativeMiniPlayer(playback,appearance,{if(dockActive)choose(1)},showArtwork=!flying,
                        onArtworkFrame={miniArt=it},onCardFrame={mini=it},
                        onLift={if(dockActive)travel(it,false)},onMore={if(dockActive)playback.track?.let(menu::open)},
                        contextMenu={menu.Anchor(playback,{choose(0)},{choose(2)})},classicLibraryMaterial=classicMaterial,
                        liquidHorizontalInset=liquidInset,compactBadge=compact)
                }
                if(liquid){
                    LiquidAdaptiveMusicDock(compact,playback.track!=null,motion,dockActive,
                        restore=adaptiveDock::restore,modifier=dockSurface,mini={miniCard(false)}){interactive->
                        AppleMusicDock(true,last,choose={if(dockActive)choose(it)},onGame={if(dockActive)onGame()},
                            classicLibraryMaterial=false,liquidHorizontalInset=false,interactive=interactive)
                    }
                }else Column(dockSurface.then(if(classicUnderlap&&dockActive)Modifier.classicLibraryDockBarrier() else Modifier)){
                    miniCard(true)
                    AppleMusicDock(false,last,choose={if(dockActive)choose(it)},onGame={if(dockActive)onGame()},classicLibraryMaterial=classicMaterial)
                }
            }
        }
        if(busy && playback.track!=null){
            val start=if(mini.height>0f&&host.width>0f)mini.translate(-host.topLeft)else Rect(0f,host.height,host.width,host.height)
            val band=if(liquid)start.top*(1-p)else host.height*(1-p)
            Box(Modifier.fillMaxSize().drawWithContent{
                val bleed=p*p*p*p
                val radius=(if(liquid)min(32.dp.toPx(),start.height/2f)else 0f)*(1-bleed)
                val frame=if(liquid)Rect(start.left*(1-p),start.top*(1-p),
                    start.right*(1-p)+size.width*p,start.bottom*(1-p)+size.height*p)else Rect(Offset.Zero,size)
                val shape=Path().apply{addRoundRect(RoundRect(frame,CornerRadius(radius)))}
                clipPath(shape){this@drawWithContent.drawContent()}
            }){
                Box(Modifier.fillMaxSize().graphicsLayer{
                    alpha=(p/.15f).coerceIn(0f,1f)
                    if(!liquid)translationY=band
                }){AppleMusicBackdrop(palette,expanded&&playback.playing,Modifier.matchParentSize())}
                Box(Modifier.fillMaxSize().graphicsLayer{
                    translationY=band
                    alpha=((p-.76f)/.23f).coerceIn(0f,1f)
                }.then(if(!expanded)Modifier.semantics{invisibleToUser()}else Modifier)){
                    PlayerScreen(playback,onSources=onSources,onClose={choose(origin)},onLibrary={choose(0)},onSettings={choose(2)},
                        drawAppleBackdrop=false,drawAppleArtwork=!flying,onAppleArtworkFrame={largeArt=it},
                        onAppleBackdropTint={palette=it},onAppleDismissTravel={travel(it,true)})
                }
            }
            if(flying){
                val track=playback.track
                val src=miniArt.translate(-host.topLeft);val dst=largeArt.translate(-host.topLeft)
                val coverSize=src.width+(dst.width-src.width)*p
                val targetX=src.center.x+(dst.center.x-src.center.x)*p
                // The slot measurement is visually translated alongside the sheet. Remove the
                // current translation before interpolating from the mini anchor.
                val endY=dst.center.y-band
                val targetY=src.center.y+(endY-src.center.y)*p
                Cover(track,Modifier.offset{IntOffset((targetX-coverSize/2).roundToInt(),(targetY-coverSize/2).roundToInt())}
                    .size(with(density){coverSize.toDp()}).shadow(17.dp,RoundedCornerShape((7+5*p).dp))
                    .clip(RoundedCornerShape((7+5*p).dp)))
            }
        }
    }
}

@Composable private fun AppleMusicDock(
    liquid:Boolean,selected:Int,choose:(Int)->Unit,onGame:()->Unit,classicLibraryMaterial:Boolean,
    liquidHorizontalInset:Boolean=true,interactive:Boolean=true
){
    val chooseRef by rememberUpdatedState(choose)
    val current by rememberUpdatedState(selected)
    val game by rememberUpdatedState(onGame)
    var finger by remember{mutableStateOf<Float?>(null)}
    var hold by remember{mutableStateOf(false)}
    val fill=animateFloatAsState(if(hold)1f else 0f,tween(if(hold)650 else 180,easing=LinearEasing),label="mode hold")
    val selection=animateFloatAsState(finger ?: selected.toFloat(),if(finger==null)spring(.87f,390f)else snap(),label="dock lens")
    val scope=rememberCoroutineScope()
    val rowMaterial=when {
        liquid->(if(liquidHorizontalInset)Modifier.padding(horizontal=14.dp)else Modifier).appleGlass()
        classicLibraryMaterial->Modifier.appleClassicLibraryMaterial()
        else->Modifier.background(Color(0xff242424))
    }
    Box(Modifier.fillMaxWidth().then(rowMaterial).then(if(interactive)Modifier.testTag("apple-dock")else Modifier)){
        if(!liquid&&!classicLibraryMaterial)HorizontalDivider(Modifier.align(Alignment.TopCenter),thickness=.5.dp,color=Color.White.copy(alpha=.16f))
        BoxWithConstraints(Modifier.fillMaxWidth().padding(4.dp).height(if(liquid)50.dp else 44.dp)
            .then(if(interactive)Modifier.pointerInput(liquid){
            awaitEachGesture {
                val point=awaitFirstDown(requireUnconsumed=false)
                val w=size.width/3f;if(w<=0)return@awaitEachGesture
                val initial=(point.position.x/w).toInt().coerceIn(0,2)
                var dragged=false;var committed=false;val start=point.position
                val task=if(initial==1){
                    hold=true
                    scope.launch{
                        kotlinx.coroutines.delay(650)
                        if(!dragged){committed=true;game()}
                    }
                }else null
                try{
                    while(true){
                        val evt=awaitPointerEvent()
                        val event=evt.changes.firstOrNull{it.id==point.id} ?: break
                        val d=event.position-start
                        if(hypot(d.x,d.y)>24.dp.toPx())task?.cancel()
                        if(liquid && initial==current && abs(d.x)>=14.dp.toPx() && abs(d.x)>abs(d.y)*1.25){
                            dragged=true;task?.cancel();hold=false
                            finger=(initial+d.x/w).coerceIn(0f,2f)
                        }
                        if(!event.pressed){
                            if(dragged)chooseRef((finger ?: current.toFloat()).roundToInt().coerceIn(0,2))
                            else if(!committed&&hypot(d.x,d.y)<=24.dp.toPx())chooseRef(initial)
                            event.consume();break
                        }
                        event.consume()
                    }
                }finally{task?.cancel();finger=null;hold=false}
            }
        }else Modifier)){
            if(liquid){
                val cell=maxWidth/3
                Box(Modifier.offset(x=cell*selection.value+2.5.dp,y=1.dp).width((cell-5.dp).coerceAtLeast(1.dp))
                    .height(48.dp).clip(CircleShape).background(Color.White.copy(alpha=if(finger==null).13f else .20f)))
            }
            if(fill.value>0){
                val cell=maxWidth/3
                Box(Modifier.offset(x=cell+2.5.dp,y=1.dp).width((cell-5.dp).coerceAtLeast(1.dp)*fill.value)
                    .fillMaxHeight(.96f).clip(CircleShape).background(if(liquid)Color.White.copy(alpha=.18f)else appleTint.copy(alpha=.20f)))
            }
            val display=(finger?.roundToInt() ?: selected).coerceIn(0,2)
            Row(Modifier.matchParentSize()){
                listOf("Music library","Player","Settings").forEachIndexed{i,key->
                    val label=tr(key)
                    val gameLabel=tr("Return to game")
                    val color=if(i==display)appleTint else Color.White.copy(alpha=.75f)
                    Column(Modifier.weight(1f).fillMaxHeight().then(if(interactive)Modifier.semantics{
                        role=Role.Tab;contentDescription=label;this.selected=i==selected
                        onClick{choose(i);true}
                        if(i==1)customActions=listOf(CustomAccessibilityAction(gameLabel){onGame();true})
                    }else Modifier.clearAndSetSemantics{invisibleToUser()}),verticalArrangement=Arrangement.Center,horizontalAlignment=Alignment.CenterHorizontally){
                        when(i){
                            0->if(liquid)PlayerVector(PlayerGlyph.Library,Modifier.size(23.dp),color,filled=true)
                                else Box(Modifier.size(23.dp),contentAlignment=Alignment.Center){
                                    AppleLibraryMark(AppleLibrarySymbol.DockLibrary,color,Modifier.requiredSize(26.dp))
                                }
                            1->PlayerVector(PlayerGlyph.Play,Modifier.size(22.dp),color)
                            else->Icon(Icons.Default.Settings,null,Modifier.size(22.dp),tint=color)
                        }
                        Spacer(Modifier.height(3.dp))
                        Text(label,color=color,fontSize=11.sp,fontWeight=FontWeight.Medium,maxLines=1)
                    }
                }
            }
        }
    }
}
