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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.model.Track
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.*
import kotlin.math.*
import java.util.Locale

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
@Composable private fun Studio(t:Track,onBack:()->Unit,onPlay:(Track,List<Tile>)->Unit) {
    val context=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{LibraryStore.get(context)}
    var difficulty by rememberSaveable(t.id){mutableStateOf(Difficulty.NORMAL)}
    var page by rememberSaveable{mutableIntStateOf(0)}
    var tool by rememberSaveable{mutableStateOf("Tap")};var chosen by remember{mutableStateOf<Set<Int>>(emptySet())}
    var multi by rememberSaveable{mutableStateOf(false)};var clip by remember{mutableStateOf(emptyList<Tile>())}
    val duration=max(.001,t.durationMs/1000.0)
    var center by rememberSaveable(t.id){mutableFloatStateOf(0f)};var span by rememberSaveable{mutableFloatStateOf(5f)}
    var snap by rememberSaveable{mutableIntStateOf(8)};var length by rememberSaveable{mutableFloatStateOf(.7f)}
    var state by remember(t.id,difficulty){mutableStateOf(EditState(StudioMap(difficulty,emptyList()),""))}
    var ready by remember(t.id,difficulty){mutableStateOf(false)}
    val undo=remember(t.id,difficulty){ArrayDeque<EditState>()};val redo=remember(t.id,difficulty){ArrayDeque<EditState>()}
    var message by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    var preview by remember{mutableStateOf<MediaPlayer?>(null)}
    var previewing by remember{mutableStateOf(false)}
    var bpmText by rememberSaveable{mutableStateOf("120")}
    var confirmGenerate by remember{mutableStateOf(false)}
    fun stop(){preview?.release();preview=null;previewing=false}
    DisposableEffect(t.id){onDispose{preview?.release()}}
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle){val obs=androidx.lifecycle.LifecycleEventObserver{_,e->if(e==androidx.lifecycle.Lifecycle.Event.ON_STOP) stop()}
        lifecycle.addObserver(obs);onDispose{lifecycle.removeObserver(obs)}}
    LaunchedEffect(previewing){while(previewing){center=(preview?.currentPosition?:0)/1000f;delay(100)}}
    fun seek(time:Double){center=time.coerceIn(0.0,duration).toFloat();preview?.seekTo((center*1000).toInt())}
    fun edit(m:StudioMap=state.map,lyrics:String=state.lyrics,notesChanged:Boolean=true){
        if(!ready)return
        undo.addLast(state);if(undo.size>100)undo.removeFirst();redo.clear()
        val updated=if(notesChanged)m.copy(edits=m.edits?.let{(it+1).coerceAtMost(1000000001)},edited=true) else m
        state=EditState(updated,lyrics);message=""
    }
    LaunchedEffect(t.id,difficulty){
        ready=false;chosen=emptySet()
        try{
            val d=withContext(Dispatchers.IO){VionDocuments.load(context,t,difficulty,true)?:VionDocuments.load(context,t,difficulty,false)}
            state=if(d!=null)EditState(d.first,d.second) else EditState(StudioMap(difficulty,emptyList()),store.lyrics(t.id).orEmpty())
        } catch(e:Exception){message=e.localizedMessage?:"Could not recover draft"}
        ready=true
    }
    // Snapshot synchronously on disposal so a rapid back/difficulty change does not lose a pending edit.
    val latest by rememberUpdatedState(state);val loaded by rememberUpdatedState(ready)
    DisposableEffect(t.id,difficulty){onDispose{if(loaded)runCatching{VionDocuments.save(context,t,latest.map,latest.lyrics,true)}}}
    LaunchedEffect(state,ready){if(ready){delay(1200);try{withContext(Dispatchers.IO){VionDocuments.save(context,t,state.map,state.lyrics,true)}}
        catch(e:Exception){message=e.localizedMessage?:"Draft not saved"}}}
    fun noteAt(lane:Int,time:Double):Tile? = state.map.notes.filter{it.lane==lane && time>=it.time-span*.045 && time <= it.time+it.hold+span*.045}
        .minByOrNull{abs(it.time-time)}
    fun place(lane:Int,raw:Double){
        val m=state.map;val at=m.snap(raw.coerceIn(0.0,duration),snap,bpmText.toDoubleOrNull()?:120.0).coerceIn(0.0,duration)
        val old=noteAt(lane,raw)
        when(tool){
            "Select"->{chosen=if(old==null)emptySet() else if(multi && old.id in chosen)chosen-old.id else if(multi)chosen+old.id else setOf(old.id);return}
            "Erase"->{if(old!=null)edit(m.copy(notes=m.notes.filter{it.id!=old.id}));return}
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
        edit(m.copy(notes=m.notes+added));chosen=added.map{it.id}.toSet()
    }
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")){uri->
        if(uri!=null)scope.launch{busy=true;try{
            val maps=withContext(Dispatchers.IO){Difficulty.entries.mapNotNull{if(it==difficulty)state.map else VionDocuments.load(context,t,it,false)?.first}}
            VionDocuments.export(context,t,maps,state.lyrics,uri);message="Vion file saved."
        }catch(e:Exception){message=e.localizedMessage?:"Export failed"}finally{busy=false}}
    }
    val importLrc=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null)scope.launch{try{
            val lyrics=withContext(Dispatchers.IO){requireNotNull(context.contentResolver.openInputStream(uri)).bufferedReader().use{r->
                val out=StringBuilder();val buf=CharArray(4096);while(true){val n=r.read(buf);if(n<0)break;require(out.length+n<=1000000);out.append(buf,0,n)};out.toString()}}
            edit(lyrics=lyrics,notesChanged=false)
        }catch(e:Exception){message=e.localizedMessage?:"Lyrics import failed"}}
    }
    val issue=remember(state.map,duration){state.map.issue(duration)}
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().padding(horizontal=12.dp),verticalArrangement=Arrangement.spacedBy(5.dp)) {
        Row(verticalAlignment=Alignment.CenterVertically){Column(Modifier.weight(1f)){Text("VION STUDIO",fontWeight=FontWeight.Black,fontSize=20.sp);Text(t.title,maxLines=1,fontSize=12.sp)}
            TextButton(onBack){Text(tr("Close"))}}
        Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
            listOf("Chart","Lyrics","Export").forEachIndexed{i,label->FilterChip(page==i,{page=i},label={Text(tr(label))})}
            Difficulty.entries.forEach{d->FilterChip(difficulty==d,{difficulty=d},label={Text(tr(d.title))})}
        }
        if(busy || !ready)LinearProgressIndicator(Modifier.fillMaxWidth())
        if(message.isNotBlank())Text(message,color=MaterialTheme.colorScheme.primary,maxLines=3)
        if(page==0){
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                toolNames.forEach{label->FilterChip(tool==label,{tool=label},label={Text(tr(label))})}
            }
            val model=state.map;var dragStart by remember{mutableStateOf<Pair<Int,Double>?>(null)}
            val accent=MaterialTheme.colorScheme.primary
            val latestPlace by rememberUpdatedState(::place)
            val latestDrag by rememberUpdatedState<(Int,Double,Int,Double)->Unit>{lane,time,toLane,toTime->
                val n=noteAt(lane,time)
                if(tool=="Select" && n!=null){val selected=if(n.id in chosen)chosen else setOf(n.id)
                    val shift=toLane-lane;val dt=state.map.snap(toTime-time,snap,bpmText.toDoubleOrNull()?:120.0)
                    edit(state.map.copy(notes=state.map.notes.map{if(it.id in selected)it.copy(time=(it.time+dt).coerceIn(0.0,max(0.0,duration-it.hold)),lane=(it.lane+shift).coerceIn(0,3))else it}))
                    chosen=selected
                } else seek(center+time-toTime)
            }
            Canvas(Modifier.weight(1f).fillMaxWidth().background(Color(0xff141820)).semantics{contentDescription="Four-lane chart editor"}
                .pointerInput(span,center,ready){if(ready)detectTapGestures{pt->latestPlace((pt.x/size.width*4).toInt().coerceIn(0,3),center+span*(1.0-pt.y/size.height))}}
                .pointerInput(span,center,ready){if(ready){
                    var last=Offset.Zero
                    detectDragGestures(onDragStart={p->dragStart=(p.x/size.width*4).toInt().coerceIn(0,3) to (center+span*(1.0-p.y/size.height));last=p},
                        onDragEnd={dragStart?.let{(l,s)->latestDrag(l,s,(last.x/size.width*4).toInt().coerceIn(0,3),center+span*(1.0-last.y/size.height))};dragStart=null},
                        onDragCancel={dragStart=null}){c,_->last=c.position;c.consume()}
                }}) {
                val laneW=size.width/4
                repeat(5){drawLine(Color.DarkGray,Offset(laneW*it,0f),Offset(laneW*it,size.height),1.5f)}
                fun y(time:Double)=(size.height*(1-(time-center)/span)).toFloat()
                for(i in 0..8){val y=size.height*i/8f;drawLine(Color.DarkGray,Offset(0f,y),Offset(size.width,y))}
                model.notes.forEach{n->if(n.time<=center+span && n.time+n.hold>=center-span*.04){
                    val a=y(n.time);val b=minOf(a-8.dp.toPx(),y(n.time+n.hold))
                    val path=Path();val offsets=n.bends.ifEmpty{listOf(0.0,0.0)}
                    offsets.forEachIndexed{i,v->val x=((n.lane+.5+v)*laneW).toFloat();val py=a+(b-a)*i/(offsets.size-1)
                        if(i==0)path.moveTo(x,py)else path.lineTo(x,py)}
                    drawPath(path,if(n.id in chosen)Color.White else accent,style=Stroke(laneW*.72f))
                }}
            }
            Row(Modifier.horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
                TextButton({if(undo.isNotEmpty()){redo.addLast(state);state=undo.removeLast();chosen=emptySet()}},enabled=undo.isNotEmpty()){Text(tr("Undo"))}
                TextButton({if(redo.isNotEmpty()){undo.addLast(state);state=redo.removeLast();chosen=emptySet()}},enabled=redo.isNotEmpty()){Text(tr("Redo"))}
                FilterChip(multi,{multi=!multi},label={Text(tr("Multi-select"))})
                TextButton({clip=state.map.notes.filter{it.id in chosen}},enabled=chosen.isNotEmpty()){Text(tr("Copy"))}
                TextButton({val min=clip.minOf{it.time};var id=state.map.notes.maxOfOrNull{it.id}?:-1
                    edit(state.map.copy(notes=state.map.notes+clip.map{it.copy(id=++id,time=center+it.time-min)}))},enabled=clip.isNotEmpty()){Text(tr("Paste"))}
                TextButton({edit(state.map.copy(notes=state.map.notes.filterNot{it.id in chosen}));chosen=emptySet()},enabled=chosen.isNotEmpty()){Text(tr("Delete"))}
                TextButton({span=(span*.72f).coerceAtLeast(.75f)}){Text("＋")}
                TextButton({span=(span*1.38f).coerceAtMost(45f)}){Text("−")}
                TextButton({snap=listOf(0,4,8,16,32).let{it[(it.indexOf(snap)+1)%it.size]}}){Text("Snap: $snap")}
                TextButton({length=if(length>=2f).4f else length+.2f}){Text("Hold: %.1f".format(length))}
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
            TextButton({confirmGenerate=true},enabled=!busy){Text(tr("Generate chart"))}
            Button({scope.launch{try{withContext(Dispatchers.IO){VionDocuments.save(context,t,state.map,state.lyrics,false)};store.setLyrics(t.id,state.lyrics);message="Chart saved."}catch(e:Exception){message=e.localizedMessage?:"Could not save chart"}}},
                enabled=issue==null && ready && !busy){Text(tr("Save chart"))}
            OutlinedButton({stop();onPlay(t,state.map.normalized())},enabled=issue==null && !busy){Text(tr("Play custom chart"))}
            OutlinedButton({export.launch(t.title.take(72).replace(Regex("[^\\p{L}\\p{N} -]"),"_")+".vion")},enabled=issue==null && ready && !busy){Text(tr("Export .vion"))}
            Text(tr("Only share music you have permission to distribute."),fontSize=12.sp)
        }
        Row(verticalAlignment=Alignment.CenterVertically){
            TextButton({if(previewing)stop() else try {
                val p=MediaPlayer();preview=p;p.setDataSource(context,Uri.parse(t.uri));p.setOnPreparedListener{it.seekTo((center*1000).toInt());it.start();previewing=true}
                p.setOnCompletionListener{stop()};p.setOnErrorListener{_,_,_->stop();message="Audio preview failed";true};p.prepareAsync()
            }catch(e:Exception){stop();message=e.localizedMessage?:"Audio preview failed"}},enabled=!busy && (preview==null || previewing)){Text(if(previewing)"Ⅱ" else "▶")}
            Text(String.format(Locale.ROOT,"%d:%05.2f",center.toInt()/60,center%60),fontSize=12.sp)
            Slider(center.coerceIn(0f,duration.toFloat()),{seek(it.toDouble())},valueRange=0f..duration.toFloat(),modifier=Modifier.weight(1f))
        }
    }
    if(confirmGenerate)AlertDialog(onDismissRequest={confirmGenerate=false},title={Text(tr("Generate chart"))},text={Text(tr("Replace the current draft with the generated chart?"))},
        confirmButton={TextButton({confirmGenerate=false;scope.launch{
            busy=true;try{val a=AdaptiveAudio.analyze(context,Uri.parse(t.uri)){};val notes=AdaptiveChart.generate(a.attacks,a.duration,difficulty)
                check(notes.isNotEmpty()){"No playable notes"};edit(StudioMap(difficulty,notes,origin="generated",engine="Adaptive"),notesChanged=false)
                a.bpm?.let{bpmText=it.toString()}
            }catch(e:Exception){message=e.localizedMessage?:"Analysis failed"}finally{busy=false}
        }}){Text(tr("Generate"))}},dismissButton={TextButton({confirmGenerate=false}){Text(tr("Cancel"))}})
}
