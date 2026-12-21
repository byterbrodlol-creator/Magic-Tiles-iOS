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
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.background
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.*
import java.io.File

@Composable internal fun BackupPanel(restoreOnly:Boolean=false,sources:List<CloudSlot> = emptyList(),onRemote:(CloudSlot)->Unit={}){
    val c=LocalContext.current;val scope=rememberCoroutineScope()
    var versions by remember{mutableStateOf(emptyList<File>())};var withAudio by remember{mutableStateOf(false)};var withStats by remember{mutableStateOf(false)};var notice by remember{mutableStateOf("")}
    var busy by remember{mutableStateOf(false)};var work by remember{mutableStateOf<Job?>(null)}
    var preview by remember{mutableStateOf<SpectrumBackup.Prepared?>(null)}
    var sourceName by remember{mutableStateOf("")}
    DisposableEffect(Unit){onDispose{preview?.close()}}
    fun run(operation:CloudOperation?=null,block:suspend ()->Unit){
        if(busy)return
        busy=true
        work=scope.launch{
            fun log(outcome:CloudOutcome){operation?.let{CloudActivityLog.add(c,it,outcome)}}
            try{block();log(CloudOutcome.Done)}
            catch(e:CancellationException){log(CloudOutcome.Cancelled);notice="Cancelled";throw e}
            catch(e:Exception){log(CloudOutcome.Failed);notice=e.message?:"Backup operation failed"}
            finally{busy=false;versions=SpectrumBackup.versions(c)}
        }
    }
    LaunchedEffect(Unit){versions=withContext(Dispatchers.IO){SpectrumBackup.versions(c)}}
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")){uri->if(uri!=null)run(CloudOperation.Export){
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
    LazyColumn(contentPadding=PaddingValues(top=16.dp,bottom=32.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
        if(notice.isNotEmpty())item{SourceLabel(notice,13,color=sourceAccent(cloud=true))}
        if(busy)item{SourceTransferRail(sourceAccent(cloud=true),null);TextButton(onClick={work?.cancel()}){Text(tr("Cancel"))}}
        if(!restoreOnly){
            item{SourceHeading("Spectrum Backup")}
            item{SourceLabel("Back up local tracks, playlists, album collections, covers, lyrics, custom charts and themes. Weekly listening history uses its own ZIP in Settings. Archives are not encrypted.",13,color=Color.White.copy(alpha=.6f))}
            item{SourceSwitch("Cloud statistics",withStats,!busy){withStats=it}}
            item{SourceSwitch("Cloud local audio",withAudio,!busy){withAudio=it}}
            item{SourceAction("Cloud export",SourceGlyph.BACKUP,!busy){export.launch("MagicTiles.spectrum")}}
            item{SourceHeading("Cloud destinations")}
            item{SourceLabel("Cloud backups stored here are kept on this device. Choose a connected source for remote backups.",13,color=Color.White.copy(alpha=.6f))}
            item{SourceAction("Cloud save now",SourceGlyph.BACKUP,!busy){run(CloudOperation.Save){
                SpectrumBackup.save(c,withAudio,includeStats=withStats);notice="Saved on this device"
            }}}
        }else{
            item{SourceAction("Cloud import",SourceGlyph.RESTORE,!busy){pick.launch(arrayOf("*/*"))}}
            item{SourceLabel(tr("Cloud merge explanation"),13,color=SourceOfflineMuted)}
            item{SourceHeading("Cloud on device")}
            if(versions.isEmpty()&&!busy)item{SourceLabel(tr("Cloud no versions"),13,color=SourceOfflineMuted)}
            items(versions,key={it.name}){f->SourceCloudRow(f.name,"${f.length()/1024} KiB",SourceGlyph.BACKUP,
                onClick=if(busy)null else { {preflight(Uri.fromFile(f),f.name)} })}
            if(sources.isNotEmpty())item{SourceHeading("Cloud destinations")}
            items(sources,key={it.id}){source->SourceCloudRow(source.name,source.kind,sourceProviderGlyph(source.kind),
                sourceProviderLogo(source.kind),onClick=if(busy)null else { {onRemote(source)} })}
        }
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
                        val count=it.apply(c);CloudActivityLog.add(c,CloudOperation.Merge,CloudOutcome.Done);notice="Backup merged · $count track records. Recovery: ${safety.name}"
                    }catch(e:CancellationException){CloudActivityLog.add(c,CloudOperation.Merge,CloudOutcome.Cancelled);notice="Restore interrupted. Recovery version retained: ${safety.name}";throw e}
                    catch(e:Exception){CloudActivityLog.add(c,CloudOperation.Merge,CloudOutcome.Failed);notice="Restore did not complete. Recovery version retained: ${safety.name}. ${e.localizedMessage.orEmpty()}"}
                }
            }}){Text("Merge")}},dismissButton={TextButton(onClick={close()}){Text("Cancel")}})
    }

}

@Composable internal fun CachePanel(){
    val c=LocalContext.current;val cache=remember{CloudCache(c)};val scope=rememberCoroutineScope()
    var used by remember{mutableLongStateOf(0)};var pinned by remember{mutableLongStateOf(0)}
    var budget by remember{mutableIntStateOf(cache.limitMiB)};var custom by remember{mutableStateOf(cache.limitMiB.toString())}
    val limits=remember{listOf(512,1024,2048,5120)}
    var customOpen by remember{mutableStateOf(cache.limitMiB !in limits)}
    var busy by remember{mutableStateOf(false)}
    val accent=sourceAccent(cloud=true)
    suspend fun refresh(){
        val space=withContext(Dispatchers.IO){
            cache.used() to File(c.noBackupFilesDir,"cloud-pins").listFiles().orEmpty().filter{it.isFile&&!it.name.endsWith(".part")}.sumOf{it.length()}
        }
        used=space.first;pinned=space.second
    }
    LaunchedEffect(Unit){refresh()}
    fun limit(n:Int){
        scope.launch{withContext(Dispatchers.IO){cache.setLimitMiB(n)};budget=n;custom=n.toString();refresh()}
    }
    LazyColumn(verticalArrangement=Arrangement.spacedBy(10.dp),contentPadding=PaddingValues(top=16.dp,bottom=32.dp)){
        item{SourceHeading("Cloud cache size")}
        item{SourceCacheSegments(listOf("512 MB","1 GB","2 GB","5 GB","Custom"),
            if(customOpen)4 else limits.indexOf(budget).coerceIn(0,4)){i->
            customOpen=i==4
            if(i in limits.indices)limit(limits[i])
        }}
        if(customOpen)item{Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
            SourceField(custom,{custom=it.filter(Char::isDigit).take(5)},"MB",Modifier.weight(1f),options=KeyboardOptions(keyboardType=KeyboardType.Number))
            TextButton(enabled=custom.toIntOrNull() in 16..16384,onClick={custom.toIntOrNull()?.let(::limit)}){Text("Apply",color=accent)}
        }}
        item{CacheSizeRow("Cloud temporary",used,accent)}
        item{CacheSizeRow("Cloud pinned",pinned,accent)}
        item{SourceAction("Cloud clear cache",SourceGlyph.CACHE,!busy){scope.launch{
            busy=true
            try{withContext(Dispatchers.IO){cache.clear()};refresh()}finally{busy=false}
        }}}
        item{SourceLabel("Temporary audio is disposable. Offline copies remain on the device until you release them.",13,color=Color.White.copy(alpha=.6f))}
    }
}

@Composable private fun CacheSizeRow(label:String,bytes:Long,accent:Color){
    Row(Modifier.fillMaxWidth().background(SourceSurface).padding(12.dp),verticalAlignment=Alignment.CenterVertically){
        SourceLabel(dev.magictiles.android.settings.tr(label),17,Modifier.weight(1f))
        SourceLabel(android.text.format.Formatter.formatShortFileSize(LocalContext.current,bytes),17,color=accent)
    }
}
