package dev.magictiles.android.game

import android.net.Uri
import android.webkit.WebView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.launch
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.settings.tr

/** Exists only after an explicit Join or Invite tap; never auto-join from a notification. */
internal data class SocialRoomEntry(val code:String?=null,val notice:String?=null,val target:String?=null)

@Composable
internal fun MatchScreen(tracks:List<Track>,difficulty:Difficulty,haptics:Boolean,latency:Double,socialEntry:SocialRoomEntry?=null,onGameplayActive:(Boolean)->Unit={},onBack:()->Unit) {
    val context=LocalContext.current
    val shareTitle=tr("Share room code")
    val scope=rememberCoroutineScope()
    val rooms=remember{MatchRooms(context,scope)}
    val store=remember{LibraryStore.get(context)}
    val profile by rooms.signedIn.collectAsState()
    var code by remember{mutableStateOf("")}
    var mode by remember{mutableStateOf(MatchMode.SCORE)}
    var pickSong by remember{mutableStateOf(false)}
    var feedback by remember{mutableStateOf("")}
    var confirmLeave by remember{mutableStateOf(false)}
    val accounts=remember{AccountClient.get(context)}
    var showFriends by remember{mutableStateOf(false)}
    var friends by remember{mutableStateOf(emptyList<org.json.JSONObject>())}
    var inviteBusy by remember{mutableStateOf(false)}
    var enteredFromSocial by rememberSaveable{mutableStateOf(false)}
    var consumedTarget by rememberSaveable{mutableStateOf(false)}
    fun invite(id:String){
        if(!rooms.host||rooms.phase!="lobby"||rooms.members.size>=4||inviteBusy)return
        val codeAtTap=rooms.code;inviteBusy=true;showFriends=false
        scope.launch { try{
            accounts.social("invite",json("target" to id,"code" to codeAtTap))
            feedback="Invitation sent."
        }catch(e:Exception){feedback=e.localizedMessage.orEmpty()}finally{inviteBusy=false} }
    }
    LaunchedEffect(socialEntry,profile?.optString("id")){
        if(socialEntry!=null&&profile!=null&&!enteredFromSocial){
            enteredFromSocial=true;rooms.create(socialEntry.code,socialEntry.notice)
        }
    }
    LaunchedEffect(rooms.host,rooms.phase,rooms.connected,socialEntry){
        val id=socialEntry?.target
        if(id!=null&&enteredFromSocial&&rooms.connected&&rooms.host&&rooms.phase=="lobby"&&!consumedTarget){
            consumedTarget=true;invite(id)
        }
    }
    if(showFriends) AlertDialog(onDismissRequest={showFriends=false},title={Text(tr("Invite friends"))},text={
        LazyColumn{if(friends.isEmpty())item{Text(tr("No online friends"))};items(friends,key={it.optString("id")}){friend->
            TextButton(onClick={invite(friend.getString("id"))}){Text(friend.optString("nickname")+"  @"+friend.optString("username"))}
        }}
    },confirmButton={TextButton(onClick={showFriends=false}){Text(tr("Close"))}})
    val importAudio=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){it?.let{u->rooms.importManual(u,false)}}
    val importMap=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){it?.let{u->rooms.importManual(u,true)}}
    val exportMap=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")){it?.let(rooms::exportManual)}
    val rtc=remember{WebView(context)}
    DisposableEffect(rooms,rtc){
        rooms.attachRtc(rtc);rooms.init()
        onDispose{rooms.close();rtc.removeJavascriptInterface("MagicRtc");rtc.destroy()}
    }
    fun leave(){
        if(rooms.inRoom)confirmLeave=true else onBack()
    }
    if(confirmLeave)AlertDialog(onDismissRequest={confirmLeave=false},title={Text(tr("Leave this room?"))},
        text={if(rooms.host)Text(tr("Leaving as host closes the room."))},confirmButton={TextButton(onClick={
            confirmLeave=false;rooms.close()
        }){Text(tr("Leave Room"))}},dismissButton={TextButton(onClick={confirmLeave=false}){Text(tr("Cancel"))}})
    BackHandler { leave() }
    Box(Modifier.fillMaxSize()) {
        AndroidView(factory={rtc},modifier=Modifier.size(1.dp))
        val match=rooms.match
        if(match!=null) {
            key(match.round) {
                val m=match.material
                val song=remember(m){GameSelection(m.track,TrackAnalysis(m.offer.duration,emptyList(),null),m.notes)}
                val notify by rememberUpdatedState(onGameplayActive)
                DisposableEffect(Unit){notify(true);onDispose{notify(false)}}
                PlayingGame(song,m.notes,m.offer.difficulty,haptics,latency,false,0,{},onExit={confirmLeave=true},
                    match=match,onMatchStats=rooms::submitStats,matchHud={accent->MatchHud(rooms.members,m.offer,rooms.player,rooms.connected,accent)})
            }
        } else {
            Column(Modifier.fillMaxSize().safeDrawingPadding().padding(20.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                Row(verticalAlignment=Alignment.CenterVertically){
                    IconButton(onClick={ leave() }){Icon(Icons.Default.ArrowBack,"Back")}
                    Text("Multiplayer",style=MaterialTheme.typography.headlineMedium)
                }
                if(!rooms.inRoom) {
                    if(profile==null)Text("Sign in to your Magic Tiles account under Music → Settings to create or join a room.")
                    else {
                        Button(onClick={rooms.create()},enabled=!rooms.busy){Text("Create room")}
                        OutlinedTextField(code,{code=it.filter{c->c in '0'..'9'}.take(6)},singleLine=true,
                            keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),label={Text("Six-digit room code")})
                        Button(onClick={rooms.create(code)},enabled=code.length==6&&!rooms.busy){Text("Join room")}
                    }
                } else {
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween,verticalAlignment=Alignment.CenterVertically){
                        Text("Room ${rooms.code}",style=MaterialTheme.typography.titleLarge)
                        TextButton(enabled=rooms.code.length==6,onClick={
                            val send=android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(android.content.Intent.EXTRA_TEXT,"Magic Tiles · "+rooms.code)
                            context.startActivity(android.content.Intent.createChooser(send,shareTitle))
                        }){Text(tr("Share code"))}
                    }
                    rooms.offer?.let{Text("${it.title} · ${it.artist} · ${it.mode.label}")}
                    val offered=rooms.offer
                    val finalLines=if(rooms.phase=="results"&&offered!=null)
                        MatchStandings.order(rooms.members.map(MatchLine::from),offered.mode,offered::countFor,true) else emptyList()
                    LazyColumn(Modifier.weight(1f,fill=false)) {
                        if(finalLines.isNotEmpty()&&offered!=null){
                            items(finalLines,key={it.id}){line->MatchResultCard(line,offered,mine=line.id==rooms.player)}
                        } else items(rooms.members,key={it.optString("id")}){member->
                            val id=member.optString("id")
                            val stats=member.optJSONObject("stats")
                            val details=when{
                                rooms.phase=="results"->"#${member.optInt("rank")} · ${stats?.optInt("score")?:0} pts"
                                !member.optBoolean("online")->"Offline"
                                member.optBoolean("ready")->"Ready"
                                member.optBoolean("loaded")->"Verified"
                                else->"Waiting"
                            }
                            ListItem(headlineContent={
                                Row(horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
                                    Text(member.optString("name"),Modifier.weight(1f,fill=false),maxLines=1,overflow=TextOverflow.Ellipsis)
                                    if(id.isNotEmpty() && id==rooms.room?.optString("host"))
                                        MatchCrownMark(MaterialTheme.colorScheme.primary,tr("Host"))
                                }
                            },supportingContent={Text(details)},trailingContent={
                                if(rooms.host&&id!=rooms.player&&rooms.phase=="lobby")TextButton(onClick={rooms.kick(id)}){Text("Remove")}
                            })
                        }
                    }
                    if(rooms.phase=="lobby"){
                        if(rooms.host) {
                            TextButton(enabled=!inviteBusy && rooms.members.size<4 && rooms.connected,onClick={
                                inviteBusy=true
                                scope.launch{try{friends=accounts.social("snapshot",json("playing" to false)).optJSONArray("people").objects().filter{it.optString("relationship")=="friend"&&it.optString("presence")=="Online"&&rooms.members.none{m->m.optString("id")==it.optString("id")}};showFriends=true}catch(e:Exception){feedback=e.localizedMessage.orEmpty()}finally{inviteBusy=false}}
                            }){Text(tr("Invite friends"))}
                            MatchMode.entries.chunked(2).forEach{options->
                                Row(horizontalArrangement=Arrangement.spacedBy(4.dp)) {
                                    options.forEach{m->FilterChip(selected=m==mode,onClick={mode=m},label={Text(m.label)},
                                        enabled=m!=MatchMode.ENSEMBLE||DemucsStems.available(context))}
                                }
                            }
                            Button(onClick={pickSong=true},enabled=!rooms.busy&&rooms.connected){Text("Choose shared song")}
                            if(rooms.material!=null)TextButton(onClick={exportMap.launch("Magic-Tiles-match.json")}){Text("Export match metadata")}
                        }
                        if(!rooms.host && rooms.offer!=null && rooms.material==null){
                            if(rooms.receiving){
                                LinearProgressIndicator(progress={rooms.progress},modifier=Modifier.fillMaxWidth())
                                TextButton(onClick=rooms::stopTransfer){Text("Cancel transfer")}
                            } else {
                                Button(onClick=rooms::download,enabled=rooms.connected){Text("Receive song")}
                                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                                    TextButton(onClick={importAudio.launch(arrayOf("audio/*"))},enabled=!rooms.busy){Text("Import audio")}
                                    TextButton(onClick={importMap.launch(arrayOf("application/json","application/octet-stream"))},enabled=!rooms.busy){Text("Import match metadata")}
                                }
                            }
                        }
                        if(rooms.material!=null){
                            val ready=rooms.me?.optBoolean("ready")==true
                            Button(onClick={rooms.ready(!ready)},enabled=rooms.me?.optBoolean("loaded")==true){
                                Text(if(ready)"Not ready" else "Ready")
                            }
                            if(!rooms.host)TextButton(onClick={
                                val uri=rooms.savedUri()?:return@TextButton
                                scope.launch{
                                    feedback=runCatching{store.importFile(Uri.parse(uri));"Saved to your library"}.getOrElse{it.localizedMessage.orEmpty()}
                                }
                            }){Text("Save to library")}
                        }
                        if(rooms.host)Button(onClick=rooms::start,enabled=rooms.members.size>=2&&rooms.members.all{it.optBoolean("ready")&&it.optBoolean("online")}){
                            Text("Start match")
                        }
                    }
                    if(rooms.phase=="results"&&rooms.host)Button(onClick=rooms::rematch){Text("Rematch")}
                    if(rooms.phase=="match")Text("Waiting for synchronized start…")
                    TextButton(onClick={confirmLeave=true}){Text("Leave room")}
                }
                if(rooms.busy)LinearProgressIndicator(Modifier.fillMaxWidth())
                if(rooms.status.isNotBlank())Text(rooms.status)
                if(feedback.isNotBlank())Text(feedback)
            }
        }
    }
    if(pickSong)AlertDialog(onDismissRequest={pickSong=false},title={Text("Choose shared song")},text={
        if(tracks.isEmpty())Text("Import a local song into your library first.")
        else LazyColumn(Modifier.heightIn(max=360.dp)){
            items(tracks,key={it.id}){t->
                ListItem(headlineContent={Text(t.title)},supportingContent={Text(t.artist)},modifier=Modifier.clickable{
                    pickSong=false
                    scope.launch{rooms.publish(t,difficulty,mode,store.lyrics(t.id).orEmpty())}
                })
            }
        }
    },confirmButton={TextButton(onClick={pickSong=false}){Text("Close")}})
}
