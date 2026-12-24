package dev.magictiles.android.sources

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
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
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track
import androidx.compose.ui.text.font.FontWeight
import kotlinx.coroutines.*
import net.openid.appauth.*
import org.json.JSONObject

private tailrec fun Context.activity():Activity?=when(this){is Activity->this;is ContextWrapper->baseContext.activity();else->null}

@Composable
fun SourcesScreen(onBack:()->Unit,onPlay:(List<Track>,Int)->Unit,
    onArchiveQueue:((Track,Boolean)->Unit)?=null,gameSettings:Boolean=false,backEnabled:Boolean=true){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{CloudStore.get(ctx)}
    var section by rememberSaveable{mutableStateOf("Sources")};var kind by rememberSaveable{mutableStateOf("Files")}
    var telegramFromOnline by rememberSaveable{mutableStateOf(false)}
    var showProvider by rememberSaveable{mutableStateOf("")}
    var restoreSlotId by rememberSaveable{mutableStateOf("")}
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
    fun run(operation:CloudOperation?=null,block:suspend ()->Unit){
        if(busy)return
        busy=true;notice="";job=scope.launch{
            fun log(outcome:CloudOutcome){operation?.let{CloudActivityLog.add(ctx,it,outcome)}}
            try{block();log(CloudOutcome.Done)}
            catch(e:CancellationException){log(CloudOutcome.Cancelled);throw e}
            catch(e:Exception){log(CloudOutcome.Failed);notice=e.message?:"Source unavailable"}
            finally{busy=false}
        }
    }
    suspend fun refresh(){slots=withContext(Dispatchers.IO){store.slots()}}
    suspend fun show(s:CloudSlot){slotId=s.id;tracks=withContext(Dispatchers.IO){store.tracks(s)};filter="";section="Account"}
    fun back(){
        job?.cancel();notice=""
        section=when(section){
            "Sources"->{onBack();return}
            "Connect"->if(showProvider.isNotEmpty())"Provider" else "Sources"
            "Source folders","Remote backups"->"Account"
            "Restore remote version"->"Cloud restore"
            "Account"->if(showProvider.isNotEmpty())"Provider" else "Sources"
            "Telegram"->if(telegramFromOnline)"Online music" else "Sources"
            else->"Sources"
        }
    }

    BackHandler(enabled=backEnabled,onBack={back()})
    LaunchedEffect(Unit){refresh();if(section=="Account")slots.find{it.id==slotId}?.let{show(it)}}
    val pick=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()){uri->if(uri!=null)run(CloudOperation.Connect){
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
    fun configure(provider:String){
        kind=provider;name=provider;endpoint="";user="";password="";clientId="";notice="";section="Connect"
    }
    val providers=listOf("Google Drive","Yandex Disk","Dropbox","iCloud Drive","MEGA","Nextcloud","WebDAV","S3 / R2","Files")
    val outerAccent=sourceAccent(cloud=true)
    val cloudTitle=when(section){
        "Sources"->"CLOUD";"Provider"->if(showProvider=="WebDAV")"WebDAV / NAS" else showProvider
        "Connect"->if(kind=="WebDAV")"WebDAV / NAS" else kind
        "Account"->slots.firstOrNull{it.id==slotId}?.name?:section
        "Backups"->"Cloud backups";"Telegram"->"Telegram";else->section
    }
    Box(Modifier.fillMaxSize().background(if(section=="Online music")Color(0xff141519) else SourceBase)){
      Column(Modifier.align(Alignment.TopCenter).widthIn(max=620.dp).fillMaxSize().padding(horizontal=16.dp)){
        SourceHeader(cloudTitle,onBack=::back,close=section=="Telegram"&&!telegramFromOnline)
        if(notice.isNotEmpty())SourceLabel(notice,13,Modifier.padding(vertical=8.dp),Color.White.copy(alpha=.7f))
        if(busy){SourceTransferRail(outerAccent,null);TextButton(onClick={job?.cancel()}){Text(tr("Cancel"),color=outerAccent)}}
        if(section=="Telegram"){TelegramPanel(onPlay);return@Column}
        if(section=="Online music"){
            OnlineMusicPanel(onTelegram={telegramFromOnline=true;section="Telegram";notice=""},onArchiveQueue=onArchiveQueue){items,index->onPlay(items,index);onBack()}
            return@Column
        }
        if(section=="Backups"){BackupPanel();return@Column}
        if(section=="Cloud activity"){CloudActivityPanel();return@Column}
        if(section=="Cloud restore"){
            BackupPanel(restoreOnly=true,sources=slots,onRemote={restoreSlotId=it.id;section="Restore remote version"})
            return@Column
        }
        if(section=="Restore remote version"){
            val selected=slots.firstOrNull{it.id==restoreSlotId}
            if(selected!=null)RemoteBackupPanel(store,selected,grant={},restoreOnly=true)
            else SourceLabel(tr("Cloud no versions"),13,color=SourceOfflineMuted)
            return@Column
        }
        if(section=="Source folders"){slots.find{it.id==slotId}?.let{FolderPanel(store,it){section="Account"}};return@Column}
        if(section=="Remote backups"){slots.find{it.id==slotId}?.let{RemoteBackupPanel(store,it,{writeIntent=it})};if(writeIntent==null)return@Column}
        if(section=="Streaming and cache"){CachePanel();return@Column}
        LazyColumn(verticalArrangement=Arrangement.spacedBy(10.dp),contentPadding=PaddingValues(top=16.dp,bottom=32.dp)){
            when(section){
                "Sources"->{
                    if(gameSettings){
                        item{SourceHeading("iCloud progress")}
                        item{GameCloudUnsupportedProgress(outerAccent)}
                    }else{
                        item{SourceHeading("Music source")}
                        item{SourceCloudRow(tr("Online music"),glyph=SourceGlyph.RECORD,onClick={section="Online music";notice=""})}
                        item{SourceCloudRow("Telegram",glyph=SourceGlyph.PLANE,onClick={telegramFromOnline=false;section="Telegram";notice=""})}
                    }
                    item{SourceHeading("Music storage")}
                    itemsIndexed(providers,key={_,provider->provider}){_,provider->
                        val accounts=slots.count{it.kind==provider}
                        val detail=when{
                            provider=="iCloud Drive"->"Open an exported folder in Files"
                            provider=="MEGA"&&!MegaCloud.available->tr("Cloud setup required")
                            accounts==0->tr("Cloud not connected")
                            else->tr("Cloud accounts %lld").replace("%lld",accounts.toString())
                        }
                        SourceCloudRow(if(provider=="WebDAV")"WebDAV / NAS" else provider,detail,sourceProviderGlyph(provider),sourceProviderLogo(provider),
                            onClick={showProvider=provider;section="Provider"})
                    }
                    item{SourceHeading("Cloud management")}
                    item{SourceCloudRow(tr("Streaming and cache"),glyph=SourceGlyph.DRIVE,onClick={section="Streaming and cache"})}
                    item{SourceCloudRow(tr("Cloud backups"),glyph=SourceGlyph.BACKUP,onClick={section="Backups"})}
                    item{SourceCloudRow(tr("Cloud restore"),glyph=SourceGlyph.RESTORE,onClick={section="Cloud restore"})}
                    item{SourceCloudRow(tr("Cloud activity"),glyph=SourceGlyph.CACHE,onClick={section="Cloud activity"})}
                }
                "Provider"->{
                    if(showProvider=="iCloud Drive"){
                        item{SourceLabel("Android has no native iCloud Drive sign-in. Use a folder you exported or a document provider you have installed.",13,color=Color.White.copy(alpha=.6f))}
                        item{SourceCloudRow(tr("Cloud browse Files fallback"),glyph=SourceGlyph.FOLDER,onClick={configure("Files")})}
                    } else {
                        if(showProvider=="MEGA"&&!MegaCloud.available)item{SourceLabel("The MEGA SDK is not included in this Android build. Use a folder in Files if a document provider exposes it.",13,color=Color.White.copy(alpha=.6f))}
                        itemsIndexed(slots.filter{it.kind==showProvider},key={_,s->s.id}){_,s->
                            SourceCloudRow(s.name,store.problem(s).ifBlank{tr("Cloud configured")},SourceGlyph.PERSON,
                                onClick={run{show(s)}})
                        }
                        item{SourceCloudRow(tr(if(showProvider=="MEGA"&&!MegaCloud.available)"Cloud browse Files fallback" else "Cloud add account"),
                            glyph=if(showProvider=="MEGA"&&!MegaCloud.available)SourceGlyph.FOLDER else SourceGlyph.PLUS,arrow=false,
                            onClick={configure(if(showProvider=="MEGA"&&!MegaCloud.available)"Files" else showProvider)})}
                    }
                }
                "Connect"->{
                    item{SourceHeading("Cloud add account");Field("Account name",name){name=it}}
                    if(kind in setOf("WebDAV","Nextcloud","S3 / R2")){
                        item{Field("HTTPS endpoint"+if(kind=="S3 / R2")" (including bucket)" else "",endpoint){endpoint=it}}
                        item{Field(if(kind=="S3 / R2")"Access key ID" else "Username",user){user=it}}
                        item{Field(if(kind=="S3 / R2")"Secret access key" else "App password",password,true){password=it}}
                        if(kind=="S3 / R2")item{Field("Signing region",region){region=it}}
                        item{Button(onClick={run(CloudOperation.Connect){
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
                        item{SourceCloudRow(tr("Select folders"),glyph=SourceGlyph.FOLDER,onClick={section="Source folders"})}
                        item{SourceCloudRow(tr("Backup & sync"),glyph=SourceGlyph.BACKUP,onClick={section="Remote backups"})}
                        item{var auto by remember(s.id){mutableStateOf(store.flag(s,"autoScan"))}
                            SourceSwitch("Scan automatically while active",auto){auto=it;store.setFlag(s,"autoScan",it)}}
                        item{Row {Button(onClick={run(CloudOperation.Scan){tracks=store.scan(s){n->scope.launch{notice="Scanning · $n tracks"}};notice="${tracks.size} tracks indexed"}},enabled=!busy){Text("Scan music")};TextButton(onClick={forget=s},enabled=!busy){Text("Disconnect")}}}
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
                                if(!gameSettings)TextButton(onClick={onPlay(filtered,i)}){Text("Play")}
                                TextButton(enabled=!busy,onClick={run(CloudOperation.Pin){
                                    store.keepOffline(s,t.id)
                                    tracks=withContext(Dispatchers.IO){store.tracks(s)}
                                    notice="Saved for offline playback"
                                }}){Text("Keep offline")}
                                TextButton(enabled=!busy,onClick={run(CloudOperation.Unpin){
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
    }
    writeIntent?.let{s->AlertDialog(onDismissRequest={writeIntent=null},title={Text("Enable backup writes to ${s.name}?")},text={Text("Files are private only if this destination is private. This enables creating Spectrum archives, not deleting or editing your original music. Automatic backup and sync are separate switches.")},
        confirmButton={TextButton(onClick={writeIntent=null;grant(s)}){Text("Allow backup writes")}},dismissButton={TextButton(onClick={writeIntent=null}){Text("Cancel")}})}
    compact?.let{a->AlertDialog(onDismissRequest={compact=null},title={Text("Compact offline audio")},text={Column{
        Text("The original stays on the server and is still used for gameplay. Only the player uses the separate AAC copy.")
        Text("AAC · "+bitrate+" kbps");Slider(value=bitrate.toFloat(),onValueChange={bitrate=((it/16).toInt()*16).coerceIn(64,320)},valueRange=64f..320f,steps=15)
        val saved=CompactAudio.target(ctx,a);if(saved.isFile)Text("Saved: "+saved.length()/1024+" KiB")
    }},confirmButton={TextButton(onClick={compact=null;run{val n=CompactAudio.create(ctx,a,bitrate);notice="Saved compact copy · "+n/1024+" KiB"}}){Text("Save")}},dismissButton={TextButton(onClick={compact=null}){Text("Cancel")}})}
    forget?.let{s->AlertDialog(onDismissRequest={forget=null},title={Text("Disconnect ${s.name}?")},text={Text("The provider keeps its originals. This device will no longer read from this source.")},
        confirmButton={TextButton(onClick={forget=null;run(CloudOperation.Disconnect){withContext(Dispatchers.IO){store.forget(s)};refresh();section="Sources"}}){Text("Disconnect")}},dismissButton={TextButton(onClick={forget=null}){Text("Cancel")}})}
}

@Composable private fun Field(label:String,value:String,hidden:Boolean=false,change:(String)->Unit){
    OutlinedTextField(value,change,singleLine=true,label={Text(label)},modifier=Modifier.fillMaxWidth().padding(vertical=3.dp),
        visualTransformation=if(hidden)PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions=KeyboardOptions(keyboardType=if(hidden) KeyboardType.Password else KeyboardType.Text))
}

/**
 * Apple's progress entitlement is not made into a fake Android preference. Provider/storage
 * pages, credentials and existing backup/cache behavior stay in the shared Sources workflow.
 */
@Composable private fun GameCloudUnsupportedProgress(accent:Color){
    val sync=tr("Sync progress")
    val now=tr("Sync now")
    val quiet=Color.White.copy(alpha=.45f)
    val spectrum=LocalAppearance.current==Appearance.Spectrum
    val switchShape=if(spectrum)androidx.compose.ui.graphics.RectangleShape else androidx.compose.foundation.shape.CircleShape
    val explanation=if(LocalConfiguration.current.locales[0].language=="ru")
        "Синхронизация игрового прогресса через iCloud доступна только на устройствах Apple."
        else "iCloud game progress is available only on Apple devices."
    Column(Modifier.fillMaxWidth().padding(bottom=2.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
        Row(Modifier.fillMaxWidth().heightIn(min=44.dp).semantics(mergeDescendants=true){
            contentDescription=sync;role=Role.Switch;toggleableState=ToggleableState.Off;disabled()
        },verticalAlignment=Alignment.CenterVertically){
            SourceLabel(sync,15,Modifier.weight(1f),quiet)
            Box(Modifier.size(if(spectrum)42.dp else 51.dp,if(spectrum)23.dp else 31.dp)
                .background(Color.White.copy(alpha=.12f),switchShape).padding(4.dp),contentAlignment=Alignment.CenterStart){
                Box(Modifier.size(if(spectrum)15.dp else 23.dp).background(Color.White.copy(alpha=.36f),switchShape))
            }
        }
        Box(Modifier.heightIn(min=44.dp).semantics{contentDescription=now;role=Role.Button;disabled()},contentAlignment=Alignment.CenterStart){
            SourceLabel(now,15,color=accent.copy(alpha=.45f))
        }
        SourceLabel(explanation,12,color=Color.White.copy(alpha=.65f))
    }
}

@Composable private fun TelegramPanel(onPlay:(List<Track>,Int)->Unit){
    val ctx=LocalContext.current;val tg=remember{TelegramSource.get(ctx)};val s by tg.state.collectAsState()
    val scope=rememberCoroutineScope()
    var apiId by remember{mutableStateOf("")};var hash by remember{mutableStateOf("")};var input by remember{mutableStateOf("")}
    var handle by rememberSaveable{mutableStateOf("DeezLoadApp")};var query by rememberSaveable{mutableStateOf("")};var useInline by rememberSaveable{mutableStateOf(true)}
    val account=remember(ctx){AccountClient.get(ctx)}
    fun owner()=account.profile.value?.optString("id")?.takeIf{it.isNotBlank()}
    val accountProfile by account.profile.collectAsState()
    val accountId=accountProfile?.optString("id")?.takeIf{it.isNotBlank()}
    var pending by remember{mutableStateOf<TelegramBatchPlan?>(null)}
    var runner by remember{mutableStateOf<TelegramBatch?>(null)}
    val batch=runner?.state?.collectAsState()?.value
    val inTransfer=batch?.running==true
    var notice by remember{mutableStateOf("")};var logout by remember{mutableStateOf(false)};var joining by remember{mutableStateOf<TgGate?>(null)}
    fun requestImport(tracks:List<TgAudio>,start:Boolean){
        if(!inTransfer&&!s.busy)pending=TelegramBatchPlan.create(tg.state.value,owner(),tracks,start)
    }
    fun clearTransfer(){
        runner?.cancel()
        runner=null
        pending=null
    }
    LaunchedEffect(s.phase,s.connectedBot,s.collection,s.card?.message,s.gate,accountId){
        if(runner?.plan?.origin?.matches(tg.state.value,owner())==false)clearTransfer()
        if(pending?.origin?.matches(tg.state.value,owner())==false)pending=null
    }
    val accent=sourceAccent()
    val apple=LocalAppearance.current!=Appearance.Spectrum
    LaunchedEffect(s.phase){input=""}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=30.dp)){
        if(s.phase!="Ready"){
            item{Box(Modifier.padding(top=14.dp,bottom=16.dp)){TelegramConnectionArt(s.phase)}}
            item{Column(Modifier.padding(bottom=18.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                SourceLabel(tr("Telegram connection title"),32,weight=FontWeight.Black,italic=!apple)
                SourceLabel(tr("Telegram connection subtitle"),12,color=SourceOfflineMuted)
            }}
        }
        if(notice.isNotBlank())item{Text(notice,style=MaterialTheme.typography.bodySmall)}
        if(s.notice.isNotBlank())item{Text(s.notice,style=MaterialTheme.typography.bodySmall)}
        if(s.phase=="Setup"){
            item{SourceLabel(tr("Telegram local session"),12,color=SourceOfflineMuted,modifier=Modifier.padding(bottom=8.dp))}
            item{TelegramSourceField("API ID",apiId,KeyboardType.Number){apiId=it.filter(Char::isDigit).take(9)}}
            item{TelegramSourceField("API hash",hash,KeyboardType.Password,secret=true){hash=it.take(128)}}
            item{TelegramSourceAction(tr("Connect Telegram"),enabled=!s.busy&&apiId.isNotBlank()&&hash.isNotBlank()){
                tg.configure(apiId,hash);hash=""
            }}
        }else if(s.phase=="Ready"){
            item{Field("Public music bot",handle){handle=it}}
            item{Field("Song, artist, Spotify album or playlist",query){query=it}}
            item{Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Switch(useInline,{useInline=it});Text(" Inline search")}}
            item{Row{
                Button(onClick={notice="";clearTransfer();tg.search(handle,query,useInline)},enabled=!s.busy&&!inTransfer&&query.isNotBlank()){Text("Search")}
                TextButton(onClick={logout=true},enabled=!inTransfer&&!s.busy){Text("Disconnect")}
            }}
            s.gate?.let{gate->item{OutlinedButton(onClick={joining=gate},enabled=!inTransfer&&!s.busy){Text(gate.label)}}}
            s.card?.let{card->item{TelegramCollectionHeader(card,batch?.saved?.takeIf{runner?.plan?.collectionKey!=null})}}
            itemsIndexed(s.inline){_,a->OutlinedCard(onClick={clearTransfer();tg.select(a)},enabled=!inTransfer&&!s.busy,
                modifier=Modifier.fillMaxWidth()){Column(Modifier.padding(12.dp)){Text(a.label);Text(a.subtitle,style=MaterialTheme.typography.bodySmall)}}}
            itemsIndexed(s.choices){_,c->OutlinedButton(onClick={clearTransfer();tg.choose(c)},enabled=!s.busy&&!inTransfer){Text(c.label)}}
            if(s.audios.size>1&&batch==null)item{
                TelegramSourceAction(tr("Get all"),enabled=!s.busy,collection=true){requestImport(s.audios,false)}
            }
            if(batch!=null)item{
                TelegramBatchControls(batch,s.fraction,accent,canRetry=!s.busy,
                    onCancel={runner?.cancel()},onRetry={runner?.start()})
            }
            val transferRows=batch?.rows.orEmpty().associateBy{it.audio.message}
            itemsIndexed(s.audios,key={_,a->a.message}){_,a->
                val entered=transferRows[a.message]
                if(entered!=null)TelegramBatchStatusRow(entered,accent,s.fraction,duringBatch=inTransfer,canRetry=!s.busy,
                    onRetry={runner?.start(a.message)})
                else OutlinedCard(Modifier.fillMaxWidth()){
                    Column(Modifier.padding(12.dp)){
                        Text(a.title);Text(a.artist,style=MaterialTheme.typography.bodySmall)
                        Row{
                            TextButton(onClick={requestImport(listOf(a),true)},enabled=!s.busy&&!inTransfer){Text("Download & play")}
                            TextButton(onClick={requestImport(listOf(a),false)},enabled=!s.busy&&!inTransfer){Text("Import")}
                        }
                    }
                }
            }
        }else {
            if(s.phase in listOf("Phone","Code","Email","Email code","Password")){
                val prompt=when(s.phase){"Phone"->"Phone number";"Code"->"Telegram login code";"Password"->"Telegram two-step password";else->s.phase}
                val action=when(s.phase){"Phone"->"Telegram request code";"Code"->"Telegram confirm code";"Password"->"Telegram sign in";else->"Continue"}
                val keyboard=when(s.phase){"Phone"->KeyboardType.Phone;"Code","Email code"->KeyboardType.NumberPassword;"Email"->KeyboardType.Email;else->KeyboardType.Password}
                item{TelegramSourceField(prompt,input,keyboard,s.phase in setOf("Code","Email code","Password"),
                    enabled=!s.busy,canReveal=s.phase=="Password"){input=it.take(256)}}
                item{TelegramSourceAction(tr(action),enabled=!s.busy&&input.isNotBlank()){tg.authenticate(input)}}
            }else item{SourceTransferRail(accent,null)}
            item{TextButton(onClick={logout=true}){Text("Disconnect")}}
        }
    }
    pending?.let{plan->
        AlertDialog(onDismissRequest={pending=null},title={Text("Import authorized audio?")},
            text={Text("Confirm you have permission to save ${plan.rows.size} recording(s). Protected messages are never imported.")},
            confirmButton={TextButton(onClick={
                pending=null
                val latest=tg.state.value
                if(latest.busy || !plan.origin.matches(latest,owner()) || !latest.audios.containsAll(plan.rows)){
                    notice="This Telegram result changed. Search again to import."
                }else {
                    val store=LibraryStore.get(ctx)
                    val worker=TelegramBatch(plan,scope,eligible={plan.origin.matches(tg.state.value,owner())},
                        download={tg.download(it)},persist={ids->
                            plan.collectionKey?.let{key->store.upsertCollection(key,plan.name,ids)}
                        },onPlay={onPlay(listOf(it),0)})
                    runner=worker
                    worker.start()
                }
            }){Text("I have permission")}},dismissButton={TextButton(onClick={pending=null}){Text(tr("Cancel"))}})
    }
    joining?.let{g->AlertDialog(onDismissRequest={joining=null},title={Text("Join this Telegram channel?")},text={Text(g.url+"\nThe account will join this free channel and ask the selected bot to verify membership.")},
        confirmButton={TextButton(onClick={joining=null;tg.join(g)}){Text("Join & verify")}},dismissButton={TextButton(onClick={joining=null}){Text("Cancel")}})}
    if(logout)AlertDialog(onDismissRequest={logout=false},title={Text("Disconnect Telegram?")},text={Text("This signs out and removes the device session. Imported music stays in your library.")},
        confirmButton={TextButton(onClick={logout=false;clearTransfer();tg.logout()}){Text("Disconnect")}},dismissButton={TextButton(onClick={logout=false}){Text("Cancel")}})
}
