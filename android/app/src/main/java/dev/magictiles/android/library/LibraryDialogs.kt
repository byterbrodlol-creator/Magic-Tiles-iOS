package dev.magictiles.android.library

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Track

@Composable internal fun LibraryDialog(action:String,id:String,store:LibraryStore,tracks:Map<String,Track>,lists:List<LibraryPlaylist>,folders:List<PlaylistFolder>,
                                        selected:LibraryPlaylist?,perform:(suspend ()->Unit)->Unit,close:()->Unit){
    val l=libraryLabels()
    val isFolder=id.startsWith("folder:")
    val target=id.substringAfter(':').toLongOrNull()
    val list=if(!isFolder)lists.firstOrNull{it.id==target} else null
    val folder=if(isFolder)folders.firstOrNull{it.id==target} else null
    fun run(block:suspend ()->Unit){close();perform(block)}
    var name by remember(action,id){mutableStateOf(if(action=="Rename")(list?.name?:folder?.name.orEmpty()) else "")}
    val t=tracks[id]
    when(action){
        "New playlist","New folder","Rename" -> AlertDialog(onDismissRequest=close,title={Text(l(action))},text={
            OutlinedTextField(name,{name=it},singleLine=true,label={Text(l("Name"))})
        },confirmButton={TextButton(enabled=name.isNotBlank(),onClick={run{
            when(action){"New playlist"->{val x=store.savePlaylist(name,emptyList());if(target!=null)store.movePlaylist(x,target)}
                "New folder"->store.newFolder(name,target)
                else->if(target!=null){if(isFolder)store.renameFolder(target,name) else store.renamePlaylist(target,name)}}
            Unit
        }}){Text(l("Save"))}},dismissButton={TextButton(onClick=close){Text(l("Cancel"))}})
        "Delete","Delete song" -> AlertDialog(onDismissRequest=close,title={Text(l(if(action=="Delete song")"Delete song?" else "Delete?"))},
            text={Text(if(action=="Delete song")"${t?.title.orEmpty()}\n${l("Only the imported copy is deleted. Your original file is kept.")}" else if(isFolder)l("Playlists and subfolders will be moved up one level.") else l("The songs stay in your library."))},
            confirmButton={TextButton(onClick={run{if(action=="Delete song")store.deleteTrack(id) else if(target!=null){if(isFolder)store.deleteFolder(target) else store.deletePlaylist(target)}}}){Text(l("Delete"))}},
            dismissButton={TextButton(onClick=close){Text(l("Cancel"))}})
        "Move"->{
            val byId=folders.associateBy{it.id}
            fun acceptable(node:PlaylistFolder):Boolean{
                if(!isFolder)return true
                var cur:Long?=node.id;val seen=mutableSetOf<Long>()
                while(cur!=null){if(cur==target||!seen.add(cur))return false;cur=byId[cur]?.parentId};return true
            }
            AlertDialog(onDismissRequest=close,title={Text(l("Move to folder"))},text={Column(Modifier.verticalScroll(rememberScrollState())){
                val choices=listOf<Pair<Long?,String>>(null to l("Playlists"))+folders.filter(::acceptable).map{it.id to it.name}
                choices.forEach{(fid,label)->TextButton(onClick={run{if(target!=null){if(isFolder)store.moveFolder(target,fid) else store.movePlaylist(target,fid)}}}){Text(label)}}
            }},confirmButton={TextButton(onClick=close){Text(l("Cancel"))}})
        }
        "Add to playlist"->AlertDialog(onDismissRequest=close,title={Text(l(action))},text={Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())){
            lists.forEach{p->val already=id in p.trackIds;TextButton(onClick={run{if(already)store.removeFromPlaylist(p.id,id) else store.addToPlaylist(p.id,listOf(id))}}){Text((if(already)"✓ " else "+ ")+p.name)}}
            HorizontalDivider()
            OutlinedTextField(name,{name=it},label={Text(l("New playlist"))},singleLine=true)
        }},confirmButton={TextButton(enabled=name.isNotBlank(),onClick={run{store.savePlaylist(name,listOf(id));Unit}}){Text(l("Create"))}},dismissButton={TextButton(onClick=close){Text(l("Close"))}})
        "Smart Crossfade"->if(t!=null){dev.magictiles.android.player.FadeEditor(t,t.durationMs,close)}
        "Edit metadata"->if(t!=null){
            var title by remember(id){mutableStateOf(t.title)};var artist by remember(id){mutableStateOf(t.artist)};var album by remember(id){mutableStateOf(t.album)}
            var genre by remember(id){mutableStateOf(t.genre)};var year by remember(id){mutableStateOf(if(t.year==0)"" else t.year.toString())}
            var lyrics by remember(id){mutableStateOf("")};var loaded by remember(id){mutableStateOf(false)};var credit by remember(id){mutableStateOf("")}
            val ctx=LocalContext.current
            val editScope=rememberCoroutineScope()
            var language by remember{mutableStateOf(java.util.Locale.getDefault().toLanguageTag())}
            var languages by remember{mutableStateOf(false)}
            var recognJob by remember{mutableStateOf<kotlinx.coroutines.Job?>(null)}
            var status by remember(id){mutableStateOf("")};var busy by remember(id){mutableStateOf(false)}
            fun lookup(action:suspend ()->Unit){editScope.launch {busy=true;status="";try{action()}catch(e:CancellationException){throw e}catch(e:Exception){status=e.localizedMessage.orEmpty()}finally{busy=false}}}
            val textPicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->if(uri!=null)lookup{lyrics=MetadataLookup.importText(ctx,uri)}}
            val coverPicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
                if(uri!=null)perform{if(ctx.contentResolver.getType(uri)?.startsWith("video/")==true)store.setMotionCover(id,uri) else store.setCover(id,uri)}
            }
            LaunchedEffect(id){
                lyrics=(store.lyrics(id) ?: localLyricFallback(ctx,t)).orEmpty()
                credit=store.origin(id)?.credit.orEmpty()
                loaded=true
            }
            AlertDialog(onDismissRequest=close,title={Text(l(action),fontWeight=FontWeight.Bold)},text={
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(7.dp)){
                    if(credit.isNotEmpty())Text(credit,style=MaterialTheme.typography.bodySmall)
                    Art(t,Modifier.size(82.dp))
                    Row { TextButton(onClick={coverPicker.launch(arrayOf("image/*","video/*"))}){Text(l("Change cover"))};TextButton(onClick={perform{store.setCover(id,null)}}){Text(l("Restore cover"))} }
                    Input(l("Title"),title){title=it};Input(l("Artist"),artist){artist=it}
                    if(artist.isBlank()||artist==l("Unknown artist")||artist=="Unknown artist")splitLibraryCredit(title)?.let{(who,what)->
                        TextButton(onClick={artist=who;title=what}){Text(l("Split artist & title"))}
                    }
                    Input(l("Album"),album){album=it};Input(l("Genre"),genre){genre=it};Input(l("Year"),year){year=it.filter(Char::isDigit).take(4)}
                    Text(l("Online lookup sends the title, artist, album and duration to the selected service."),style=MaterialTheme.typography.bodySmall)
                    Row { TextButton(enabled=!busy,onClick={lookup{
                        val result=MetadataLookup.cover(ctx,title,artist,album,t.durationMs)
                        try{store.setCover(t.id,android.net.Uri.fromFile(result))}finally{result.delete()}
                    }}){Text(l("iTunes cover"))}
                        TextButton(enabled=loaded&&!busy,onClick={lookup{lyrics=MetadataLookup.lyrics(title,artist,album,t.durationMs)}}){Text(l("LRCLIB lyrics"))} }
                    TextButton(enabled=loaded&&!busy,onClick={textPicker.launch(arrayOf("text/*","application/octet-stream"))}){Text(l("Import text or LRC"))}
                    if(android.os.Build.VERSION.SDK_INT>=34 && android.net.Uri.parse(t.uri).scheme=="file"){
                        Text(l("On-device transcription uses a locally installed speech model. No audio is uploaded."),style=MaterialTheme.typography.bodySmall)
                        Box{TextButton(onClick={languages=true}){Text(l("Recognition language")+": "+language)}
                            DropdownMenu(languages,{languages=false}){(listOf(java.util.Locale.getDefault().toLanguageTag(),"en-US","ru-RU","es-ES","fr-FR","de-DE","ja-JP","ko-KR")).distinct().forEach{lang->
                                DropdownMenuItem(text={Text(lang)},onClick={language=lang;languages=false})
                            }}}
                        if(recognJob?.isActive!=true)TextButton(enabled=loaded&&!busy,onClick={
                            recognJob=editScope.launch{busy=true;status="";try{
                                val draft=LocalLyrics.draft(ctx,android.net.Uri.parse(t.uri),language,lyrics){n,total->status=l("Recognizing lyrics locally")+": $n/$total"}
                                lyrics=draft;status=l("Review the draft before saving.")
                            }catch(e:kotlinx.coroutines.TimeoutCancellationException){status=l("On-device recognition timed out.")}
                            catch(e:CancellationException){throw e}catch(e:Exception){status=e.localizedMessage.orEmpty()}finally{busy=false;recognJob=null}}
                        }){Text(l(if(lyrics.isBlank())"Recognize lyrics locally" else "Synchronize lyrics locally"))}
                        else TextButton(onClick={recognJob?.cancel();status=""}){Text(l("Cancel"))}
                    }
                    if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
                    if(status.isNotBlank())Text(status,color=MaterialTheme.colorScheme.error)
                    OutlinedTextField(lyrics,{lyrics=it},label={Text(l("Lyrics"))},minLines=3,enabled=loaded)
                }
            },confirmButton={TextButton(enabled=title.isNotBlank()&&loaded&&!busy,onClick={run{store.edit(t.id,title,artist,album,genre,year.toIntOrNull()?:0,lyrics.takeIf{it.isNotBlank()})}}){Text(l("Save"))}},dismissButton={TextButton(onClick=close){Text(l("Cancel"))}})
        }
    }
}
@Composable private fun Input(label:String,value:String,change:(String)->Unit){OutlinedTextField(value,change,label={Text(label)},singleLine=true,modifier=Modifier.fillMaxWidth())}
