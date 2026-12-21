package dev.magictiles.android.library

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitVerticalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.gestures.verticalDrag
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlin.math.abs

internal val LibraryGripWidth=44.dp

@Stable internal class LibraryOrderDrag {
    var from by mutableStateOf<String?>(null)
        internal set
    var to by mutableStateOf<String?>(null)
        internal set
    internal var pointerY by mutableFloatStateOf(0f)
    internal fun clear(){from=null;to=null}
}

/** Capture only gestures starting on a visible row's grip. Keep the gesture above lazy rows so
 * edge scrolling can recycle them without cancelling. Commit exactly once, at a valid drop. */
@Composable internal fun libraryOrderGesture(
    state:LazyListState,
    eligible:Set<String>,
    drag:LibraryOrderDrag,
    inset:androidx.compose.ui.unit.Dp=0.dp,
    trailing:Boolean=false,
    onMove:(String,String)->Unit
):Modifier {
    val allowed by rememberUpdatedState(eligible)
    val commit by rememberUpdatedState(onMove)
    val direction=LocalLayoutDirection.current
    val density=LocalDensity.current
    val gutter=with(density){if(trailing)LibraryGripWidth.toPx() else 26.dp.toPx()}
    val margin=with(density){inset.toPx()}
    val options=with(density){44.dp.toPx()}
    val edge=with(density){48.dp.toPx()}
    fun itemId(key:Any)=(key as? String)?.takeIf{it.startsWith("track:")}?.removePrefix("track:")?.takeIf{it in allowed}
    fun closest(position:Float):String? = state.layoutInfo.visibleItemsInfo.asSequence()
        .filter{itemId(it.key)!=null}
        .minByOrNull{abs(it.offset+it.size*.5f-position)}
        ?.let{itemId(it.key)}
    LaunchedEffect(state,drag.from,edge){
        while(drag.from!=null){
            delay(16)
            val layout=state.layoutInfo
            val top=layout.viewportStartOffset
            val bottom=layout.viewportEndOffset-layout.afterContentPadding
            val y=drag.pointerY
            val speed=when{
                y<top+edge&&state.canScrollBackward->-(top+edge-y).coerceIn(0f,edge)
                y>bottom-edge&&state.canScrollForward->(y-bottom+edge).coerceIn(0f,edge)
                else->0f
            }
            if(speed!=0f){state.scrollBy(speed*.28f);drag.to=closest(y)}
        }
    }
    if(eligible.size<2)return Modifier
    return Modifier.pointerInput(state,drag,direction,gutter,margin,options,trailing,eligible) {
        try {
            awaitEachGesture {
                val down=awaitFirstDown(requireUnconsumed=false)
                val x=if(direction==LayoutDirection.Ltr)down.position.x else size.width-down.position.x
                val origin=if(trailing)size.width-margin-options-gutter else margin
                if(x !in origin..(origin+gutter))return@awaitEachGesture
                val id=state.layoutInfo.visibleItemsInfo.firstOrNull{
                    down.position.y>=it.offset&&down.position.y<it.offset+it.size
                }?.let{itemId(it.key)}?:return@awaitEachGesture
                val start=awaitVerticalTouchSlopOrCancellation(down.id){change,_->change.consume()}
                    ?:return@awaitEachGesture
                drag.from=id
                drag.pointerY=start.position.y
                drag.to=closest(drag.pointerY)
                val dropped=verticalDrag(start.id){change->
                    drag.pointerY=change.position.y
                    drag.to=closest(drag.pointerY)
                    change.consume()
                }
                val dest=drag.to
                drag.clear()
                if(dropped&&dest!=null&&dest!=id)commit(id,dest)
            }
        }finally{drag.clear()}
    }
}
