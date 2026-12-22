package dev.magictiles.android.player

import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import dev.magictiles.android.library.AppleLibraryMark
import dev.magictiles.android.library.AppleLibrarySymbol
import dev.magictiles.android.settings.tr
import kotlin.math.roundToInt

internal class AppleCompactDockState {
    private var owner:Any?=null
    private var rule=AppleDockScrollRule()
    var compact by mutableStateOf(false); private set
    // Keep the existing mini hero while a full player flies over Library. Hidden scrolling
    // cannot resize the surface from under a pointer on the mini/full player.
    var acceptsScroll=true

    fun attach(token:Any,exactTopDp:Double?){
        owner=token;rule=AppleDockScrollRule(exactTopDp);compact=false
    }
    fun detach(token:Any){if(owner===token){owner=null;compact=false}}
    fun update(token:Any,actualTravel:Double,exactTopDp:Double?){
        if(owner===token && acceptsScroll)rule.observe(actualTravel,exactTopDp)?.let{compact=it}
    }
    fun restore(){
        // Native restoreBar reveals the dock; the scroll observer itself stays compact
        // until its up/top threshold is met or the destination changes.
        compact=false
    }
}

internal val LocalAppleCompactDock=staticCompositionLocalOf<AppleCompactDockState?>{null}

@Composable internal fun Modifier.observeAppleDockScroll(list:LazyListState,page:String,enabled:Boolean):Modifier {
    val dock=LocalAppleCompactDock.current
    if(!enabled || dock==null)return this
    val density=LocalDensity.current.density.toDouble()
    val token=remember(dock,list,page){Any()}
    fun exactTop()=if(list.firstVisibleItemIndex==0) list.firstVisibleItemScrollOffset.toDouble()/density else null
    DisposableEffect(dock,token){
        dock.attach(token,exactTop())
        onDispose{dock.detach(token)}
    }
    LaunchedEffect(dock,token){
        // Covers layout/data/accessibility jumps back to real top even without nested deltas.
        snapshotFlow{list.firstVisibleItemIndex==0&&list.firstVisibleItemScrollOffset==0}.collect{atTop->
            if(atTop)dock.update(token,0.0,0.0)
        }
    }
    val connection=remember(dock,token,density){object:NestedScrollConnection {
        override fun onPostScroll(consumed:Offset,available:Offset,source:NestedScrollSource):Offset {
            // Negative y is a forward scroll. Never accumulate unconsumed overscroll or
            // intercept scrolling, fling, reorder, parent pull or the mini-player gestures.
            if(consumed.y!=0f)dock.update(token,-consumed.y.toDouble()/density,exactTop())
            return Offset.Zero
        }
    }}
    return nestedScroll(connection)
}

/** One composed mini surface/hero in both layouts, against unchanged Library scroll clearance. */
@Composable internal fun LiquidAdaptiveMusicDock(
    compact:Boolean,hasTrack:Boolean,animate:Boolean,active:Boolean,restore:()->Unit,
    modifier:Modifier=Modifier,mini:@Composable ()->Unit,fullDock:@Composable (interactive:Boolean)->Unit
){
    val phase by animateFloatAsState(if(compact)1f else 0f,if(animate)spring(dampingRatio=.9f,stiffness=386f)else snap(),
        label="Apple compact library dock")
    val t=phase.coerceIn(0f,1f)
    val fullActive=active&&!compact&&t<=.005f
    val compactActive=active&&compact&&t>=.995f
    Layout(content={
        // Only the visually active presentation can consume taps or publish actions.
        Box(Modifier.graphicsLayer{alpha=1f-t}){if(t<1f)fullDock(fullActive)}
        Box(Modifier.graphicsLayer{alpha=t}){if(t>0f)CompactLibraryControl(compactActive,restore)}
        Box{mini()}
    },modifier=modifier.fillMaxWidth().padding(start=14.dp,end=14.dp,bottom=6.dp)){children,constraints->
        val width=constraints.maxWidth
        val control=56.dp.roundToPx().coerceAtMost(width)
        val gap=8.dp.roundToPx()
        val miniShift=if(hasTrack)((control+gap)*t).roundToInt().coerceAtMost((width-1).coerceAtLeast(0)) else 0
        val full=children[0].measure(Constraints(minWidth=width,maxWidth=width,maxHeight=constraints.maxHeight))
        val chip=children[1].measure(Constraints.fixed(control,control))
        val cardWidth=(width-miniShift).coerceAtLeast(0)
        val card=children[2].measure(Constraints(minWidth=cardWidth,maxWidth=cardWidth,maxHeight=constraints.maxHeight))
        val fullHeight=full.height+if(hasTrack)card.height+gap else 0
        val compactHeight=maxOf(control,if(hasTrack)card.height else 0)
        val height=(fullHeight*(1f-t)+compactHeight*t).roundToInt().coerceIn(constraints.minHeight,constraints.maxHeight)
        layout(width,height){
            full.placeRelative(0,height-full.height)
            chip.placeRelative(if(hasTrack)0 else (width-control)/2,height-control)
            if(hasTrack)card.placeRelative(miniShift,height-card.height-((full.height+gap)*(1f-t)).roundToInt())
        }
    }
}

@Composable private fun CompactLibraryControl(active:Boolean,restore:()->Unit){
    val shape=Modifier.size(56.dp).clip(CircleShape).appleGlass()
    val label=tr("Music library")
    if(active)PlayerTap(label,shape.testTag("apple-compact-library"),click=restore){
        AppleLibraryMark(AppleLibrarySymbol.Playlists,appleTint,Modifier.size(25.dp))
    }else Box(shape,contentAlignment=Alignment.Center){
        AppleLibraryMark(AppleLibrarySymbol.Playlists,appleTint,Modifier.size(25.dp))
    }
}
