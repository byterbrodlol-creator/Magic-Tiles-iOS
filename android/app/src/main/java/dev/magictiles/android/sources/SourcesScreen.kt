package dev.magictiles.android.sources

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.google.android.gms.auth.api.identity.AuthorizationRequest as GoogleRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.sources.online.OnlineMusicPanel
import dev.magictiles.android.settings.tr
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import net.openid.appauth.*
import org.json.JSONObject

private tailrec fun Context.activity():Activity?=when(this){is Activity->this;is ContextWrapper->baseContext.activity();else->null}

@Composable
fun SourcesScreen(onBack:()->Unit,onPlay:(List<Track>,Int)->Unit){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{CloudStore.get(ctx)}
    var section by rememberSaveable{mutableStateOf("Sources")};var kind by rememberSaveable{mutableStateOf("Files")}
    var slotId by rememberSaveable{mutableStateOf("")};var name by rememberSaveable{mutableStateOf("")}
    var slots by remember{mutableStateOf(emptyList<CloudSlot>())};var tracks by remember{mutableStateOf(emptyList<Track>())}
    var pendingProvider by rememberSaveable{mutableStateOf("")}
    var pendingMode by rememberSaveable{mutableStateOf(OAuthIntent.NEW_SOURCE.name)}
    var pendingSlot by rememberSaveable{mutableStateOf("")}
    var pendingState by rememberSaveable{mutableStateOf("")}
    var pendingClient by rememberSaveable{mutableStateOf("")}
    var pendingName by rememberSaveable{mutableStateOf("")}
    var writeIntent by remember{mutableStateOf<CloudSlot?>(null)}
    fun clearPending(){
        pendingProvider="";pendingMode=OAuthIntent.NEW_SOURCE.name;pendingSlot="";pendingState="";pendingClient="";pendingName=""
    }
    var filter by rememberSaveable{mutableStateOf("")};var notice by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    var job by remember{mutableStateOf<Job?>(null)}
    fun run(block:suspend ()->Unit){if(busy)return;busy=true;notice="";job=scope.launch{try{block()}catch(t:Throwable){if(t !is CancellationException)notice=t.message?:"Source unavailable"}finally{busy=false}}}
    suspend fun refresh(){slots=withContext(Dispatchers.IO){store.slots()}}
    suspend fun show(s:CloudSlot){slotId=s.id;tracks=withContext(Dispatchers.IO){store.tracks(s)};filter="";section="Account"}
    fun back(){job?.cancel();notice="";section=when(section){"Sources"->{onBack();return};"Connect"->"Add a source";"Source folders","Remote backups"->"Account";"Account","Add a source","Telegram"->"Sources";else->"Sources"}}
    BackHandler(onBack={back()})
    LaunchedEffect(Unit){refresh();if(section=="Account")slots.find{it.id==slotId}?.let{show(it)}}
    val pick=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()){uri->if(uri!=null)run{
        val s=withContext(Dispatchers.IO){store.connect(name.ifBlank{"Files"},"Files",uri.toString())}
        refresh();show(s);tracks=store.scan(s){};notice="${tracks.size} tracks indexed"
    }}
    val auth=remember(ctx){AuthorizationService(ctx)};DisposableEffect(auth){onDispose{auth.dispose()}}
    val oauth=rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()){result->
        val r=result.data?.let{AuthorizationResponse.fromIntent(it)}
        val provider=pendingProvider;val intended=pendingState;val client=pendingClient;val target=pendingSlot;val label=pendingName
        val intent=OAuthIntent.entries.firstOrNull{it.name==pendingMode}
        val actual=when(r?.request?.redirectUri?.lastPathSegment){"dropbox"->"Dropbox";"yandex"->"Yandex Disk";else->""}
        if(provider in setOf("Dropbox","Yandex Disk")){
            clearPending()
            if(r==null || intent==null || intended.isBlank() || provider!=actual || r.request.state!=intended || r.state!=intended || r.request.clientId!=client)
                notice="The sign-in was cancelled or did not match this source."
            else run{
                val s=withContext(Dispatchers.IO){
                    val secret=OAuthCloud.exchange(ctx,r)
                    if(intent==OAuthIntent.NEW_SOURCE)store.connect(label.ifBlank{provider},provider,"",secret=secret)
                    else OAuthCloud.acceptRenewal(store,target,provider,secret,client,intent)
                }
                refresh();show(s)
                if(intent==OAuthIntent.RECONNECT_READ)notice="Read access restored. To resume backup writes, approve them separately."
            }
        }
    }
    fun beginBrowser(provider:String,client:String,intent:OAuthIntent,slot:String=""){
        check(pendingProvider.isEmpty()){"Finish the current cloud sign-in first."}
        val request=OAuthCloud.request(provider,client,intent==OAuthIntent.ALLOW_WRITE)
        val state=request.state?.takeIf{it.isNotBlank()}?:error("The authorization request was incomplete.")
        pendingProvider=provider;pendingMode=intent.name;pendingSlot=slot;pendingState=state;pendingClient=client;pendingName=name
        try{oauth.launch(auth.getAuthorizationRequestIntent(request))}
        catch(e:Exception){clearPending();throw e}
    }
    suspend fun acceptGoogle(token:String?,grants:List<String>,intent:OAuthIntent,target:String,label:String){
        require(!token.isNullOrBlank() && OAuthCloud.GDRIVE_SCOPE in grants){"Google Drive did not grant read access."}
        var reconnected=intent==OAuthIntent.RECONNECT_READ
        val s=withContext(Dispatchers.IO){
            val account=OAuthCloud.identity("Google Drive",token)
            require(account.isNotBlank()){"The Google account identity could not be verified."}
            val allowed="https://www.googleapis.com/auth/drive.file" in grants
            val data=JSONObject().put("principal",account).put("token",token).put("write",allowed)
                .put("expires",System.currentTimeMillis()+45*60*1000L)
            if(intent!=OAuthIntent.NEW_SOURCE)OAuthCloud.acceptRenewal(store,target,"Google Drive",data,null,intent)
            else{
                val existing=store.slots().firstOrNull{it.kind=="Google Drive"&&it.endpoint==account}
                if(existing!=null){
                    reconnected=true
                    OAuthCloud.acceptRenewal(store,existing.id,"Google Drive",data,null,OAuthIntent.RECONNECT_READ)
                }else store.connect(label.ifBlank{"Google Drive"},"Google Drive",account,secret=data.put("write",false))
            }
        }
        refresh();show(s)
        if(reconnected)notice="Read access restored. To resume backup writes, approve them separately."
    }
    val google=rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()){result->
        val mode=OAuthIntent.entries.firstOrNull{it.name==pendingMode};val target=pendingSlot;val label=pendingName
        if(pendingProvider=="Google Drive"){
            clearPending()
            if(mode!=null && result.resultCode==Activity.RESULT_OK && result.data!=null)
                run{
                    val grant=Identity.getAuthorizationClient(ctx).getAuthorizationResultFromIntent(result.data)
                    acceptGoogle(grant.accessToken,grant.grantedScopes,mode,target,label)
                }
            else notice="Google sign-in cancelled"
        }
    }
    fun beginGoogle(intent:OAuthIntent,slot:String="")=run{
        check(pendingProvider.isEmpty()){"Finish the current cloud sign-in first."}
        val activity=ctx.activity()?:error("Google authorization unavailable")
        val label=name
        val scopes=listOf(Scope(OAuthCloud.GDRIVE_SCOPE))+if(intent==OAuthIntent.ALLOW_WRITE)listOf(Scope("https://www.googleapis.com/auth/drive.file"))else emptyList()
        val req=GoogleRequest.builder().setRequestedScopes(scopes).build()
        val task=Identity.getAuthorizationClient(activity).authorize(req)
        val result=withContext(Dispatchers.IO){com.google.android.gms.tasks.Tasks.await(task,45,java.util.concurrent.TimeUnit.SECONDS)}
        if(result.hasResolution()){
            val launch=IntentSenderRequest.Builder(requireNotNull(result.pendingIntent).intentSender).build()
            pendingProvider="Google Drive";pendingMode=intent.name;pendingSlot=slot;pendingName=label
            try{google.launch(launch)}catch(e:Exception){clearPending();throw e}
        }else acceptGoogle(result.accessToken,result.grantedScopes,intent,slot,label)
    }
    fun authorizeExisting(s:CloudSlot,intent:OAuthIntent){
        if(s.kind=="Google Drive")beginGoogle(intent,s.id)
        else run{
            val client=withContext(Dispatchers.IO){OAuthCloud.savedClientId(store,s)}
            beginBrowser(s.kind,client,intent,s.id)
        }
    }
    fun grant(s:CloudSlot){
        if(s.kind in setOf("Google Drive","Dropbox","Yandex Disk"))authorizeExisting(s,OAuthIntent.ALLOW_WRITE)
        else run{withContext(Dispatchers.IO){store.enableWrite(s)};notice="This source can now store your backups";show(s)}
    }
    var endpoint by rememberSaveable{mutableStateOf("")};var user by remember{mutableStateOf("")}
    var password by remember{mutableStateOf("")};var otp by remember{mutableStateOf("")};var region by rememberSaveable{mutableStateOf("auto")};var clientId by rememberSaveable{mutableStateOf("")}
    var forget by remember{mutableStateOf<CloudSlot?>(null)};var compact by remember{mutableStateOf<IndexedAudio?>(null)};var bitrate by rememberSaveable{mutableIntStateOf(128)}
    Column(Modifier.fillMaxSize().padding(horizontal=16.dp)){
        Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){TextButton(onClick={back()}){Text("Back")}; Text(tr(section),style=MaterialTheme.typography.headlineSmall)}
        if(notice.isNotEmpty())Text(notice,style=MaterialTheme.typography.bodySmall,modifier=Modifier.padding(8.dp))
        if(busy){LinearProgressIndicator(Modifier.fillMaxWidth());TextButton(onClick={job?.cancel()}){Text("Cancel")}}
        if(section=="Telegram"){TelegramPanel(onPlay);return@Column}
        if(section=="Online music"){OnlineMusicPanel{items,index->onPlay(items,index);onBack()};return@Column}
        if(section=="Backups"){BackupPanel();return@Column}
        if(section=="Source folders"){slots.find{it.id==slotId}?.let{FolderPanel(store,it){section="Account"}};return@Column}
        if(section=="Remote backups"){slots.find{it.id==slotId}?.let{RemoteBackupPanel(store,it,{writeIntent=it})};if(writeIntent==null)return@Column}
        if(section=="Streaming and cache"){CachePanel();return@Column}
        LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=32.dp)){
            when(section){
                "Sources"->{
                    item{Text("Connected music",style=MaterialTheme.typography.headlineMedium);Text("Your audio stays on your device or with its provider.")}
                    item{Button(onClick={section="Telegram";notice=""},modifier=Modifier.fillMaxWidth()){Text("Telegram Music")}}
                    item{OutlinedButton(onClick={section="Online music";notice=""},modifier=Modifier.fillMaxWidth()){Text(tr("Online music"))}}
                    item{OutlinedButton(onClick={section="Add a source";notice=""},modifier=Modifier.fillMaxWidth()){Text("Add a cloud source")}}
                    item{OutlinedButton(onClick={section="Streaming and cache";notice=""},modifier=Modifier.fillMaxWidth()){Text("Streaming and cache")}}
                    item{OutlinedButton(onClick={section="Backups";notice=""},modifier=Modifier.fillMaxWidth()){Text("Spectrum backups")}}
                    itemsIndexed(slots,key={_,s->s.id}){_,s->OutlinedCard(onClick={run{show(s)}},modifier=Modifier.fillMaxWidth()){Column(Modifier.padding(16.dp)){Text(s.name);Text(s.kind,style=MaterialTheme.typography.bodySmall)}}}
                }
                "Add a source"->{
                    itemsIndexed(listOf("Files","Google Drive","Dropbox","Yandex Disk","MEGA","Nextcloud","WebDAV","S3 / R2")){_,k->
                        OutlinedButton(onClick={kind=k;name=k;endpoint="";user="";password="";clientId="";notice="";section="Connect"},modifier=Modifier.fillMaxWidth()){Text(k)}
                    }
                }
                "Connect"->{
                    item{Text(kind,style=MaterialTheme.typography.headlineMedium);Field("Account name",name){name=it}}
                    if(kind in setOf("WebDAV","Nextcloud","S3 / R2")){
                        item{Field("HTTPS endpoint"+if(kind=="S3 / R2")" (including bucket)" else "",endpoint){endpoint=it}}
                        item{Field(if(kind=="S3 / R2")"Access key ID" else "Username",user){user=it}}
                        item{Field(if(kind=="S3 / R2")"Secret access key" else "App password",password,true){password=it}}
                        if(kind=="S3 / R2")item{Field("Signing region",region){region=it}}
                        item{Button(onClick={run{
                            val s=withContext(Dispatchers.IO){store.connect(name,kind,endpoint,region,JSONObject().put("user",user).put("password",password))}
                            password="";user="";refresh();show(s)
                        }},enabled=!busy){Text("Save source")}}
                    }else{
                        if(kind in listOf("Dropbox","Yandex Disk")){
                            item{Text("Use your registered public app ID. No client secret. Register this callback:");Text("dev.magictiles.android.oauth://callback/"+if(kind=="Dropbox")"dropbox" else "yandex")}
                            item{Field("Public client ID",clientId){clientId=it}}
                            item{Button(onClick={run{beginBrowser(kind,clientId,OAuthIntent.NEW_SOURCE)}},
                                enabled=clientId.isNotBlank()&&!busy&&pendingProvider.isEmpty()){Text("Authorize read access")}}
                        }
                        if(kind=="Google Drive")item{Button(onClick={beginGoogle(OAuthIntent.NEW_SOURCE)},
                            enabled=!busy&&pendingProvider.isEmpty()){Text("Sign in with Google")}}
                        item{Text(if(kind=="Files")"Choose a folder to index audio and subfolders. Android has no native iCloud Drive sign-in; use a locally exported folder or an installed document provider." else "Android Files can also use folders exposed by an installed provider. This is folder access, not direct account sign-in.")}
                        item{OutlinedButton(onClick={pick.launch(null)}){Text("Browse folders in Files")}}
                        if(kind=="MEGA")item{
                            if(!MegaCloud.available) Text("Direct MEGA SDK sign-in is not included in this Android build. Use a provider folder if offered.")
                            else {
                                Field("Email",user){user=it};Field("MEGA password",password,true){password=it};Field("Two-factor code (if enabled)",otp,true){otp=it}
                                Button(onClick={run{val s=withContext(Dispatchers.IO){MegaCloud.login(store,user,password,otp,name)};password="";otp="";refresh();show(s)}}){Text("Connect MEGA")}
                            }
                        }
                    }
                }
                "Account"->{
                    val s=slots.firstOrNull{it.id==slotId}
                    if(s!=null){
                        item{Text(s.name,style=MaterialTheme.typography.headlineMedium);Text(s.kind);store.problem(s).takeIf{it.isNotBlank()}?.let{Text(it,style=MaterialTheme.typography.bodySmall)}}
                        item{Row{TextButton(onClick={section="Source folders"}){Text("Select folders")};TextButton(onClick={section="Remote backups"}){Text("Backup & sync")}}}
                        item{var auto by remember(s.id){mutableStateOf(store.flag(s,"autoScan"))}
                            Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(auto,{auto=it;store.setFlag(s,"autoScan",it)});Text(" Scan automatically while active")}}
                        item{Row {Button(onClick={run{tracks=store.scan(s){n->scope.launch{notice="Scanning · $n tracks"}};notice="${tracks.size} tracks indexed"}},enabled=!busy){Text("Scan music")};TextButton(onClick={forget=s},enabled=!busy){Text("Disconnect")}}}
                        if(s.kind in setOf("Google Drive","Dropbox","Yandex Disk"))item{
                            OutlinedButton(onClick={authorizeExisting(s,OAuthIntent.RECONNECT_READ)},
                                enabled=!busy&&pendingProvider.isEmpty()){Text("Reconnect read access")}
                            Text("Use the same account to keep your folders and offline copies. Backup writes need renewed approval.",
                                style=MaterialTheme.typography.bodySmall)
                        }
                        if(s.kind!="Files")item{
                            val cache=remember{CloudCache(ctx)};var only by remember(s.id){mutableStateOf(cache.onlyStream(s.id))}
                            Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(only,{only=it;cache.setOnlyStream(s.id,it)});Text(" Cloud only (no block cache)")}
                        }
                        item{Field("Search this source",filter){filter=it}}
                        val filtered=tracks.filter{it.title.contains(filter,true)||it.artist.contains(filter,true)}
                        itemsIndexed(filtered,key={_,t->t.id}){i,t->OutlinedCard(Modifier.fillMaxWidth()){
                            Column(Modifier.padding(10.dp)){Text(t.title);Row{
                                TextButton(onClick={onPlay(filtered,i)}){Text("Play")}
                                TextButton(enabled=!busy,onClick={run{
                                    store.keepOffline(s,t.id)
                                    tracks=withContext(Dispatchers.IO){store.tracks(s)}
                                    notice="Saved for offline playback"
                                }}){Text("Keep offline")}
                                TextButton(enabled=!busy,onClick={run{
                                    store.releaseOffline(s,t.id)
                                    tracks=withContext(Dispatchers.IO){store.tracks(s)}
                                    notice="Offline copy released"
                                }}){Text("Release")}
                            }
                            if(s.kind!="Files")TextButton(enabled=!busy,onClick={run{compact=withContext(Dispatchers.IO){store.byId(t.id)}}}){Text("Save compact copy")}
                            }
                        }}
                    }
                }
            }
        }
    }
    writeIntent?.let{s->AlertDialog(onDismissRequest={writeIntent=null},title={Text("Enable backup writes to ${s.name}?")},text={Text("Files are private only if this destination is private. This enables creating Spectrum archives, not deleting or editing your original music. Automatic backup and sync are separate switches.")},
        confirmButton={TextButton(onClick={writeIntent=null;grant(s)}){Text("Allow backup writes")}},dismissButton={TextButton(onClick={writeIntent=null}){Text("Cancel")}})}
    compact?.let{a->AlertDialog(onDismissRequest={compact=null},title={Text("Compact offline audio")},text={Column{
        Text("The original stays on the server and is still used for gameplay. Only the player uses the separate AAC copy.")
        Text("AAC · "+bitrate+" kbps");Slider(value=bitrate.toFloat(),onValueChange={bitrate=((it/16).toInt()*16).coerceIn(64,320)},valueRange=64f..320f,steps=15)
        val saved=CompactAudio.target(ctx,a);if(saved.isFile)Text("Saved: "+saved.length()/1024+" KiB")
    }},confirmButton={TextButton(onClick={compact=null;run{val n=CompactAudio.create(ctx,a,bitrate);notice="Saved compact copy · "+n/1024+" KiB"}}){Text("Save")}},dismissButton={TextButton(onClick={compact=null}){Text("Cancel")}})}
    forget?.let{s->AlertDialog(onDismissRequest={forget=null},title={Text("Disconnect ${s.name}?")},text={Text("The provider keeps its originals. This device will no longer read from this source.")},
        confirmButton={TextButton(onClick={forget=null;run{withContext(Dispatchers.IO){store.forget(s)};refresh();section="Sources"}}){Text("Disconnect")}},dismissButton={TextButton(onClick={forget=null}){Text("Cancel")}})}
}

@Composable private fun Field(label:String,value:String,hidden:Boolean=false,change:(String)->Unit){
    OutlinedTextField(value,change,singleLine=true,label={Text(label)},modifier=Modifier.fillMaxWidth().padding(vertical=3.dp),
        visualTransformation=if(hidden)PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions=KeyboardOptions(keyboardType=if(hidden) KeyboardType.Password else KeyboardType.Text))
}

@Composable private fun TelegramPanel(onPlay:(List<Track>,Int)->Unit){
    val ctx=LocalContext.current;val tg=remember{TelegramSource.get(ctx)};val s by tg.state.collectAsState()
    val scope=rememberCoroutineScope()
    var apiId by remember{mutableStateOf("")};var hash by remember{mutableStateOf("")};var input by remember{mutableStateOf("")}
    var handle by rememberSaveable{mutableStateOf("DeezLoadApp")};var query by rememberSaveable{mutableStateOf("")};var useInline by rememberSaveable{mutableStateOf(true)}
    var selected by remember{mutableStateOf(emptyList<TgAudio>())};var play by remember{mutableStateOf(false)}
    var notice by remember{mutableStateOf("")};var progress by remember{mutableStateOf<Pair<Int,Int>?>(null)};var task by remember{mutableStateOf<Job?>(null)};var logout by remember{mutableStateOf(false)};var joining by remember{mutableStateOf<TgGate?>(null)}
    fun requestImport(tracks:List<TgAudio>,start:Boolean){selected=tracks;play=start}
    val fraction by animateFloatAsState(targetValue=s.fraction?:0f,label="Telegram download")
    LaunchedEffect(s.phase){input=""}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=30.dp)){
        item{Text("Telegram Music",style=MaterialTheme.typography.headlineMedium)}
        if(notice.isNotBlank())item{Text(notice,style=MaterialTheme.typography.bodySmall)}
        if(s.notice.isNotBlank())item{Text(s.notice,style=MaterialTheme.typography.bodySmall)}
        if(s.phase=="Setup"){
            item{Text("Connect with credentials from your own Telegram application. Your session is stored only on this device.")}
            item{Field("API ID",apiId){apiId=it}};item{Field("API hash",hash,true){hash=it}}
            item{Button(onClick={tg.configure(apiId,hash);hash=""},enabled=!s.busy){Text("Connect Telegram")}}
        }else if(s.phase=="Ready"){
            item{Field("Public music bot",handle){handle=it}}
            item{Field("Song, artist, Spotify album or playlist",query){query=it}}
            item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(useInline,{useInline=it});Text(" Inline search")}}
            item{Row{Button(onClick={notice="";tg.search(handle,query,useInline)},enabled=!s.busy&&progress==null&&query.isNotBlank()){Text("Search")};TextButton(onClick={logout=true}){Text("Disconnect")}}}
            s.gate?.let{gate->item{OutlinedButton(onClick={joining=gate}){Text(gate.label)}}}
            s.card?.let{card->item{OutlinedCard(Modifier.fillMaxWidth().animateContentSize()){Column(Modifier.padding(16.dp)){Text(card.name,style=MaterialTheme.typography.titleLarge);Text(listOf(card.artist,"${card.total} tracks").filter{it.isNotBlank()}.joinToString(" · "))}}}}
            itemsIndexed(s.inline){_,a->OutlinedCard(onClick={tg.select(a)},modifier=Modifier.fillMaxWidth()){Column(Modifier.padding(12.dp)){Text(a.label);Text(a.subtitle,style=MaterialTheme.typography.bodySmall)}}}
            itemsIndexed(s.choices){_,c->OutlinedButton(onClick={tg.choose(c)},enabled=!s.busy){Text(c.label)}}
            if(s.audios.size>1)item{Button(onClick={requestImport(s.audios,false)},enabled=progress==null&&!s.busy){Text("Import collection · ${s.audios.size} tracks")}}
            if(progress!=null || s.fraction!=null)item{Column(Modifier.fillMaxWidth().animateContentSize()){progress?.let{Text("Downloading ${it.first} / ${it.second}")};if(s.fraction==null)LinearProgressIndicator(Modifier.fillMaxWidth())else LinearProgressIndicator(progress={fraction},modifier=Modifier.fillMaxWidth());TextButton(onClick={task?.cancel();tg.cancelDownload()}){Text("Cancel download")}}}
            itemsIndexed(s.audios,key={_,a->a.message}){_,a->OutlinedCard(Modifier.fillMaxWidth()){Column(Modifier.padding(12.dp)){Text(a.title);Text(a.artist,style=MaterialTheme.typography.bodySmall)
                Row{TextButton(onClick={requestImport(listOf(a),true)},enabled=!s.busy&&progress==null){Text("Download & play")};TextButton(onClick={requestImport(listOf(a),false)},enabled=!s.busy&&progress==null){Text("Import")}}
            }}}
        }else {
            item{Text(s.phase,style=MaterialTheme.typography.titleLarge)}
            if(s.phase in listOf("Phone","Code","Email","Email code","Password")){
                item{Field(if(s.phase=="Phone")"Phone with country code" else s.phase,input,s.phase=="Code"||s.phase=="Password"){input=it}}
                item{Button(onClick={tg.authenticate(input)},enabled=!s.busy&&input.isNotBlank()){Text("Continue")}}
            }else item{LinearProgressIndicator(Modifier.fillMaxWidth())}
            item{TextButton(onClick={logout=true}){Text("Disconnect")}}
        }
    }
    if(selected.isNotEmpty())AlertDialog(onDismissRequest={selected=emptyList()},title={Text("Import authorized audio?")},text={Text("Confirm you have permission to save ${selected.size} recording(s). Protected messages are never imported.")},
        confirmButton={TextButton(onClick={
            val list=selected;selected=emptyList();val shouldPlay=play;val collection=s.collection;val bot=s.connectedBot;val card=s.card
            task=scope.launch{
                val out=ArrayList<Track>()
                try{for((i,a) in list.withIndex()){
                    progress=(i+1) to list.size;out+=tg.download(a)
                    if(list.size>1)LibraryStore.get(ctx).upsertCollection((collection?.let{u->"spotify:"+u.substringAfter("open.spotify.com/").replace('/',':')}?:if(card?.kind=="album")"telegram:album:"+card.artist+":"+card.name+":"+card.total else "telegram:collection:"+bot+":"+list.first().message),card?.name?:collection?.substringAfterLast('/')?.let{"Telegram collection · ${it.take(7)}"}?:"Telegram · "+list.first().title,out.map{it.id})
                };notice="${out.size} recording(s) saved";if(shouldPlay&&out.isNotEmpty())onPlay(out,0)}
                catch(t:Throwable){notice=if(t is CancellationException)"Cancelled; ${out.size} already saved" else (t.message?:"Download failed")}
                finally{progress=null}
            }
        }){Text("I have permission")}},dismissButton={TextButton(onClick={selected=emptyList()}){Text("Cancel")}})
    joining?.let{g->AlertDialog(onDismissRequest={joining=null},title={Text("Join this Telegram channel?")},text={Text(g.url+"\nThe account will join this free channel and ask the selected bot to verify membership.")},
        confirmButton={TextButton(onClick={joining=null;tg.join(g)}){Text("Join & verify")}},dismissButton={TextButton(onClick={joining=null}){Text("Cancel")}})}
    if(logout)AlertDialog(onDismissRequest={logout=false},title={Text("Disconnect Telegram?")},text={Text("This signs out and removes the device session. Imported music stays in your library.")},
        confirmButton={TextButton(onClick={logout=false;tg.logout()}){Text("Disconnect")}},dismissButton={TextButton(onClick={logout=false}){Text("Cancel")}})
}
