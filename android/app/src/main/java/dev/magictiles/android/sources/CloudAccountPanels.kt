package dev.magictiles.android.sources

import androidx.compose.runtime.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.*

@Composable internal fun FolderPanel(store:CloudStore,s:CloudSlot,onDone:()->Unit){
    var path by remember(s.id){mutableStateOf(emptyList<Pair<String,String>>())}
    var selected by remember(s.id){mutableStateOf(store.roots(s))}
    var values by remember{mutableStateOf(emptyList<CloudEntry>())};var notice by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    LaunchedEffect(s.id){val key=withContext(Dispatchers.IO){store.root(s)};path=listOf(key to s.name)}
    LaunchedEffect(path){if(path.isEmpty())return@LaunchedEffect;busy=true;notice="";try{values=withContext(Dispatchers.IO){store.children(s,path.last().first).filter{it.folder}.sortedBy{it.name.lowercase()}}}
        catch(e:Exception){values=emptyList();notice=e.message?:"Folder unavailable"}finally{busy=false}}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp)){
        item{Text("Music folders",style=MaterialTheme.typography.headlineSmall);Text(path.joinToString(" / "){it.second});Text("Select one or more folders; no selection means the whole source.")}
        if(notice.isNotEmpty())item{Text(notice)}
        if(busy)item{LinearProgressIndicator(Modifier.fillMaxWidth())}
        if(path.isNotEmpty())item{val key=path.last().first;Row{Checkbox(key in selected,{on->selected=if(on) selected+key else selected-key});Text("Use this folder")}}
        if(path.size>1)item{TextButton(onClick={path=path.dropLast(1)}){Text("Parent folder")}}
        items(values,key={it.key}){a->Row{Checkbox(a.key in selected,{on->selected=if(on)selected+a.key else selected-a.key});TextButton(onClick={path=path+(a.key to a.name)}){Text(a.name+" ›")}}}
        item{Button(onClick={store.setRoots(s,selected);onDone()}){Text("Save folder selection")}}
    }
}

@Composable internal fun RemoteBackupPanel(store:CloudStore,s:CloudSlot,grant:()->Unit,restoreOnly:Boolean=false){
    val scope=rememberCoroutineScope()
    var write by remember(s.id){mutableStateOf(store.flag(s,"write"))}
    var auto by remember(s.id){mutableStateOf(store.flag(s,"autoBackup"))};var sync by remember(s.id){mutableStateOf(store.flag(s,"sync"))}
    var include by remember{mutableStateOf(false)};var notice by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    var versions by remember{mutableStateOf(emptyList<CloudEntry>())};var preview by remember{mutableStateOf<Pair<String,SpectrumBackup.Prepared>?>(null)};var confirmSync by remember{mutableStateOf(false)}
    var task by remember{mutableStateOf<Job?>(null)}
    fun run(block:suspend ()->Unit){if(busy)return;busy=true;notice="";task=scope.launch{try{block()}catch(e:CancellationException){notice="Cancelled"}catch(e:Exception){notice=e.message?:"Source unavailable"}finally{busy=false}}}
    DisposableEffect(s.id){onDispose{preview?.second?.close()}}
    fun preflight(v:CloudEntry)=run {
        notice="Fetching and verifying backup…"
        val file=CloudTransfers.fetch(store,s,v)
        try {
            preview=v.name to file.inputStream().use{SpectrumBackup.prepare(store.appContext,it)}
            notice=""
        } finally {file.delete()}
    }
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=32.dp)){
        item{Text(s.name,style=MaterialTheme.typography.headlineSmall);Text("Backups are not encrypted. Only use a private folder or account. Originals on the provider are never changed.")}
        if(notice.isNotBlank())item{Text(notice)}
        if(busy)item{LinearProgressIndicator(Modifier.fillMaxWidth());TextButton(onClick={task?.cancel()}){Text("Cancel")}}
        if(!restoreOnly)item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(write,{if(it)grant()else{store.disableWrite(s);write=false;auto=false;sync=false}},enabled=!busy);Text(" Allow backup writes")}}
        if(write&&!restoreOnly){
            item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(include,{include=it},enabled=!busy);Text(" Include audio in manual backups")}}
            item{Button(enabled=!busy,onClick={run{CloudTransfers.backup(store,s,include);notice="Backup saved on device and in "+s.name}}){Text("Save backup here")}}
            item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(auto,{auto=it;store.setFlag(s,"autoBackup",it)});Text(" Automatic metadata backups")}}
            item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(sync,{if(it)confirmSync=true else{sync=false;store.setFlag(s,"sync",false)}});Text(" Android device sync")}}
            if(sync)item{Button(enabled=!busy,onClick={run{val n=CloudSync.synchronize(store,s);notice="Sync complete · $n remote changes"}}){Text("Sync now")}}
        }
        item{SourceAction("Cloud versions",SourceGlyph.BACKUP,!busy){run{
            versions=CloudTransfers.versions(store,s);notice="${versions.size} backups"
            CloudActivityLog.add(store.appContext,CloudOperation.Browse,CloudOutcome.Done)
        }}}
        if(restoreOnly)item{SourceLabel("Reading an existing backup does not grant writes or configure sync.",13,color=SourceOfflineMuted)}
        items(versions,key={it.key}){v->TextButton(enabled=!busy,onClick={preflight(v)}){Text(v.name)}}
    }
    preview?.let{(name,ready)->
        fun close(){preview=null;ready.close()}
        AlertDialog(onDismissRequest={close()},title={Text("Merge verified remote backup?")},
            text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){Text(name);Text(ready.preview.summary())
                Text("A safety version including local audio and game attempts is saved on this device before anything is changed.")}},
            confirmButton={TextButton(onClick={preview=null;run {
                ready.use {
                    val safety=SpectrumBackup.save(store.appContext,true,"Safety",includeStats=true)
                    try {val n=it.apply(store.appContext);CloudActivityLog.add(store.appContext,CloudOperation.Merge,CloudOutcome.Done);notice="Remote backup merged · $n track records. Recovery: ${safety.name}"}
                    catch(_:CancellationException){notice="Restore interrupted. Recovery version retained: ${safety.name}"}
                    catch(e:Exception){notice="Restore did not complete. Recovery version retained: ${safety.name}. ${e.localizedMessage.orEmpty()}"}
                }
            }}){Text("Merge")}},dismissButton={TextButton(onClick={close()}){Text("Cancel")}})
    }
    if(confirmSync)AlertDialog(onDismissRequest={confirmSync=false},title={Text("Sync this library through "+s.name+"?")},text={Text("Metadata, favorite changes and playlist edits or removals will be shared with other Android devices using this private destination. No account credentials or song audio are synced. Runs while the app is active.")},
        confirmButton={TextButton(onClick={confirmSync=false;sync=true;store.setFlag(s,"sync",true)}){Text("Enable sync")}},dismissButton={TextButton(onClick={confirmSync=false}){Text("Cancel")}})
}

/** Foreground-only maintenance: no boot receiver, hidden login, account enumeration or acquiescent writes. */
@Composable fun SourceMaintenance(){
    val c=LocalContext.current.applicationContext;val owner=LocalLifecycleOwner.current
    LaunchedEffect(owner){owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED){
        delay(4000)
        val store=CloudStore.get(c)
        while(isActive){withContext(Dispatchers.IO){
            for(s in store.slots()){
                ensureActive()
                fun recordError(e:Exception){if(e is CancellationException)throw e;store.setProblem(s,e.message?:"Cloud check failed")}
                if(store.flag(s,"autoScan")&&store.due(s,"scan",15*60*1000)){try{store.scan(s){};store.setProblem(s,"")}catch(e:Exception){recordError(e)}finally{store.checked(s,"scan")}}
                if(store.flag(s,"write")&&store.flag(s,"sync")&&store.due(s,"sync",15*60*1000)){try{CloudSync.synchronize(store,s);store.setProblem(s,"")}catch(e:Exception){recordError(e)}finally{store.checked(s,"sync")}}
                if(store.flag(s,"write")&&store.flag(s,"autoBackup")&&store.due(s,"backup",6*60*60*1000)){
                    try{CloudTransfers.backup(store,s,false,true);store.setProblem(s,"")}catch(e:Exception){recordError(e)}finally{store.checked(s,"backup")}
                }
            }
        };delay(60_000)}
    }}
}
