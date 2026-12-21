package dev.magictiles.android.game

import android.net.Uri
import android.media.MediaPlayer
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.*
import dev.magictiles.android.model.Track
import dev.magictiles.android.player.LocalWaveform
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.*
import kotlin.math.*
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

@Composable internal fun VionScreen(tracks:List<Track>, onClose:()->Unit, onPlay:(Track,List<Tile>)->Unit) {
    val context=LocalContext.current;val scope=rememberCoroutineScope()
    var chosen by rememberSaveable{mutableStateOf<String?>(null)}
    val track=tracks.firstOrNull{it.id==chosen}
    var inspected by remember{mutableStateOf<VionImport?>(null)}
    var status by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    val open=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null)scope.launch{busy=true;try{inspected=VionDocuments.inspect(context,uri)}catch(e:Exception){status=e.localizedMessage?:"Invalid Vion file"}finally{busy=false}}
    }
    DisposableEffect(inspected){val p=inspected;onDispose{p?.clean()}}
    BackHandler { if(inspected!=null)inspected=null else if(chosen!=null)chosen=null else onClose() }
    if(track!=null){Studio(track,{chosen=null},onPlay);return}
    Column(Modifier.fillMaxSize().padding(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){Text("VION STUDIO",Modifier.weight(1f),fontSize=24.sp,fontWeight=FontWeight.Black);TextButton(onClose){Text(tr("Close"))}}
        OutlinedButton({open.launch(arrayOf("*/*"))},enabled=!busy,modifier=Modifier.fillMaxWidth()){Text(tr("Import Vion file"))}
        if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
        if(status.isNotBlank())Text(status,color=MaterialTheme.colorScheme.primary)
        Text(tr("Select a song"),fontWeight=FontWeight.Bold)
        if(tracks.isEmpty())Text(tr("Import an audio file to begin."))
        LazyColumn { items(tracks,key={it.id}){t->ListItem(headlineContent={Text(t.title)},supportingContent={Text(t.artist)},modifier=Modifier.clickable{chosen=t.id})} }
    }
    inspected?.let{p->
        val title=p.header.getString("title");val signer=p.signer
        val trust=remember{context.getSharedPreferences("vion.trust",0)};var pinned by remember(signer){mutableStateOf(signer!=null && trust.contains(signer))}
        var confirm by remember(signer){mutableStateOf("")}
        AlertDialog(onDismissRequest={if(!busy)inspected=null},title={Text(title)},text={
            Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(6.dp)){
                Text(p.maps.joinToString { it.mode.title+" · "+it.notes.size })
                Text(if(signer==null)tr("Unsigned legacy file") else if(pinned)tr("Trusted signer") else tr("Signed · unknown author"))
                if(signer!=null){
                    Text(signer,fontSize=11.sp)
                    if(!pinned){
                        OutlinedTextField(confirm,{confirm=it},label={Text(tr("Independently confirmed fingerprint"))},singleLine=true)
                        TextButton(onClick={if(confirm.trim().equals(signer,true) && trust.all.size<256){trust.edit().putBoolean(signer,true).apply();pinned=true}},
                            enabled=confirm.trim().equals(signer,true)){Text(tr("Trust author"))}
                    } else TextButton({trust.edit().remove(signer).apply();pinned=false}){Text(tr("Revoke trust"))}
                }
            }
        },confirmButton={TextButton(enabled=!busy,onClick={
            scope.launch{busy=true;try{val t=VionDocuments.install(context,p);chosen=t.id;inspected=null;status=""}
            catch(e:Exception){status=e.localizedMessage?:"Import failed";inspected=null}finally{busy=false}}
        }){Text(tr("Import"))}},dismissButton={TextButton({inspected=null},enabled=!busy){Text(tr("Cancel"))}})
    }
}

private val toolNames=listOf("Select","Tap","Hold","Double tap","Slide","Zigzag","Double hold","Double slide","Double zigzag","Stream","Burst","Erase")
private data class EditState(val map:StudioMap,val lyrics:String)
/** Full-track scrub strip, independent of the zoomed chart. Draws only decoded PCM. */
@Composable internal fun VionWaveform(
    peaks:FloatArray, duration:Double, playhead:Double, loading:Boolean,
    enabled:Boolean, onScrub:(seconds:Double, committed:Boolean)->Unit
) {
    val latest by rememberUpdatedState(onScrub)
    val waveLabel=tr("Song waveform");val timeLabel=vionClock(playhead)
    val accent=MaterialTheme.colorScheme.primary;val secondary=MaterialTheme.colorScheme.onSurfaceVariant
    val bars=remember(peaks,duration){VionWaveGeometry.bars(peaks,duration,0.0,duration,200)}
    Box(Modifier.fillMaxWidth().height(40.dp).background(MaterialTheme.colorScheme.surfaceVariant)) {
        Canvas(Modifier.matchParentSize().testTag("vion-waveform").semantics{
            contentDescription=waveLabel;stateDescription=timeLabel
            progressBarRangeInfo=ProgressBarRangeInfo(playhead.toFloat().coerceIn(0f,duration.toFloat()),0f..duration.toFloat())
            if(enabled)setProgress{latest(it.toDouble().coerceIn(0.0,duration),true);true}
        }.pointerInput(duration,enabled){
            if(!enabled)return@pointerInput
            awaitEachGesture{
                val down=awaitFirstDown(requireUnconsumed=false)
                fun position(x:Float)=VionWaveGeometry.seek(x.toDouble()/size.width.coerceAtLeast(1),duration)
                var last=position(down.position.x)
                down.consume();latest(last,false)
                try{
                    do{
                        val event=awaitPointerEvent()
                        val change=event.changes.firstOrNull{it.id==down.id}?:break
                        last=position(change.position.x);change.consume()
                        if(change.pressed)latest(last,false)
                    }while(change.pressed)
                }finally{latest(last,true)}
            }
        }){
            val step=size.width/bars.size.coerceAtLeast(1)
            for(b in bars){
                val half=max(1.dp.toPx(),b.level*size.height*.45f);val at=(b.fraction*size.width).toFloat()
                drawRect(if(b.fraction*duration<=playhead)accent else secondary.copy(alpha=.55f),
                    Offset(at-step*.38f,size.height/2-half),Size(max(1f,step*.76f),half*2))
            }
            val x=(playhead/duration).coerceIn(0.0,1.0).toFloat()*size.width
            drawLine(accent,Offset(x,0f),Offset(x,size.height),2.dp.toPx())
        }
        if(bars.isEmpty()){
            if(loading) LinearProgressIndicator(Modifier.fillMaxWidth().align(Alignment.BottomCenter))
            else Text(tr("Waveform unavailable"),Modifier.align(Alignment.Center),fontSize=11.sp,color=secondary)
        }
    }
}
private val emptyWaveform=FloatArray(0)
private fun vionClock(t:Double)=String.format(Locale.ROOT,"%d:%05.2f",t.toInt()/60,t%60)

@Composable private fun Studio(t:Track,onBack:()->Unit,onPlay:(Track,List<Tile>)->Unit) {
    val context=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{LibraryStore.get(context)}
    val slot=remember(t.id){if(context.getSharedPreferences("interface",0).getString("engine","Adaptive") in setOf("Phonon","Phonon 3"))"Phonon" else "Adaptive"}
    var difficulty by rememberSaveable(t.id){mutableStateOf(Difficulty.NORMAL)}
    var page by rememberSaveable{mutableIntStateOf(0)}
    var tool by rememberSaveable{mutableStateOf("Tap")};var chosen by remember{mutableStateOf<Set<Int>>(emptySet())}
    var multi by rememberSaveable{mutableStateOf(false)};var clip by remember{mutableStateOf(emptyList<Tile>())}
    val duration=max(.001,t.durationMs/1000.0)
    var center by rememberSaveable(t.id){mutableFloatStateOf(0f)};var span by rememberSaveable{mutableFloatStateOf(5f)}
    var snap by rememberSaveable{mutableIntStateOf(8)};var length by rememberSaveable{mutableFloatStateOf(.7f)}
    val stateBox=remember(t.id,difficulty){mutableStateOf(EditState(StudioMap(difficulty,emptyList()),""))}
    var state by stateBox
    val dirtyBox=remember(t.id,difficulty){mutableStateOf(false)}
    var dirty by dirtyBox
    val draftVersion=remember(t.id,difficulty){AtomicInteger()}
    var saved by remember(t.id,difficulty){mutableStateOf<EditState?>(null)}
    var comparison by remember(t.id,difficulty){mutableStateOf("")}
    var bendInput by remember(t.id,difficulty){mutableStateOf("")}
    var confirmClear by remember(t.id,difficulty){mutableIntStateOf(0)}
    var proposedImport by remember(t.id,difficulty){mutableStateOf<StudioMap?>(null)}
    var ready by remember(t.id,difficulty){mutableStateOf(false)}
    val undo=remember(t.id,difficulty){ArrayDeque<EditState>()};val redo=remember(t.id,difficulty){ArrayDeque<EditState>()}
    var message by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    var preview by remember{mutableStateOf<MediaPlayer?>(null)}
    var previewing by remember{mutableStateOf(false)}
    var scrubbing by remember{mutableStateOf(false)}
    var previewRate by rememberSaveable{mutableFloatStateOf(1f)}
    var showRates by remember{mutableStateOf(false)}
    var waveform by remember(t.id,t.uri){mutableStateOf<FloatArray?>(null)}
    var waveformLoading by remember(t.id,t.uri){mutableStateOf(true)}
    LaunchedEffect(t.id,t.uri){
        val uri=Uri.parse(t.uri)
        // Do not download a ranged cloud stream solely to draw its waveform.
        waveform=if(uri.authority=="${context.packageName}.cloud")null
            else LocalWaveform.load(context,t.uri,4096)
        waveformLoading=false
    }
    var bpmText by rememberSaveable{mutableStateOf("120")}
    var confirmGenerate by remember{mutableStateOf(false)}
    fun stop(){preview?.release();preview=null;previewing=false;scrubbing=false}
    DisposableEffect(t.id){onDispose{preview?.release()}}
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle){val obs=androidx.lifecycle.LifecycleEventObserver{_,e->if(e==androidx.lifecycle.Lifecycle.Event.ON_STOP) stop()}
        lifecycle.addObserver(obs);onDispose{lifecycle.removeObserver(obs)}}
    LaunchedEffect(previewing,scrubbing){
        while(previewing && !scrubbing){center=((preview?.currentPosition?:0)/1000f).coerceIn(0f,duration.toFloat());delay(33)}
    }
    fun applyRate(p:MediaPlayer,value:Float){
        runCatching{p.playbackParams=p.playbackParams.setSpeed(value)}
    }
    fun seek(time:Double){
        center=time.coerceIn(0.0,duration).toFloat()
        if(previewing)runCatching{preview?.seekTo((center*1000).toLong(),MediaPlayer.SEEK_CLOSEST)}
    }
    fun waveScrub(time:Double,commit:Boolean){
        center=time.coerceIn(0.0,duration).toFloat()
        val p=preview.takeIf{previewing}
        if(!commit){
            if(!scrubbing) runCatching{p?.pause()}
            scrubbing=true
        }else{
            val resume=scrubbing;scrubbing=false
            runCatching{p?.seekTo((center*1000).toLong(),MediaPlayer.SEEK_CLOSEST);if(resume)p?.start()}
        }
    }
    fun changeZoom(factor:Double,anchor:Double){
        stop()
        val v=VionViewport(center.toDouble(),span.toDouble().coerceIn(1.0,8.0),duration).zoom(factor,anchor)
        span=v.span.toFloat();seek(v.playhead)
    }
    fun changed() {
        draftVersion.incrementAndGet();dirty=true;comparison=""
    }
    fun edit(m:StudioMap=state.map,lyrics:String=state.lyrics,notesChanged:Boolean=true){
        if(!ready || (m==state.map && lyrics==state.lyrics))return
        undo.addLast(state);if(undo.size>100)undo.removeFirst();redo.clear()
        val updated=if(notesChanged)m.copy(edits=m.edits?.let{(it+1).coerceAtMost(1000000001)},edited=true) else m
        state=EditState(updated,lyrics);message="";changed()
    }
    fun setSelection(ids:Set<Int>){
        chosen=VionEdits.group(state.map.notes,ids)
        bendInput=state.map.notes.firstOrNull{it.id in chosen}?.bends?.ifEmpty{listOf(0.0,0.0)}?.joinToString(", ").orEmpty()
    }
    fun patch(notes:List<Tile>?,invalid:String){
        if(notes==null){message=invalid;return}
        edit(state.map.copy(notes=notes));setSelection(chosen)
    }
    fun baseline(lyrics:String)=EditState(StudioMap(difficulty,emptyList()),lyrics)
    LaunchedEffect(t.id,difficulty){
        ready=false;chosen=emptySet();clip=emptyList()
        try{
            val (written,backup)=withContext(Dispatchers.IO){
                val committed=VionDocuments.load(context,t,difficulty,false,slot)
                committed to runCatching{VionDocuments.load(context,t,difficulty,true)}
            }
            val lyrics=store.lyrics(t.id).orEmpty()
            saved=written?.let{EditState(it.first,lyrics)}
            val restored=backup.getOrNull()?.let{EditState(it.first,it.second)}
            state=restored?:saved?:baseline(lyrics)
            dirty=restored!=null && restored!=saved
            if(backup.isFailure)message="The draft could not be recovered; the saved chart is unchanged."
        } catch(e:CancellationException){throw e}
        catch(e:Exception){message=e.localizedMessage?:"Could not recover draft"}
        ready=true
    }
    // Snapshot the state boxes belonging to this difficulty, not the next composition's draft.
    DisposableEffect(t.id,difficulty){onDispose{
        if(dirtyBox.value){
            val d=stateBox.value;val v=draftVersion.get()
            runCatching{VionDocuments.save(context,t,d.map,d.lyrics,true){draftVersion.get()==v}}
        }
    }}
    LaunchedEffect(state,dirty,ready){
        if(ready && dirty){val d=state;val v=draftVersion.get();delay(1000)
            try{withContext(Dispatchers.IO){VionDocuments.save(context,t,d.map,d.lyrics,true){draftVersion.get()==v}}}
            catch(e:CancellationException){throw e}
            catch(e:Exception){message=e.localizedMessage?:"Draft not saved"}
        }
    }
    suspend fun reference():Pair<List<Tile>,String> = withContext(Dispatchers.Default){
        val engine=context.getSharedPreferences("interface",0).getString("engine","Adaptive")
        if(engine in setOf("Phonon","Phonon 3")){
            val base=PhononEngine.analyze(context,t){}
            val p=if(engine=="Phonon 3")try{DemucsStems.analyze(context,t){}.fuse(base)}
                catch(e:CancellationException){throw e}catch(_:Exception){base} else base
            val label=if(p.neuralSeparation)"Phonon 3" else if(p.hybrid)"Phonon 2" else "Phonon DSP"
            return@withContext p.chart(difficulty) to label
        }
        val a=AdaptiveAudio.analyze(context,Uri.parse(t.uri)){}
        AdaptiveChart.generate(a.attacks,a.duration,difficulty) to "Adaptive"
    }
    fun noteAt(lane:Int,time:Double):Tile? = state.map.notes.filter{it.lane==lane && time>=it.time-span*.045 && time <= it.time+it.hold+span*.045}
        .minByOrNull{abs(it.time-time)}
    fun place(lane:Int,raw:Double){
        val m=state.map;val at=m.snap(raw.coerceIn(0.0,duration),snap,bpmText.toDoubleOrNull()?:120.0).coerceIn(0.0,duration)
        val old=noteAt(lane,raw)
        when(tool){
            "Select"->{
                val ids=if(old==null)emptySet() else VionEdits.group(m.notes,setOf(old.id))
                setSelection(when{old==null->emptySet();!multi->ids;old.id in chosen->chosen-ids;else->chosen+ids});return
            }
            "Erase"->{if(old!=null){val ids=VionEdits.group(m.notes,setOf(old.id));edit(m.copy(notes=m.notes.filter{it.id !in ids}));setSelection(chosen-ids)};return}
        }
        val paired=tool.startsWith("Double");val lanes=if(paired)listOf(lane%2,lane%2+2) else listOf(lane)
        val hold=if(tool.contains("hold",true) || tool.contains("slide",true) || tool.contains("zigzag",true)) length.toDouble().coerceAtMost(duration-at) else 0.0
        val dir=if(lanes.last()<3)1.0 else -1.0
        val bends=when{tool.contains("zigzag",true)->listOf(0.0,dir,0.0);tool.contains("slide",true)->listOf(0.0,dir);else->emptyList()}
        var id=(m.notes.maxOfOrNull{it.id}?:-1)+1
        val added=if(tool=="Stream" || tool=="Burst")List(if(tool=="Stream")8 else 4){i->
            Tile(id++,at+i*(.24/difficulty.speed), (lane+i)%4,0.0,difficulty.speed)
        }.filter{it.time<=duration} else lanes.map{Tile(id++,at,it,hold,difficulty.speed,bends,paired)}
        if(m.notes.size+added.size>30000){message="Maximum 30,000 notes";return}
        edit(m.copy(notes=m.notes+added));setSelection(added.map{it.id}.toSet())
    }
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")){uri->
        if(uri!=null)scope.launch{busy=true;try{
            val maps=withContext(Dispatchers.IO){Difficulty.entries.mapNotNull{if(it==difficulty)state.map else VionDocuments.load(context,t,it,false,slot)?.first}}
            VionDocuments.export(context,t,maps,state.lyrics,uri);message="Vion file saved."
        }catch(e:Exception){message=e.localizedMessage?:"Export failed"}finally{busy=false}}
    }
    val importSidecar=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null && ready)scope.launch{busy=true;try{
            proposedImport=VionDocuments.readSidecar(context,t,difficulty,uri)
        }catch(e:CancellationException){throw e}
        catch(e:Exception){message=e.localizedMessage?:"Chart JSON import failed"}finally{busy=false}}
    }
    val exportSidecar=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")){uri->
        if(uri!=null && ready)scope.launch{busy=true;try{
            VionDocuments.writeSidecar(context,t,state.map,uri);message="Chart JSON saved."
        }catch(e:CancellationException){throw e}
        catch(e:Exception){message=e.localizedMessage?:"Chart JSON export failed"}finally{busy=false}}
    }
    val importLrc=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null)scope.launch{try{
            val lyrics=withContext(Dispatchers.IO){requireNotNull(context.contentResolver.openInputStream(uri)).bufferedReader().use{r->
                val out=StringBuilder();val buf=CharArray(4096);while(true){val n=r.read(buf);if(n<0)break;require(out.length+n<=1000000);out.append(buf,0,n)};out.toString()}}
            edit(lyrics=lyrics,notesChanged=false)
        }catch(e:Exception){message=e.localizedMessage?:"Lyrics import failed"}}
    }
    val issue=remember(state.map,duration){state.map.issue(duration)}
    BackHandler { if(!busy)onBack() }
    Column(Modifier.fillMaxSize().padding(horizontal=12.dp),verticalArrangement=Arrangement.spacedBy(5.dp)) {
        Row(verticalAlignment=Alignment.CenterVertically){Column(Modifier.weight(1f)){Text("VION STUDIO",fontWeight=FontWeight.Black,fontSize=20.sp);Text(t.title,maxLines=1,fontSize=12.sp)}
            TextButton(onBack,enabled=!busy){Text(tr("Close"))}}
        Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
            listOf("Chart","Lyrics","Export").forEachIndexed{i,label->FilterChip(page==i,{page=i},label={Text(tr(label))})}
            Difficulty.entries.forEach{d->FilterChip(difficulty==d,{difficulty=d},enabled=!busy,label={Text(tr(d.title))})}
        }
        if(busy || !ready)LinearProgressIndicator(Modifier.fillMaxWidth())
        if(message.isNotBlank())Text(message,color=MaterialTheme.colorScheme.primary,maxLines=3)
        if(page!=2){
            Row(verticalAlignment=Alignment.CenterVertically){
                TextButton({if(previewing)stop() else try {
                    val p=MediaPlayer();preview=p;p.setDataSource(context,Uri.parse(t.uri))
                    p.setOnPreparedListener{it.seekTo((center*1000).toLong(),MediaPlayer.SEEK_CLOSEST);applyRate(it,previewRate);it.start();previewing=true}
                    p.setOnCompletionListener{stop()};p.setOnErrorListener{_,_,_->stop();message="Audio preview failed";true};p.prepareAsync()
                }catch(e:Exception){stop();message=e.localizedMessage?:"Audio preview failed"}},enabled=!busy && (preview==null || previewing),
                    modifier=Modifier.semantics{contentDescription=if(previewing)"Pause audio" else "Play audio"}){Text(if(previewing)"Ⅱ" else "▶")}
                Column(Modifier.weight(1f)){
                    Text(vionClock(center.toDouble()),fontSize=13.sp,fontFamily=FontFamily.Monospace)
                    Text(vionClock(duration),fontSize=10.sp)
                }
                Box{
                    TextButton({showRates=true}){Text("${previewRate}×")}
                    DropdownMenu(showRates,{showRates=false}){
                        listOf(.5f,.75f,1f).forEach{r->DropdownMenuItem(text={Text("${r}×")},onClick={previewRate=r
                            if(previewing&&!scrubbing)preview?.let{applyRate(it,r)};showRates=false})}
                    }
                }
                TextButton({seek(center-.05)},enabled=!busy,modifier=Modifier.semantics{contentDescription="Back 50 milliseconds"}){Text("−50")}
                TextButton({seek(center+.05)},enabled=!busy,modifier=Modifier.semantics{contentDescription="Forward 50 milliseconds"}){Text("+50")}
            }
            VionWaveform(waveform?:emptyWaveform,duration,center.toDouble(),waveformLoading,!busy,::waveScrub)
        }
        if(page==0){
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                toolNames.forEach{label->FilterChip(tool==label,{tool=label},label={Text(tr(label))})}
            }
            val model=state.map
            val accent=MaterialTheme.colorScheme.primary;val grid=MaterialTheme.colorScheme.onSurfaceVariant
            val board=VionViewport(center.toDouble(),span.toDouble().coerceIn(1.0,8.0),duration)
            val timelineWidth=46.dp
            val ruler=rememberTextMeasurer(cacheSize=32)
            val latestBoard by rememberUpdatedState(board)
            val latestPlace by rememberUpdatedState(::place)
            val latestSeek by rememberUpdatedState(::seek)
            val latestStop by rememberUpdatedState(::stop)
            val latestZoom by rememberUpdatedState(::changeZoom)
            val latestCanMove by rememberUpdatedState<(Int,Double)->Boolean>{lane,time->
                tool=="Select" && noteAt(lane,time)!=null
            }
            val latestMove by rememberUpdatedState<(Int,Double,Int,Double)->Unit>{lane,time,toLane,toTime->
                val n=noteAt(lane,time)
                if(tool=="Select" && n!=null){
                    val selected=if(n.id in chosen)chosen else VionEdits.group(state.map.notes,setOf(n.id))
                    val shift=toLane-lane;val offset=toTime-time
                    val snapped=state.map.snap(n.time+offset,snap,bpmText.toDoubleOrNull()?:120.0)
                    val atEnd=n.hold>0 && abs(time-n.time-n.hold)<min(n.hold*.25,span*.05) && shift==0
                    setSelection(selected)
                    if(atEnd){
                        val end=state.map.snap(n.time+n.hold+offset,snap,bpmText.toDoubleOrNull()?:120.0)
                        patch(VionEdits.resize(state.map.notes,chosen,end-(n.time+n.hold),duration),"The hold would exceed the song or be shorter than 0.12 s.")
                    }else patch(VionEdits.move(state.map.notes,chosen,snapped-n.time,shift,duration),"Selection would leave the board or the song.")
                }
            }
            val tempoLines=remember(board,model.tempo,snap,bpmText){vionBeats(board,model.tempo,snap,bpmText.toDoubleOrNull()?:120.0)}
            val eye=waveform?:emptyWaveform
            val rulerBars=remember(eye,board){VionWaveGeometry.bars(eye,duration,board.time(1.0),board.time(0.0),200)}
            Canvas(Modifier.weight(1f).fillMaxWidth().background(MaterialTheme.colorScheme.surfaceVariant)
                .testTag("vion-board").semantics{
                    contentDescription="Four-lane chart editor";stateDescription=vionClock(center.toDouble())
                }
                .pointerInput(ready,busy){
                    if(!ready||busy)return@pointerInput
                    awaitEachGesture{
                        awaitFirstDown(requireUnconsumed=false,pass=PointerEventPass.Initial)
                        do{
                            val event=awaitPointerEvent(PointerEventPass.Initial)
                            if(event.changes.count{it.pressed&&it.previousPressed}>=2){
                                val zoom=event.calculateZoom().toDouble();val anchor=event.calculateCentroid().y/size.height.coerceAtLeast(1)
                                if(abs(zoom-1.0)>1e-4)latestZoom(zoom,anchor.toDouble())
                                event.changes.forEach{it.consume()}
                            }
                        }while(event.changes.any{it.pressed})
                    }
                }
                .pointerInput(ready,busy){if(ready && !busy)detectTapGestures{pt->
                    val left=timelineWidth.toPx();val height=size.height.coerceAtLeast(1)
                    val v=latestBoard;val time=v.time(pt.y.toDouble()/height)
                    latestStop()
                    if(pt.x<left)latestSeek(time) else latestPlace(((pt.x-left)/(size.width-left).coerceAtLeast(1f)*4).toInt().coerceIn(0,3),time)
                }}
                .pointerInput(ready,busy){if(ready && !busy){
                    var origin=Offset.Zero;var last=Offset.Zero;var v=latestBoard;var editing=false
                    val left=timelineWidth.toPx();val height=size.height.coerceAtLeast(1)
                    fun lane(x:Float)=((x-left)/(size.width-left).coerceAtLeast(1f)*4).toInt().coerceIn(0,3)
                    detectDragGestures(onDragStart={p->
                        origin=p;last=p;v=latestBoard;latestStop()
                        editing=p.x>=left&&latestCanMove(lane(p.x),v.time(p.y.toDouble()/height))
                    },onDragEnd={
                        if(editing)latestMove(lane(origin.x),v.time(origin.y.toDouble()/height),lane(last.x),v.time(last.y.toDouble()/height))
                    }){c,_->
                        last=c.position
                        if(!editing)latestSeek(v.scroll((last.y-origin.y).toDouble()/height))
                        c.consume()
                    }
                }}) {
                val left=timelineWidth.toPx();val laneW=(size.width-left).coerceAtLeast(1f)/4
                fun y(time:Double)=(size.height*board.y(time)).toFloat()
                clipRect {
                    drawRect(grid.copy(alpha=.10f),size=Size(left,size.height))
                    val height=rulerBars.size.coerceAtLeast(1).let{(size.height/it).coerceIn(1f,3.dp.toPx())}
                    rulerBars.forEach{b->
                        val sy=size.height*(1-b.fraction).toFloat()
                        drawRect(accent.copy(alpha=.32f),Offset(left*.12f,sy-height/2),Size(left*.68f*b.level,height))
                    }
                    repeat(5){drawLine(grid.copy(alpha=.35f),Offset(left+laneW*it,0f),Offset(left+laneW*it,size.height),1.5f)}
                    for(beat in tempoLines){
                        val gap=beat.beatSpacing/board.span*size.height
                        if(!beat.major&&gap/(snap.takeIf{it>0}?:8)*4<8.dp.toPx())continue
                        val sy=y(beat.time)
                        drawLine(grid.copy(alpha=if(beat.major).36f else .14f),Offset(left,sy),Offset(size.width,sy),1f)
                        if(beat.major&&gap>=18.dp.toPx())drawText(ruler,vionClock(beat.time),Offset(3.dp.toPx(),sy-7.dp.toPx()),
                            style=TextStyle(color=grid,fontSize=9.sp,fontFamily=FontFamily.Monospace))
                    }
                    model.notes.forEach{n->if(n.time<=board.time(0.0) && n.time+n.hold>=board.time(1.0)-board.span*.04){
                        val a=y(n.time);val b=minOf(a-8.dp.toPx(),y(n.time+n.hold))
                        val path=Path();val offsets=n.bends.ifEmpty{listOf(0.0,0.0)}
                        offsets.forEachIndexed{i,v->val x=(left+(n.lane+.5+v)*laneW).toFloat();val py=a+(b-a)*i/(offsets.size-1)
                            if(i==0)path.moveTo(x,py)else path.lineTo(x,py)}
                        drawPath(path,if(n.id in chosen)Color.White else accent,style=Stroke(laneW*.72f))
                    }}
                    val playheadY=y(center.toDouble())
                    drawLine(accent,Offset(0f,playheadY),Offset(size.width,playheadY),2.dp.toPx())
                }
            }
            Row(Modifier.horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
                TextButton({if(undo.isNotEmpty()){redo.addLast(state);state=undo.removeLast();setSelection(emptySet());changed()}},enabled=undo.isNotEmpty()&&!busy){Text(tr("Undo"))}
                TextButton({if(redo.isNotEmpty()){undo.addLast(state);state=redo.removeLast();setSelection(emptySet());changed()}},enabled=redo.isNotEmpty()&&!busy){Text(tr("Redo"))}
                FilterChip(multi,{multi=!multi},label={Text(tr("Multi-select"))})
                TextButton({clip=state.map.notes.filter{it.id in chosen}},enabled=chosen.isNotEmpty()){Text(tr("Copy"))}
                TextButton({
                    val at=state.map.snap(center.toDouble(),snap,bpmText.toDoubleOrNull()?:120.0)
                    val next=VionEdits.paste(state.map.notes,clip,at,duration)
                    if(next==null)message="Selection would exceed the song or the chart limit."
                    else{patch(next,"");setSelection(next.takeLast(clip.size).map{it.id}.toSet())}
                },enabled=clip.isNotEmpty()&&!busy){Text(tr("Paste"))}
                TextButton({edit(state.map.copy(notes=state.map.notes.filterNot{it.id in chosen}));setSelection(emptySet())},enabled=chosen.isNotEmpty()&&!busy){Text(tr("Delete"))}
                TextButton({changeZoom(1.4,VionViewport.hitY)}){Text("＋")}
                TextButton({changeZoom(1/1.4,VionViewport.hitY)}){Text("−")}
                TextButton({snap=listOf(0,4,8,16,32).let{it[(it.indexOf(snap)+1)%it.size]}}){Text("Snap: $snap")}
                TextButton({length=if(length>=2f).4f else length+.2f}){Text("Hold: %.1f".format(length))}
            }
            val selection=model.notes.filter{it.id in chosen}
            if(selection.isNotEmpty()){
                val sustained=selection.all{it.hold>0}
                Row(Modifier.horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
                    val first=selection.first()
                    Text(if(selection.size==1)String.format(Locale.ROOT,"%.2f s · %s %d",first.time,tr("Lane"),first.lane+1) else "${selection.size} ${tr("tiles")}",fontSize=12.sp)
                    TextButton({patch(VionEdits.mirror(model.notes,chosen),"Path exits the board.")},enabled=!busy){Text(tr("Mirror selection"))}
                    TextButton({setSelection(emptySet())}){Text(tr("Close inspector"))}
                }
                if(sustained) {
                    Row(Modifier.horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
                        val first=selection.first()
                        Text(String.format(Locale.ROOT,"%.2f s",first.hold),fontSize=12.sp)
                        listOf(-.05,.05).forEach{delta->TextButton({patch(VionEdits.resize(model.notes,chosen,delta,duration),"The hold would exceed the song or be shorter than 0.12 s.")},enabled=!busy){Text(tr(if(delta<0)"Shorten" else "Lengthen"))}}
                        val offsets=first.bends.ifEmpty{listOf(0.0,0.0)}
                        TextButton({val extra=offsets[offsets.size-2];patch(VionEdits.bends(model.notes,chosen,offsets+extra),"Path must remain inside all selected lanes.")},enabled=!busy&&offsets.size<64&&first.bends.isNotEmpty()){Text(tr("Add bend"))}
                        TextButton({patch(VionEdits.bends(model.notes,chosen,offsets.dropLast(1)),"Path must remain inside all selected lanes.")},enabled=!busy&&offsets.size>2){Text(tr("Remove bend"))}
                    }
                    Row(verticalAlignment=Alignment.CenterVertically){
                        OutlinedTextField(bendInput,{if(it.length<=2048)bendInput=it},Modifier.weight(1f),singleLine=true,
                            enabled=!busy,label={Text(tr("Offsets: 0, 1, 0"))})
                        TextButton({
                            val parts=bendInput.split(',').map{it.trim().toDoubleOrNull()}
                            val result=if(parts.any{it==null})null else VionEdits.bends(model.notes,chosen,parts.filterNotNull())
                            patch(result,"Path must start at 0 and remain inside all selected lanes.")
                        },enabled=!busy){Text(tr("Apply"))}
                    }
                }
            }
        } else if(page==1){
            OutlinedTextField(state.lyrics,{if(it.length<=1000000)edit(lyrics=it,notesChanged=false)},Modifier.fillMaxWidth().weight(1f),label={Text(tr("Lyrics"))})
            Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){TextButton({importLrc.launch(arrayOf("text/*","application/octet-stream"))}){Text(tr("Import LRC"))}
                listOf(false,true).forEach{word->TextButton({val token=String.format(Locale.ROOT,"%02d:%05.2f",center.toInt()/60,center%60)
                    edit(lyrics=state.lyrics+(if(word)"<$token>" else "\n[$token]"),notesChanged=false)}){Text(if(word)"<word>" else "[line]")}}}
        } else Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(6.dp)){
            Text(tr("Validation"),fontWeight=FontWeight.Bold);Text(issue?.let{tr(it)}?:tr("Valid chart"))
            Text("${state.map.notes.size} · ${difficulty.title} · ${state.map.origin}")
            OutlinedTextField(bpmText,{bpmText=it},label={Text("BPM")},singleLine=true)
            Row{
                TextButton({val bpm=bpmText.toDoubleOrNull();if(bpm!=null && bpm in 20.0..400.0)edit(state.map.copy(tempo=(state.map.tempo.filter{abs(it.time-center)>.001}+Tempo(center.toDouble(),bpm)).sortedBy{it.time}))}){Text(tr("Add tempo point"))}
                TextButton({edit(state.map.copy(tempo=state.map.tempo.filter{abs(it.time-center)>.01}))}){Text(tr("Remove"))}
            }
            Text(tr("Chart origin"),fontWeight=FontWeight.Bold)
            Text(listOf(state.map.origin,state.map.engine?:tr("Unknown"),
                "${tr("Edits")}: ${state.map.edits?.toString()?:tr("Unknown")}").joinToString(" · "))
            if(state.map.imported)Text(tr("Imported · origin is unverified"),fontSize=12.sp)
            TextButton({scope.launch{busy=true;try{
                val map=state.map;val (original,source)=reference()
                comparison=when{original.isEmpty()->"No local reference chart available."
                    VionEdits.matches(map.notes,original)->"Matches the current local $source chart. This does not prove its history."
                    else->"Differs from the current local $source chart. Engine versions may differ."}
            }catch(e:CancellationException){throw e}catch(e:Exception){message=e.localizedMessage?:"Comparison failed"}finally{busy=false}}},
                enabled=issue==null && !busy){Text(tr("Compare with local chart"))}
            if(comparison.isNotEmpty())Text(tr(comparison),fontSize=12.sp)
            TextButton({confirmGenerate=true},enabled=ready&&!busy){Text(tr("Generate chart"))}
            Button({scope.launch{busy=true;stop();val snapshot=state;draftVersion.incrementAndGet()
                try{withContext(Dispatchers.IO){VionDocuments.save(context,t,snapshot.map,snapshot.lyrics,false,slot=slot)}
                    store.setLyrics(t.id,snapshot.lyrics)
                    withContext(Dispatchers.IO){VionDocuments.clear(context,t,difficulty,true)}
                    saved=snapshot;dirty=false;message="Chart saved."
                }catch(e:CancellationException){throw e}catch(e:Exception){message=e.localizedMessage?:"Could not save chart"}finally{busy=false}}},
                enabled=issue==null && ready && !busy){Text(tr("Save chart"))}
            if(dirty)TextButton({confirmClear=1},enabled=!busy){Text(tr("Discard draft"))}
            if(saved!=null)TextButton({confirmClear=2},enabled=!busy){Text(tr("Clear saved custom chart"))}
            OutlinedButton({stop();onPlay(t,state.map.normalized())},enabled=issue==null && !busy){Text(tr("Play custom chart"))}
            OutlinedButton({export.launch(t.title.take(72).replace(Regex("[^\\p{L}\\p{N} -]"),"_")+".vion")},enabled=issue==null && ready && !busy){Text(tr("Export .vion"))}
            TextButton({importSidecar.launch(arrayOf("application/json","text/plain","application/octet-stream"))},enabled=ready&&!busy&&t.id.length==64){Text(tr("Import chart JSON"))}
            TextButton({exportSidecar.launch("Vion-"+difficulty.title+".json")},enabled=issue==null&&ready&&!busy&&t.id.length==64){Text(tr("Export chart JSON"))}
            Text(tr("Chart JSON contains no audio and is unsigned. It needs the matching local song and difficulty."),fontSize=12.sp)
            Text(tr("Only share music you have permission to distribute."),fontSize=12.sp)
        }
    }
    proposedImport?.let{ incoming->
        AlertDialog(onDismissRequest={proposedImport=null},title={Text(tr("Import chart JSON"))},
            text={Text(tr("Replace this draft with the imported, unranked chart? Your saved chart is unchanged until you save."))},
            confirmButton={TextButton({edit(incoming,notesChanged=false);setSelection(emptySet());proposedImport=null;message="Imported chart. Review and save."}){Text(tr("Import"))}},
            dismissButton={TextButton({proposedImport=null}){Text(tr("Cancel"))}})
    }
    if(confirmClear!=0){
        val removeSaved=confirmClear==2
        AlertDialog(onDismissRequest={confirmClear=0},title={Text(tr(if(removeSaved)"Clear saved custom chart" else "Discard draft"))},
            text={Text(tr(if(removeSaved)"Delete this difficulty’s saved custom chart and draft? The song and its lyrics stay in the library."
                else "Discard unsaved changes for this difficulty? The saved chart and its lyrics stay unchanged."))},
            confirmButton={TextButton({confirmClear=0;scope.launch{
                busy=true;stop();draftVersion.incrementAndGet()
                try{
                    withContext(Dispatchers.IO){VionDocuments.clear(context,t,difficulty,true)
                        if(removeSaved)VionDocuments.clear(context,t,difficulty,false,slot)}
                    if(removeSaved)saved=null
                    state=saved?:baseline(store.lyrics(t.id).orEmpty());dirty=false
                    undo.clear();redo.clear();setSelection(emptySet());comparison=""
                    message=if(removeSaved)"Custom chart cleared." else "Draft discarded."
                }catch(e:CancellationException){throw e}catch(e:Exception){message=e.localizedMessage?:"Could not clear the chart"}finally{busy=false}
            }}){Text(tr(if(removeSaved)"Clear" else "Discard"))}},dismissButton={TextButton({confirmClear=0}){Text(tr("Cancel"))}})
    }
    if(confirmGenerate)AlertDialog(onDismissRequest={confirmGenerate=false},title={Text(tr("Generate chart"))},text={Text(tr("Replace the current draft with the generated chart?"))},
        confirmButton={TextButton({confirmGenerate=false;scope.launch{
            busy=true;try{val (notes,source)=reference()
                check(notes.isNotEmpty()){"No playable notes"}
                edit(StudioMap(difficulty,notes,origin="generated",engine=if(source=="Adaptive")"Adaptive" else "Phonon"),notesChanged=false)
                setSelection(emptySet())
            }catch(e:CancellationException){throw e}catch(e:Exception){message=e.localizedMessage?:"Analysis failed"}finally{busy=false}
        }}){Text(tr("Generate"))}},dismissButton={TextButton({confirmGenerate=false}){Text(tr("Cancel"))}})
}
