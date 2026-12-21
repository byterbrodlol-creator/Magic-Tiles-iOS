package dev.magictiles.android.sources

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import java.io.File

@Composable internal fun BackupPanel(){
    val c=LocalContext.current;val scope=rememberCoroutineScope()
    var versions by remember{mutableStateOf(emptyList<File>())};var withAudio by remember{mutableStateOf(false)};var withStats by remember{mutableStateOf(false)};var notice by remember{mutableStateOf("")}
    var busy by remember{mutableStateOf(false)};var work by remember{mutableStateOf<Job?>(null)}
    var preview by remember{mutableStateOf<SpectrumBackup.Prepared?>(null)}
    var sourceName by remember{mutableStateOf("")}
    DisposableEffect(Unit){onDispose{preview?.close()}}
    fun run(block:suspend ()->Unit){if(busy)return;busy=true;work=scope.launch{try{block()}catch(e:CancellationException){notice="Cancelled"}catch(e:Exception){notice=e.message?:"Backup operation failed"}finally{busy=false;versions=SpectrumBackup.versions(c)}}}
    LaunchedEffect(Unit){versions=withContext(Dispatchers.IO){SpectrumBackup.versions(c)}}
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")){uri->if(uri!=null)run{
        withContext(Dispatchers.IO){val f=File.createTempFile("spectrum-",".part",c.cacheDir)
            try{SpectrumBackup.export(c,f,withAudio,withStats);c.contentResolver.openOutputStream(uri,"wt")?.use{out->f.inputStream().use{it.copyTo(out)}}?:error("Could not write destination")}finally{f.delete()}}
        notice="Export complete"
    }}
    fun preflight(uri:Uri,name:String)=run {
        notice="Verifying backup and files…"
        preview=withContext(Dispatchers.IO){c.contentResolver.openInputStream(uri)?.use{SpectrumBackup.prepare(c,it)}?:error("Could not read the backup")}
        sourceName=name;notice=""
    }
    val pick=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->if(uri!=null)preflight(uri,"Backup from Files")}
    LazyColumn(contentPadding=PaddingValues(bottom=32.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        item{Text("Spectrum backups",style=MaterialTheme.typography.headlineMedium);Text("Back up local tracks, playlists, album collections, covers, lyrics, custom charts and themes. Weekly listening history uses its own ZIP in Settings. Archives are not encrypted.")}
        if(notice.isNotEmpty())item{Text(notice)}
        item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(withAudio,{withAudio=it},enabled=!busy);Text(" Include local audio")}}
        item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(withStats,{withStats=it},enabled=!busy);Text(" Include local game history")}}
        if(busy)item{LinearProgressIndicator(Modifier.fillMaxWidth());TextButton(onClick={work?.cancel()}){Text("Cancel")}}
        item{Button(onClick={run{SpectrumBackup.save(c,withAudio,includeStats=withStats);notice="Saved on this device"}},enabled=!busy){Text("Save a version")}}
        item{OutlinedButton(onClick={export.launch("MagicTiles.spectrum")},enabled=!busy){Text("Export with Files")}}
        item{OutlinedButton(onClick={pick.launch(arrayOf("*/*"))},enabled=!busy){Text("Restore from Files")}}
        items(versions,key={it.name}){f->OutlinedCard(onClick={preflight(Uri.fromFile(f),f.name)},modifier=Modifier.fillMaxWidth()){Column(Modifier.padding(12.dp)){Text(f.name);Text("${f.length()/1024} KiB",style=MaterialTheme.typography.bodySmall)}}}
    }
    preview?.let{ready->
        fun close(){preview=null;ready.close()}
        AlertDialog(onDismissRequest={close()},title={Text("Merge verified backup?")},
            text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
                Text(sourceName);Text(ready.preview.summary())
                Text("A safety version including local audio and game attempts is saved first. Extra tracks and playlists are not deleted.")
            }},confirmButton={TextButton(onClick={preview=null;run{
                ready.use {
                    val safety=SpectrumBackup.save(c,true,"Safety",includeStats=true)
                    try {
                        val count=it.apply(c);notice="Backup merged · $count track records. Recovery: ${safety.name}"
                    }catch(_:CancellationException){notice="Restore interrupted. Recovery version retained: ${safety.name}"}
                    catch(e:Exception){notice="Restore did not complete. Recovery version retained: ${safety.name}. ${e.localizedMessage.orEmpty()}"}
                }
            }}){Text("Merge")}},dismissButton={TextButton(onClick={close()}){Text("Cancel")}})
    }

}

@Composable internal fun CachePanel(){
    val c=LocalContext.current;val cache=remember{CloudCache(c)};val scope=rememberCoroutineScope()
    var used by remember{mutableLongStateOf(0)};var budget by remember{mutableIntStateOf(cache.limitMiB)};var custom by remember{mutableStateOf("")}
    LaunchedEffect(Unit){used=withContext(Dispatchers.IO){cache.used()}}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp)){
        item{Text("Streaming and cache",style=MaterialTheme.typography.headlineMedium);Text("Temporary audio: ${used/1048576} MiB. Offline pins are stored separately and survive cache cleanup.")}
        item{Text("Cache budget · $budget MiB")};items(listOf(512,1024,2048,5120)){n->OutlinedButton(onClick={scope.launch{withContext(Dispatchers.IO){cache.setLimitMiB(n)};budget=n;used=cache.used()}}){Text(if(n==512)"512 MiB" else "${n/1024} GiB")}}
        item{OutlinedTextField(custom,{custom=it},label={Text("Custom MiB (16–16384)")},singleLine=true);TextButton(enabled=custom.toIntOrNull() in 16..16384,onClick={scope.launch{val n=custom.toInt();withContext(Dispatchers.IO){cache.setLimitMiB(n)};budget=n;used=cache.used()}}){Text("Apply")}}
        item{TextButton(onClick={scope.launch{withContext(Dispatchers.IO){cache.clear()};used=cache.used()}}){Text("Clear temporary cache")}}
    }
}
