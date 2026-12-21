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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.tween
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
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
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextOverflow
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

@Composable internal fun VionScreen(tracks:List<Track>, onClose:()->Unit, onPlay:(Track,List<Tile>)->Unit, initialTrackId:String?=null, initialDifficulty:Difficulty=Difficulty.NORMAL, initialChart:GameSelection?=null) {
    val context=LocalContext.current;val scope=rememberCoroutineScope()
    var chosen by rememberSaveable{mutableStateOf(initialTrackId)}
    val track=tracks.firstOrNull{it.id==chosen}
    var inspected by remember{mutableStateOf<VionImport?>(null)}
    var status by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    val open=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null)scope.launch{busy=true;try{inspected=VionDocuments.inspect(context,uri)}catch(e:Exception){status=e.localizedMessage?:"Invalid Vion file"}finally{busy=false}}
    }
    DisposableEffect(inspected){val p=inspected;onDispose{p?.clean()}}
    BackHandler { if(inspected!=null)inspected=null else if(chosen!=null)chosen=null else onClose() }
    if(track!=null){Studio(track,{if(initialTrackId==null)chosen=null else onClose()},onPlay,initialDifficulty,initialChart);return}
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
    enabled:Boolean, accentColor:Color?=null, face:Color?=null, legacy:Boolean=false,
    onScrub:(seconds:Double, committed:Boolean)->Unit
) {
    val latest by rememberUpdatedState(onScrub)
    val waveLabel=tr("Song waveform");val timeLabel=vionClock(playhead)
    val accent=accentColor?:MaterialTheme.colorScheme.primary;val secondary=Color.White.copy(alpha=.68f)
    val bars=remember(peaks,duration){VionWaveGeometry.bars(peaks,duration,0.0,duration,200)}
    Box(Modifier.fillMaxWidth().height(44.dp).clip(RoundedCornerShape(if(legacy)8.dp else 0.dp)).background(face?:RhythmSpectrum.Surface)) {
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
                val half=max(1.dp.toPx(),b.level*size.height*.5f);val at=(b.fraction*size.width).toFloat()
                drawRect(if(b.fraction*duration<=playhead)accent else secondary.copy(alpha=.55f),
                    Offset(at-step*.38f,size.height/2-half),Size(max(1.dp.toPx(),step-.5.dp.toPx()),half*2))
            }
            val x=(playhead/duration).coerceIn(0.0,1.0).toFloat()*size.width
            drawRect(Color.White,Offset(x,0f),Size(2.dp.toPx(),size.height))
        }
        if(bars.isEmpty()){
            if(loading) LinearProgressIndicator(Modifier.fillMaxWidth().align(Alignment.BottomCenter))
            else Text(tr("Waveform unavailable"),Modifier.align(Alignment.Center),fontSize=11.sp,color=secondary)
        }
    }
}
private val emptyWaveform=FloatArray(0)
private fun vionClock(t:Double)=String.format(Locale.ROOT,"%d:%05.2f",t.toInt()/60,t%60)

@Composable private fun Studio(t:Track,onBack:()->Unit,onPlay:(Track,List<Tile>)->Unit, initialDifficulty:Difficulty, initialChart:GameSelection?) {
    val context=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{LibraryStore.get(context)}
    val prefs=remember(context){context.getSharedPreferences("interface",0)}
    val spectrum=remember(prefs){prefs.getString("style","Spectrum")!="Legacy"}
    val palette=remember(prefs){GameLooks.resolve(prefs.getString("theme","Classic")?:"Classic",GameLooks.all(context))}
    val tint=if(spectrum)RhythmSpectrum.accent(palette.accent) else palette.accent
    val face=if(spectrum)RhythmSpectrum.Surface else palette.panel
    val reduced=rhythmReduced()
    var snapOpen by remember{mutableStateOf(false)};var actionsOpen by remember{mutableStateOf(false)}
    var overflowOpen by remember{mutableStateOf(false)}
    val slot=remember(t.id){if(context.getSharedPreferences("interface",0).getString("engine","Adaptive") in setOf("Phonon","Phonon 3"))"Phonon" else "Adaptive"}
    var difficulty by rememberSaveable(t.id){mutableStateOf(initialDifficulty)}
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
            val initial=if(restored==null&&saved==null&&initialChart?.track?.id==t.id){
                withContext(Dispatchers.Default){
                    val notes=initialChart.phonon?.chart(difficulty)?:AdaptiveChart.generate(initialChart.analysis.attacks,initialChart.analysis.duration,difficulty)
                    EditState(StudioMap(difficulty,notes,origin="generated",engine=initialChart.engine),lyrics)
                }
            }else null
            state=restored?:saved?:initial?:baseline(lyrics)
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
    fun saveChart(){if(issue!=null||!ready||busy)return;scope.launch{busy=true;stop();val snapshot=state;draftVersion.incrementAndGet()
        try{withContext(Dispatchers.IO){VionDocuments.save(context,t,snapshot.map,snapshot.lyrics,false,slot=slot)}
            store.setLyrics(t.id,snapshot.lyrics)
            withContext(Dispatchers.IO){VionDocuments.clear(context,t,difficulty,true)}
            saved=snapshot;dirty=false;message="Chart saved."
        }catch(e:CancellationException){throw e}catch(e:Exception){message=e.localizedMessage?:"Could not save chart"}finally{busy=false}}}
    fun togglePreview(){if(previewing)stop() else try {
        val p=MediaPlayer();preview=p;p.setDataSource(context,Uri.parse(t.uri))
        p.setOnPreparedListener{it.seekTo((center*1000).toLong(),MediaPlayer.SEEK_CLOSEST);applyRate(it,previewRate);it.start();previewing=true}
        p.setOnCompletionListener{stop()};p.setOnErrorListener{_,_,_->stop();message="Audio preview failed";true};p.prepareAsync()
    }catch(e:Exception){stop();message=e.localizedMessage?:"Audio preview failed"}}
    fun undoChange(){if(undo.isNotEmpty()){redo.addLast(state);state=undo.removeLast();setSelection(emptySet());changed()}}
    fun redoChange(){if(redo.isNotEmpty()){undo.addLast(state);state=redo.removeLast();setSelection(emptySet());changed()}}
    fun pasteSelection(){
        val at=state.map.snap(center.toDouble(),snap,bpmText.toDoubleOrNull()?:120.0)
        val next=VionEdits.paste(state.map.notes,clip,at,duration)
        if(next==null)message="Selection would exceed the song or the chart limit."
        else{patch(next,"");setSelection(next.takeLast(clip.size).map{it.id}.toSet())}
    }
    fun deleteSelection(){edit(state.map.copy(notes=state.map.notes.filterNot{it.id in chosen}));setSelection(emptySet())}
    fun closeStudio(){if(!busy){stop();onBack()}}
    BackHandler(onBack=::closeStudio)
    Column(Modifier.fillMaxSize().background(if(spectrum)RhythmSpectrum.Base else palette.screen).padding(horizontal=12.dp,vertical=8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
            VionIcon(Icons.Default.ChevronLeft,"Close Studio",!busy,::closeStudio)
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                Text(tr(if(spectrum)"VION STUDIO" else "Studio"),color=Color.White,fontWeight=FontWeight.W800,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,fontSize=24.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(t.title+" · "+tr(difficulty.title),color=RhythmSpectrum.Quiet,maxLines=1,overflow=TextOverflow.Ellipsis,fontSize=12.sp)
            }
            val valid=dirty&&ready&&issue==null&&!busy
            val shape=if(spectrum)RhythmSlant(0f,.20f) else RoundedCornerShape(8.dp)
            Box(Modifier.width(66.dp).height(44.dp).graphicsLayer{alpha=if(valid)1f else .4f}.rhythmTap(valid,tr("Save"),onClick=::saveChart).background(tint,shape),contentAlignment=Alignment.Center){
                Text(tr(if(spectrum)"SAVE" else "Save"),fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,fontWeight=FontWeight.W800,fontSize=15.sp,color=RhythmSpectrum.ink(tint))
            }
        }
        RhythmSegments(listOf("Chart","Lyrics","Vion"),page,tint,height=48.dp,legacy=!spectrum,enabled=!busy){i->if(page!=i){stop();page=i;showRates=false;snapOpen=false}}
        if(busy || !ready)LinearProgressIndicator(Modifier.fillMaxWidth(),color=tint)
        if(page!=2){
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
                val playShape=if(spectrum)RhythmSlant(0f,.18f) else RoundedCornerShape(8.dp)
                VionIcon(if(previewing)Icons.Default.Pause else Icons.Default.PlayArrow,if(previewing)"Pause audio" else "Play audio",
                    !busy&&(preview==null||previewing),::togglePreview,Modifier.background(if(spectrum)tint else tint.copy(alpha=.20f),playShape),if(spectrum)RhythmSpectrum.ink(tint) else tint)
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(2.dp)){
                    Text(vionClock(center.toDouble()),color=Color.White,fontWeight=FontWeight.Bold,fontSize=17.sp,fontFamily=FontFamily.Monospace)
                    Text(vionClock(duration),color=RhythmSpectrum.Quiet,fontSize=11.sp)
                }
                Box{
                    Row(Modifier.height(44.dp).background(if(spectrum)face else Color.Transparent).rhythmTap(!busy,tr("Playback speed")){showRates=!showRates;snapOpen=false}.padding(horizontal=6.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(3.dp)){
                        Text(vionRate(previewRate),color=Color.White,fontSize=12.sp,fontWeight=FontWeight.Bold)
                        Icon(Icons.Default.KeyboardArrowDown,null,Modifier.size(12.dp),tint=Color.White)
                    }
                    if(!spectrum)DropdownMenu(showRates,{showRates=false}){
                        listOf(.5f,.75f,1f).forEach{r->DropdownMenuItem(text={Text(vionRate(r))},onClick={previewRate=r
                            if(previewing&&!scrubbing)preview?.let{applyRate(it,r)};showRates=false})}
                    }
                }
                VionIcon(Icons.Default.SkipPrevious,"Back 50 milliseconds",!busy,{seek(center-.05)})
                VionIcon(Icons.Default.SkipNext,"Forward 50 milliseconds",!busy,{seek(center+.05)})
            }
            if(spectrum)AnimatedVisibility(showRates,enter=fadeIn(tween(if(reduced)0 else 180)),exit=fadeOut(tween(if(reduced)0 else 180))){
                VionChoices(listOf(.5f,.75f,1f).map(::vionRate),listOf(.5f,.75f,1f).indexOf(previewRate),tint){i->
                    previewRate=listOf(.5f,.75f,1f)[i];if(previewing&&!scrubbing)preview?.let{applyRate(it,previewRate)};showRates=false
                }
            }
            VionWaveform(waveform?:emptyWaveform,duration,center.toDouble(),waveformLoading,!busy,tint,face,!spectrum,::waveScrub)
        }
        if(page==0){
            val snapOptions=listOf(4,8,16,32,0);val snapNames=snapOptions.map{if(it==0)tr("Free") else "1/$it"}
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                Box {
                    Row(Modifier.height(44.dp).background(if(spectrum)face else Color.Transparent).rhythmTap(!busy,tr("Snap")){snapOpen=!snapOpen;showRates=false}.padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                        Icon(Icons.Default.GridOn,null,Modifier.size(16.dp),tint=Color.White)
                        Text(snapNames[snapOptions.indexOf(snap).coerceAtLeast(0)],color=Color.White,fontSize=12.sp,fontWeight=FontWeight.Bold)
                        Icon(Icons.Default.KeyboardArrowDown,null,Modifier.size(12.dp),tint=Color.White)
                    }
                    if(!spectrum)DropdownMenu(snapOpen,{snapOpen=false}){snapNames.forEachIndexed{i,label->DropdownMenuItem(text={Text(label)},onClick={snap=snapOptions[i];snapOpen=false})}}
                }
                Text("${bpmText.toDoubleOrNull()?.roundToInt()?:120} BPM",Modifier.heightIn(min=44.dp).rhythmTap(!busy,tr("Tempo")){stop();page=2}.wrapContentHeight(Alignment.CenterVertically),color=Color.White,fontSize=12.sp,fontWeight=FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                VionIcon(Icons.Default.Undo,"Undo",undo.isNotEmpty()&&!busy,::undoChange)
                VionIcon(Icons.Default.Redo,"Redo",redo.isNotEmpty()&&!busy,::redoChange)
                Box{
                    VionIcon(Icons.Default.MoreHoriz,"More chart actions",!busy,{actionsOpen=true})
                    DropdownMenu(actionsOpen,{actionsOpen=false}){
                        listOf<Pair<String,()->Unit>>("Zoom in" to {changeZoom(1.5,VionViewport.hitY)},"Zoom out" to {changeZoom(1/1.5,VionViewport.hitY)},"Reset zoom" to {stop();span=4f},"Import legacy chart" to {importSidecar.launch(arrayOf("application/json","text/plain","application/octet-stream"))},"Export legacy chart" to {exportSidecar.launch("Vion-"+difficulty.title+".json")},"Vion" to {stop();page=2}).forEach{(label,action)->DropdownMenuItem(text={Text(tr(label))},onClick={actionsOpen=false;action()})}
                    }
                }
            }
            if(spectrum)AnimatedVisibility(snapOpen,enter=fadeIn(tween(if(reduced)0 else 180)),exit=fadeOut(tween(if(reduced)0 else 180))){
                VionChoices(snapNames,snapOptions.indexOf(snap),tint){i->snap=snapOptions[i];snapOpen=false}
            }
            val model=state.map
            val accent=tint;val grid=Color.White.copy(alpha=.68f)
            val board=VionViewport(center.toDouble(),span.toDouble().coerceIn(1.0,8.0),duration)
            val timelineWidth=48.dp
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
            Canvas(Modifier.weight(1f).heightIn(min=160.dp).fillMaxWidth().clip(RoundedCornerShape(if(spectrum)0.dp else 8.dp)).background(face)
                .testTag("vion-board").semantics{
                    contentDescription="Four-lane chart editor";stateDescription=vionClock(center.toDouble())
                    customActions=listOf(
                        CustomAccessibilityAction("Select next tile") {model.notes.firstOrNull{it.time>center+.0001}?.let{seek(it.time);setSelection(setOf(it.id))}!=null},
                        CustomAccessibilityAction("Add tile at playhead") {if(ready&&!busy){if(tool in listOf("Select","Erase"))tool="Tap";place(0,center.toDouble());true}else false},
                        CustomAccessibilityAction("Delete selected tiles") {if(chosen.isEmpty()||busy)false else{deleteSelection();true}}
                    )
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
                        val base=max(10.dp.toPx(),(.225/n.speed.coerceAtLeast(.01)/board.span*size.height).toFloat())
                        val a=y(n.time)+base/2;val b=y(n.time+n.hold)-base/2
                        val x0=left+n.lane*laneW+1.dp.toPx();val w=(laneW-2.dp.toPx()).coerceAtLeast(1f)
                        if(n.bends.size<2){
                            drawRect(androidx.compose.ui.graphics.Brush.verticalGradient(if(n.hold>0)palette.longTile else palette.tile,b,a),Offset(x0,b),Size(w,(a-b).coerceAtLeast(1f)))
                            drawRect(Color.White.copy(alpha=.16f),Offset(x0,b),Size(w,1.5.dp.toPx()))
                            if(n.chord)drawRect(accent.copy(alpha=.85f),Offset(x0+1.dp.toPx(),a-4.dp.toPx()),Size((w-2.dp.toPx()).coerceAtLeast(1f),3.dp.toPx()))
                            if(n.id in chosen)drawRect(accent,Offset(x0+1.dp.toPx(),b+1.dp.toPx()),Size((w-2.dp.toPx()).coerceAtLeast(1f),(a-b-2.dp.toPx()).coerceAtLeast(1f)),style=Stroke(3.dp.toPx()))
                        }
                        else {
                            val points=n.bends.mapIndexed{i,v->Offset((x0+w/2+v*laneW).toFloat(),a+(b-a)*i/n.bends.lastIndex)}
                            val shape=Path().apply{
                                points.forEachIndexed{i,p->if(i==0)moveTo(p.x-w/2,p.y) else lineTo(p.x-w/2,p.y)}
                                points.asReversed().forEach{lineTo(it.x+w/2,it.y)};close()
                            }
                            val pink=palette.slide.first();val purple=palette.slide.last()
                            drawPath(shape,androidx.compose.ui.graphics.Brush.verticalGradient(listOf(pink,purple,pink,purple),b,a))
                            val trace=Path().apply{points.forEachIndexed{i,p->if(i==0)moveTo(p.x,p.y) else lineTo(p.x,p.y)}}
                            drawPath(trace,if(n.id in chosen)accent else Color.White.copy(alpha=.7f),style=Stroke(if(n.id in chosen)3.dp.toPx() else 1.6.dp.toPx()))
                            if(n.id in chosen)points.forEach{p->drawCircle(Color.White,4.dp.toPx(),p)}
                        }
                        if(n.id in chosen&&n.hold>0){
                            val handle=(x0+w/2+(n.bends.lastOrNull()?:0.0)*laneW).toFloat()
                            drawRoundRect(Color.White,Offset(handle-14.dp.toPx(),b-4.dp.toPx()),Size(28.dp.toPx(),8.dp.toPx()),androidx.compose.ui.geometry.CornerRadius(4.dp.toPx()))
                        }
                    }}
                    val playheadY=y(center.toDouble())
                    drawRect(accent,Offset(left,playheadY),Size((size.width-left).coerceAtLeast(1f),2.dp.toPx()))
                    drawText(ruler,vionClock(center.toDouble()),Offset(3.dp.toPx(),playheadY-13.dp.toPx()),
                        style=TextStyle(color=accent,fontSize=8.sp,fontFamily=FontFamily.Monospace,fontWeight=FontWeight.SemiBold))
                }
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
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
                Icon(if(issue==null)Icons.Default.CheckCircle else Icons.Default.Warning,null,Modifier.size(14.dp),tint=if(issue==null)Color(0xFF63DB84) else Color(0xFFFFA763))
                Text(tr(if(!ready)"Checking chart" else issue?:"Playable"),Modifier.weight(1f),color=Color.White,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(tr("%lld tiles").replace("%lld",model.notes.size.toString()),color=RhythmSpectrum.Quiet,fontSize=12.sp,maxLines=1)
                Text(tr(if(dirty)"Unsaved draft" else "Saved"),color=RhythmSpectrum.Quiet,fontSize=12.sp,maxLines=1)
            }
            Row(Modifier.fillMaxWidth().padding(top=4.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                val main=listOf("Select","Tap","Hold","Double tap","Slide","Zigzag","Erase")
                Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                    main.forEach{item->VionTool(item,tool==item,tint,spectrum){tool=item}}
                }
                Box{
                    val alternate=tool.takeUnless{it in main}?:"More"
                    VionTool(alternate,alternate!="More",tint,spectrum,48){overflowOpen=true}
                    DropdownMenu(overflowOpen,{overflowOpen=false}){
                        toolNames.filterNot{it in main}.forEach{item->DropdownMenuItem(text={Text(tr(item))},onClick={tool=item;overflowOpen=false})}
                        DropdownMenuItem(text={Text(tr(if(multi)"Single selection" else "Multiple selection"))},onClick={multi=!multi;tool="Select";overflowOpen=false})
                        DropdownMenuItem(text={Text(tr("Copy"))},enabled=chosen.isNotEmpty(),onClick={clip=model.notes.filter{it.id in chosen};overflowOpen=false})
                        DropdownMenuItem(text={Text(tr("Paste at playhead"))},enabled=clip.isNotEmpty()&&!busy,onClick={pasteSelection();overflowOpen=false})
                        DropdownMenuItem(text={Text(tr("Delete"))},enabled=chosen.isNotEmpty()&&!busy,onClick={deleteSelection();overflowOpen=false})
                        DropdownMenuItem(text={Text(tr("Hold")+" · "+"%.1f s".format(length))},onClick={length=if(length>=2f).4f else length+.2f;overflowOpen=false})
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
            RhythmSegments(Difficulty.entries.map{it.title},difficulty.ordinal,tint,height=48.dp,legacy=!spectrum,enabled=!busy){if(it!=difficulty.ordinal){stop();difficulty=Difficulty.entries[it]}}
            if(dirty)TextButton({confirmClear=1},enabled=!busy){Text(tr("Discard draft"))}
            if(saved!=null)TextButton({confirmClear=2},enabled=!busy){Text(tr("Clear saved custom chart"))}
            OutlinedButton({stop();onPlay(t,state.map.normalized())},enabled=issue==null && !busy){Text(tr("Play custom chart"))}
            OutlinedButton({export.launch(t.title.take(72).replace(Regex("[^\\p{L}\\p{N} -]"),"_")+".vion")},enabled=issue==null && ready && !busy){Text(tr("Export .vion"))}
            TextButton({importSidecar.launch(arrayOf("application/json","text/plain","application/octet-stream"))},enabled=ready&&!busy&&t.id.length==64){Text(tr("Import chart JSON"))}
            TextButton({exportSidecar.launch("Vion-"+difficulty.title+".json")},enabled=issue==null&&ready&&!busy&&t.id.length==64){Text(tr("Export chart JSON"))}
            Text(tr("Chart JSON contains no audio and is unsigned. It needs the matching local song and difficulty."),fontSize=12.sp)
            Text(tr("Only share music you have permission to distribute."),fontSize=12.sp)
        }
        if(message.isNotBlank())Text(tr(message),color=RhythmSpectrum.Quiet,fontSize=12.sp,maxLines=3,overflow=TextOverflow.Ellipsis)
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

private fun vionRate(rate:Float)=when(rate){.5f->"0.5×";.75f->"0.75×";else->"1×"}
@Composable private fun VionIcon(icon:ImageVector,label:String,enabled:Boolean,onClick:()->Unit,modifier:Modifier=Modifier,color:Color=Color.White){
    Box(modifier.size(44.dp).rhythmTap(enabled,tr(label),onClick=onClick),contentAlignment=Alignment.Center){Icon(icon,null,Modifier.size(18.dp),tint=color.copy(alpha=if(enabled)1f else .4f))}
}
@Composable private fun VionChoices(names:List<String>,selected:Int,accent:Color,onChoice:(Int)->Unit){
    Column(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface)){
        names.forEachIndexed{i,value->Row(Modifier.fillMaxWidth().height(44.dp).rhythmTap{onChoice(i)}.padding(horizontal=10.dp),verticalAlignment=Alignment.CenterVertically){
            Text(value,Modifier.weight(1f),color=if(i==selected)accent else Color.White,fontWeight=FontWeight.Bold,fontSize=12.sp)
            if(i==selected)Icon(Icons.Default.Check,null,Modifier.size(16.dp),tint=accent)
        }}
    }
}
@Composable private fun VionTool(item:String,selected:Boolean,accent:Color,spectrum:Boolean,width:Int=56,onClick:()->Unit){
    val glyph=when(item){"Select"->Icons.Default.CropFree;"Tap"->Icons.Default.TouchApp;"Hold","Double hold"->Icons.Default.DragHandle;
        "Double tap"->Icons.Default.ViewWeek;"Slide","Double slide"->Icons.Default.TrendingUp;"Zigzag","Double zigzag"->Icons.Default.Timeline;"Erase"->Icons.Default.Backspace;"Burst"->Icons.Default.Bolt;"Stream"->Icons.Default.Stream;else->Icons.Default.MoreHoriz}
    Box(Modifier.widthIn(min=width.dp).height(52.dp).rhythmTap(label=tr(item),onClick=onClick).background(if(selected)accent.copy(alpha=.23f) else Color.Transparent,RoundedCornerShape(if(spectrum)0.dp else 8.dp)),contentAlignment=Alignment.Center){
        Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(4.dp)){
            Icon(glyph,null,Modifier.size(20.dp),tint=Color.White);Text(tr(item),Modifier.padding(horizontal=4.dp),color=Color.White,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        if(selected)Box(Modifier.align(Alignment.BottomCenter).width(24.dp).height(2.dp).background(accent,RoundedCornerShape(1.dp)))
    }
}
