package dev.magictiles.android

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.model.Appearance
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Keeps Game mounted and Music mounted after first use. Neither mode is navigation content swapped
 * by an alpha crossfade. The retained inactive child has no touch, accessibility or Back ownership.
 */
@Composable
internal fun SpectrumModeHost(
    music:Boolean,gameTab:Int,musicTab:Int,accent:Color,appearance:Appearance,vinyl:Boolean,
    showGameDock:Boolean,canSwitch:Boolean,weeklyTravel:Float,reduced:Boolean,
    onMode:(Boolean)->Unit,onGameTab:(Int)->Unit,onMusicTab:(Int)->Unit,
    game:@Composable (openMusic:()->Unit)->Unit,
    player:@Composable (closeMusic:()->Unit)->Unit
) {
    val spec=SpectrumShellMotion
    val progress=remember{Animatable(if(music)1f else 0f)}
    val scope=rememberCoroutineScope()
    var mounted by remember{mutableStateOf(music)}
    var transitioning by remember{mutableStateOf(false)}
    var motion by remember{mutableStateOf<Job?>(null)}
    var requested by remember{mutableStateOf<Boolean?>(null)}
    val latestMusic by rememberUpdatedState(music)
    val latestOnMode by rememberUpdatedState(onMode)
    val latestGameTab by rememberUpdatedState(onGameTab)
    val latestMusicTab by rememberUpdatedState(onMusicTab)

    suspend fun settle(target:Boolean) {
        mounted=mounted||target
        progress.snapTo(if(target)1f else 0f)
        transitioning=false
        requested=null
    }
    fun switch(to:Boolean) {
        if(!canSwitch||transitioning||to==music)return
        if(to)latestMusicTab(1)else latestGameTab(1)
        motion?.cancel()
        mounted=mounted||to
        transitioning=!reduced
        requested=to
        latestOnMode(to)
        if(!reduced)motion=scope.launch {
            // The new composition first enters the offscreen viewport. Vector labels
            // and the persistent dock react to target mode immediately.
            withFrameNanos{}
            progress.animateTo(if(to)1f else 0f,tween(spec.travelMs,easing=spec.hostEase))
            if(latestMusic==to){transitioning=false;requested=null}else settle(latestMusic)
            motion=null
        }
    }
    LaunchedEffect(music,reduced){
        // An external player notification or Android Back can change target mid-flight.
        if(!transitioning||reduced||requested!=music){motion?.cancel();motion=null;settle(music)}
    }
    val host=LocalLifecycleOwner.current
    DisposableEffect(host){
        val watcher=LifecycleEventObserver{_,event->
            if(event==Lifecycle.Event.ON_PAUSE||event==Lifecycle.Event.ON_STOP){
                motion?.cancel();motion=null
                scope.launch{settle(latestMusic)}
            }
        }
        host.lifecycle.addObserver(watcher)
        onDispose{host.lifecycle.removeObserver(watcher);motion?.cancel()}
    }

    val apple=appearance!=Appearance.Spectrum
    val background=if(music||transitioning){
        if(apple)Color.Black else if(vinyl)Color(0xff141519)else ShellBase
    } else ShellBase
    val travel=if(music)weeklyTravel.coerceIn(0f,1f)else 0f
    Column(Modifier.fillMaxSize().background(background)){
        val unclipped=music&&apple&&!transitioning
        Box(Modifier.weight(1f).fillMaxWidth().then(if(unclipped)Modifier else Modifier.clipToBounds())){
            val gameActive=!music&&!transitioning
            Box(Modifier.fillMaxSize().graphicsLayer{
                val p=if(reduced){if(music)1f else 0f}else progress.value
                translationY=-size.height*spec.gameLift*p
                alpha=if(!music||transitioning)1f else 0f
            }.then(if(gameActive)Modifier else Modifier.clearAndSetSemantics{})){
                RetainedScene(gameActive){game{switch(true)}}
                if(!gameActive)InputShield(Modifier.matchParentSize())
            }
            if(mounted||music){
                val playerActive=music&&!transitioning
                Box(Modifier.fillMaxSize().graphicsLayer{
                    val p=if(reduced){if(music)1f else 0f}else progress.value
                    translationY=size.height*(1f-p)
                    alpha=if(music||transitioning)1f else 0f
                }.background(ShellBase).then(if(playerActive)Modifier else Modifier.clearAndSetSemantics{})){
                    RetainedScene(playerActive){player{switch(false)}}
                    if(!playerActive)InputShield(Modifier.matchParentSize())
                }
            }
        }
        if((showGameDock||music||transitioning)&&!(music&&apple)){
            var chrome=Modifier.dockNegativeBottom(travel).graphicsLayer{alpha=1f-travel}
            if(travel>0f) chrome=chrome.clearAndSetSemantics{}
            SpectrumModeDock(music,if(music)musicTab else gameTab,accent,canSwitch&&!transitioning&&travel==0f,reduced,
                select={if(canSwitch&&!transitioning&&travel==0f){if(music)onMusicTab(it)else onGameTab(it)}},
                switchMode={switch(!music)},modifier=chrome)
        }
    }
}
private fun Modifier.dockNegativeBottom(travel:Float):Modifier=layout{measurable,constraints->
    val base=measurable.measure(constraints.copy(minHeight=0))
    val height=(base.height-(66.dp.toPx()*travel).toInt()).coerceIn(constraints.minHeight,constraints.maxHeight)
    layout(base.width,height){base.placeRelative(0,0)}
}
@Composable private fun InputShield(modifier:Modifier) {
    Box(modifier.pointerInput(Unit){awaitPointerEventScope{while(true){awaitPointerEvent().changes.forEach{it.consume()}}}})
}

private class SceneOwner:LifecycleOwner {
    private val registry=LifecycleRegistry(this).also{it.currentState=Lifecycle.State.CREATED}
    override val lifecycle:Lifecycle get()=registry
    fun update(state:Lifecycle.State){registry.currentState=state}
}
@Composable private fun RetainedScene(active:Boolean,content:@Composable ()->Unit){
    val parent=LocalLifecycleOwner.current
    val scene=remember(parent){SceneOwner()}
    val current by rememberUpdatedState(active)
    fun sync(){
        val state=parent.lifecycle.currentState
        scene.update(if(state==Lifecycle.State.DESTROYED)state
            else if(current&&state.isAtLeast(Lifecycle.State.CREATED))state else Lifecycle.State.CREATED)
    }
    DisposableEffect(parent,scene){
        val observer=LifecycleEventObserver{_,_->sync()}
        parent.lifecycle.addObserver(observer)
        onDispose{parent.lifecycle.removeObserver(observer);scene.update(Lifecycle.State.DESTROYED)}
    }
    SideEffect{sync()}
    CompositionLocalProvider(LocalLifecycleOwner provides scene,content=content)
}
