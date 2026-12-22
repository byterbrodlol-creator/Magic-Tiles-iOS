package dev.magictiles.android.player

import androidx.compose.foundation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.model.Track
import dev.magictiles.android.model.isEphemeralTrackId
import dev.magictiles.android.settings.tr
import kotlin.math.roundToInt

@Composable internal fun QueuePane(ctl:PlaybackController,library:List<Track>,favorites:Set<String>,apple:Boolean=false,
    accent:Color=Color.White,vinyl:Boolean=false,onClose:()->Unit={}){
    var add by rememberSaveable{mutableStateOf(false)}
    val tail=remember(ctl.queue,ctl.index){ctl.queue.drop((ctl.index+1).coerceAtLeast(0))}
    val rowKeys=remember(tail){queueRowKeys(tail.map{it.id})}
    var motionMs by remember{mutableIntStateOf(180)}
    val current=ctl.track
    val reduced=!playerMotionAllowed()
    var editFade by remember{mutableStateOf<Track?>(null)}
    val surface=if(vinyl)vinylPlayerSurface else Color(0xff242621)
    Column(Modifier.fillMaxSize().then(if(apple)Modifier else Modifier.background(surface).drawWithContent{
        drawContent();drawRect(accent,size=androidx.compose.ui.geometry.Size(size.width,2.dp.toPx()))
    }.padding(start=16.dp,end=16.dp,bottom=12.dp)),verticalArrangement=Arrangement.spacedBy(if(apple)0.dp else 8.dp)){
        if(apple){
            AppleQueueHeader(ctl.shuffle,ctl.repeatMode,canCycleQueue(current?.id),reduced,
                {ctl.cycleShuffle(library,favorites)},ctl::cycleRepeat,{add=true})
        }else{
            val fade=current!=null&&rememberLocalAnalysisAvailable(current,true)
            SpectrumQueueHeader(vinyl,accent,tail.size,current,ctl.playing,
                progress={if(ctl.durationMs<=0)0f else ctl.positionMs.toFloat()/ctl.durationMs},
                pick=current?.id in ctl.picks,fadeAvailable=fade&&ctl.durationMs>=100,
                onFade={editFade=current},onClose=onClose,onToggle=ctl::toggle,onNext=ctl::next,onShuffle={motionMs=320;ctl.randomizeUpcoming()})
        }
        Box(Modifier.fillMaxWidth().weight(1f),contentAlignment=if(apple)Alignment.Center else Alignment.TopStart){
            if(tail.isEmpty())Text(tr(if(apple)"No results" else "Offline empty queue"),color=spectrumPlayerMuted,
                fontSize=15.sp,modifier=Modifier.padding(vertical=12.dp))
            else LazyColumn(Modifier.fillMaxSize()){
                itemsIndexed(tail,key={i,_->rowKeys[i]}){index,t->
                    val at=ctl.index+1+index
                    Box(if(reduced)Modifier else Modifier.animateItem(fadeInSpec=null,placementSpec=tween(motionMs,
                        easing=if(motionMs==320)CubicBezierEasing(.42f,0f,.58f,1f) else LinearOutSlowInEasing),fadeOutSpec=null)){
                        QueueTrackRow(t,ctl,at,index,tail.size,apple,onReorder={motionMs=180}){editFade=t}
                    }
                }
            }
        }
        if(!apple)SpectrumQueueAdd{add=true}
    }
    editFade?.let{pick->FadeEditor(pick,if(ctl.track?.id==pick.id)ctl.durationMs else pick.durationMs){editFade=null}}
    if(add) QueueAddDialog(ctl,library){add=false}
}

@OptIn(ExperimentalFoundationApi::class,ExperimentalMaterial3Api::class)
@Composable private fun QueueTrackRow(t:Track,ctl:PlaybackController,at:Int,index:Int,count:Int,apple:Boolean,onReorder:()->Unit,onFade:()->Unit){
    var edit by remember(t.id){mutableStateOf(false)}
    val fade=rememberLocalAnalysisAvailable(t,edit)&&t.durationMs>=100
    val temporary=t.id.isEphemeralTrackId()
    val more=tr("More")
    val select:()->Unit={val real=ctl.queue.indexOfFirst{it.id==t.id};if(real>ctl.index)ctl.select(real)}
    val remove:()->Unit={val real=ctl.queue.indexOfFirst{it.id==t.id};if(real>ctl.index)ctl.remove(real)}
    val content:@Composable ()->Unit={
        Row(Modifier.fillMaxWidth().heightIn(min=if(apple)56.dp else 68.dp),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(if(apple)6.dp else 4.dp)){
            if(!apple)Text((index+1).toString(),Modifier.width(22.dp),color=spectrumPlayerMuted,fontSize=10.sp,fontFamily=androidx.compose.ui.text.font.FontFamily.Monospace)
            Row(Modifier.weight(1f).combinedClickable(role=Role.Button,onClick=select,
                onLongClick={edit=true},onLongClickLabel=more).heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically){
                Cover(t,Modifier.padding(if(apple)0.dp else 3.dp).size(if(apple)42.dp else 43.dp).clip(if(apple)RoundedCornerShape(7.dp)else RectangleShape))
                Column(Modifier.weight(1f).padding(horizontal=6.dp)){
                    Text(t.title,color=Color.White,fontSize=if(apple)16.sp else 13.sp,fontWeight=if(apple)FontWeight.Normal else FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                    Text(t.artist,color=spectrumPlayerMuted,fontSize=if(apple)12.sp else 11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
                if(t.id in ctl.picks)WavePickMark()
            }
            Box{
                val pitch=if(apple)56.dp else 68.dp
                PlayerTap(more,Modifier.size(44.dp).testTag("queue-row-actions-${t.id}").pointerInput(t.id,at,count) {
                    var dy=0f
                    detectVerticalDragGestures(onDragStart={dy=0f},onDragEnd={
                        val step=(dy/pitch.toPx()).roundToInt()
                        if(step!=0&&ctl.queue.getOrNull(at)?.id==t.id&&at>ctl.index){
                            onReorder();ctl.move(at,(at+step).coerceIn(ctl.index+1,ctl.queue.lastIndex))
                        }
                    }){change,delta->dy+=delta;change.consume()}
                },click={edit=true}){QueueRowMark(apple)}
                if(edit)QueueOptions(apple,{edit=false}){
                    if(fade)QueueOption(tr("Smart Crossfade")){edit=false;onFade()}
                    if(!temporary)QueueOption(tr("Offline play next"),Modifier.testTag("queue-play-next")){edit=false;ctl.enqueue(t,true)}
                    if(!apple){
                        QueueOption("↑",enabled=index>0){if(ctl.queue.getOrNull(at)?.id==t.id){onReorder();ctl.move(at,at-1)};edit=false}
                        QueueOption("↓",enabled=index<count-1){if(ctl.queue.getOrNull(at)?.id==t.id){onReorder();ctl.move(at,at+1)};edit=false}
                    }
                    QueueOption(tr("Remove"),destructive=true){edit=false;remove()}
                }
            }
            if(!apple)PlayerTap(tr("Remove"),Modifier.size(44.dp),click=remove){QueueRemoveMark()}
        }
    }
    if(apple){
        val currentRemove by rememberUpdatedState(remove)
        val swipe=rememberSwipeToDismissBoxState(confirmValueChange={value->
            if(value==SwipeToDismissBoxValue.EndToStart)currentRemove()
            // Queue identity drives removal; never keep a recycled row dismissed.
            false
        })
        SwipeToDismissBox(state=swipe,enableDismissFromStartToEnd=false,backgroundContent={
            if(swipe.targetValue==SwipeToDismissBoxValue.EndToStart)Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.error),
                contentAlignment=Alignment.CenterEnd){Text(tr("Remove"),Modifier.padding(end=16.dp),color=MaterialTheme.colorScheme.onError)}
        }){content()}
    }else content()
}
