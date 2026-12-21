package dev.magictiles.android.sources

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.Base64
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.library.AlbumAudio
import dev.magictiles.android.library.AlbumCallback
import dev.magictiles.android.library.AlbumProtocol
import dev.magictiles.android.library.AlbumReply
import dev.magictiles.android.library.AlbumReplyParent
import dev.magictiles.android.library.ArtistAlbumReference
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.drinkless.tdlib.Client
import org.drinkless.tdlib.TdApi as T
import org.json.JSONObject
import java.io.File
import java.security.SecureRandom
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal data class TgAudio(val message: Long, val file: Int, val title: String, val artist: String, val key: String, val bytes: Long, val filename:String,val duration:Int=0,val chatId:Long=0)
internal data class TgButton(val message: Long,val label:String,val payload:ByteArray)
internal data class TgInline(val query:Long,val id:String,val label:String,val subtitle:String)
internal data class TgGate(val url:String,val label:String,val source:Long)
internal data class TgCard(val name:String,val artist:String,val total:Int,val kind:String,val message:Long)
internal data class TgState(val phase:String="Setup", val notice:String="",val busy:Boolean=false,
    val audios:List<TgAudio> = emptyList(),val choices:List<TgButton> = emptyList(),val inline:List<TgInline> = emptyList(),
    val fraction:Float?=null, val connectedBot:String="",val collection:String?=null,val gate:TgGate?=null,val card:TgCard?=null)

internal enum class ArtistAlbumPhase { Checking, Requesting, Waiting, Saving }
internal data class ArtistAlbumProgress(val phase:ArtistAlbumPhase,val count:Int,val total:Int)
internal data class ArtistAlbumOutcome(val saved:Int,val total:Int,val dispatched:Boolean)

internal object TgRules {
    const val maxAudio = 100L * 1024 * 1024
    fun accepts(chat:Long, bot:Long, baseline:Long, m:T.Message):Boolean =
        m.chatId==chat && !m.isOutgoing && m.id>baseline && (m.senderId as? T.MessageSenderUser)?.userId==bot
    fun collection(value:String):String? {
        val v=value.trim().substringBefore('?').substringBefore('#')
        if(value.length>4096 || value.any(Char::isWhitespace)) return null
        val match=Regex("""(?:spotify:(album|playlist):|(?:https://)?open\.spotify\.com/(?:intl-[a-zA-Z]{2}/)?(album|playlist)/)([A-Za-z0-9]{22})/?""").matchEntire(v) ?: return null
        return "https://open.spotify.com/"+match.groupValues[1].ifEmpty{match.groupValues[2]}+"/"+match.groupValues[3]
    }
    fun channel(raw:String):String? {
        val link=runCatching{java.net.URI(raw)}.getOrNull()?:return null
        if(link.scheme!="https"||!link.host.equals("t.me",true)||link.userInfo!=null ||link.port!=-1||link.rawQuery!=null||link.rawFragment!=null)return null
        val path=link.rawPath.removePrefix("/")
        return when{path.matches(Regex("[A-Za-z0-9_]{5,32}"))->path
            path.matches(Regex("(?:[+]|joinchat/)[A-Za-z0-9_-]+"))->raw
            else->null}
    }
    fun audio(m:T.Message):TgAudio? {
        val a=(m.content as? T.MessageAudio)?.audio?:return null; val f=a.audio?:return null
        if(!m.canBeSaved || f.id<=0 || maxOf(f.size,f.expectedSize)>maxAudio) return null
        val title=a.title.orEmpty().ifBlank{a.fileName.orEmpty().substringBeforeLast('.')}.ifBlank{"Audio"}
        return TgAudio(m.id,f.id,title.take(250),a.performer.orEmpty().take(250),f.remote?.uniqueId.orEmpty(),maxOf(f.size,f.expectedSize),a.fileName.orEmpty().substringAfterLast('/').takeLast(180),a.duration.coerceIn(0,86400),m.chatId)
    }
}

internal class TelegramSource private constructor(private val ctx:Context) {
    private val vault=DeviceVault(ctx)
    private val scope=CoroutineScope(SupervisorJob()+Dispatchers.IO)
    private val mutex=Mutex()
    private val root=File(ctx.noBackupFilesDir,"telegram")
    private val media=File(root,"files")
    private val _state=MutableStateFlow(TgState()); val state=_state.asStateFlow()
    @Volatile private var client:Client?=null
    // Bind cached account identity to this authorization epoch; it is never read from another TDLib session.
    @Volatile private var waveOwner:String?=null
    private var waveAuthEpoch=0L
    @Synchronized private fun resetWaveOwner(){waveAuthEpoch++;waveOwner=null}
    fun verifiedWaveOwner():String?=waveOwner
    private var chat=0L; private var bot=0L; private var baseline=Long.MAX_VALUE
    private var selectedSent=0L
    private var pendingSend=0L
    private val earlySends=LinkedHashMap<Long,T.Message>()
    private var activeFile=0
    private var loggingOut=false
    private var refresh:Job?=null
    private fun issue(text:String){ _state.update { it.copy(notice=text,busy=false) } }
    init { scope.launch { runCatching { if(vault.get("telegram")!=null) start() }.onFailure { issue("Could not restore the device session. Disconnect and connect again.") } } }

    fun configure(id:String, hash:String) = action {
        val n=id.trim().toIntOrNull(); require(n!=null && n>0 && hash.matches(Regex("[A-Fa-f0-9]{32}"))){"Invalid API ID or API hash"}
        val secret=ByteArray(32).also{SecureRandom().nextBytes(it)}
        vault.put("telegram",JSONObject().put("id",n).put("hash",hash).put("db",Base64.encodeToString(secret,Base64.NO_WRAP)).toString()); start()
    }
    @Synchronized private fun start() {
        if(client!=null) return
        resetWaveOwner()
        _state.update{it.copy(phase="Starting")}
        Client.execute(T.SetLogVerbosityLevel(0))
        client=Client.create({ obj -> scope.launch { handle(obj) } },null,null)
        client!!.send(T.GetAuthorizationState(), { obj->if(obj is T.AuthorizationState) scope.launch{auth(obj)} })
    }
    private suspend fun <R:T.Object> call(f:T.Function<R>):R = withTimeout(45000) {
        suspendCancellableCoroutine { continuation ->
            val c=client?:throw IllegalStateException("Connect Telegram first")
            c.send(f) { obj ->
                if(continuation.isActive) {
                    if(obj is T.Error) continuation.resumeWithException(IllegalStateException("Telegram request failed (${obj.code}). Check access and try again."))
                    else { @Suppress("UNCHECKED_CAST") continuation.resume(obj as R) }
                }
            }
        }
    }
    private suspend fun handle(obj:T.Object) {
        runCatching {
            when(obj){
                is T.UpdateAuthorizationState->auth(obj.authorizationState)
                is T.UpdateMessageSendSucceeded->synchronized(this){
                    if(obj.message.isOutgoing && obj.message.chatId==chat && bot!=0L) {
                        if(obj.oldMessageId==pendingSend){pendingSend=0;selectedSent=obj.message.id;ingest(obj.message)}
                        else if(earlySends.size<10)earlySends[obj.oldMessageId]=obj.message
                    }
                }
                is T.UpdateNewMessage->synchronized(this){ingest(obj.message)}
                is T.UpdateMessageContent->if(obj.chatId==chat && obj.messageId>baseline) {
                    val m=call(T.GetMessage(obj.chatId,obj.messageId)); synchronized(this){ingest(m)}
                }
                is T.UpdateFile->if(obj.file.id==activeFile){
                    val f=obj.file
                    if(f.local.downloadedSize>TgRules.maxAudio || maxOf(f.expectedSize,f.size)>TgRules.maxAudio){ cancelDownload() }
                    else {val size=maxOf(f.size,f.expectedSize); if(size>0) _state.update{it.copy(fraction=(f.local.downloadedSize.toFloat()/size).coerceIn(0f,1f))}}
                }
            }
        }.onFailure{if(it !is CancellationException) issue(it.message?:"Telegram request failed")}
    }
    @Volatile private var parametersSent=false
    private suspend fun auth(s:T.AuthorizationState) {
        if(s !is T.AuthorizationStateReady)resetWaveOwner()
        when(s) {
            is T.AuthorizationStateWaitTdlibParameters->{
                synchronized(this){if(parametersSent)return;parametersSent=true}
                val p=JSONObject(vault.get("telegram")?:return); media.mkdirs()
                try { call(T.SetTdlibParameters(false,File(root,"db").path,media.path,Base64.decode(p.getString("db"),Base64.DEFAULT),
                    true,true,true,false,p.getInt("id"),p.getString("hash"),java.util.Locale.getDefault().language.ifBlank{"en"},
                    Build.MODEL,Build.VERSION.RELEASE,"1.0")) } catch(t:Throwable){parametersSent=false;throw t}
            }
            is T.AuthorizationStateClosed->{ client=null;parametersSent=false;resetQuery()
                if(loggingOut) {vault.remove("telegram");root.deleteRecursively();loggingOut=false}
                _state.value=TgState()
            }
            else -> {
                val p=when(s){is T.AuthorizationStateWaitPhoneNumber->"Phone";is T.AuthorizationStateWaitCode->"Code"
                    is T.AuthorizationStateWaitPassword->"Password";is T.AuthorizationStateWaitEmailAddress->"Email"
                    is T.AuthorizationStateWaitEmailCode->"Email code";is T.AuthorizationStateReady->"Ready"
                    is T.AuthorizationStateLoggingOut,is T.AuthorizationStateClosing->"Closing";else->"Unsupported sign-in step"}
                _state.update{it.copy(phase=p,notice="",busy=false)}
            }
        }
    }
    fun authenticate(value:String)=action {
        when(state.value.phase){
            "Phone"->call(T.SetAuthenticationPhoneNumber(value.trim(),null))
            "Code"->call(T.CheckAuthenticationCode(value.trim()))
            "Password"->call(T.CheckAuthenticationPassword(value))
            "Email"->call(T.SetAuthenticationEmailAddress(value.trim()))
            "Email code"->call(T.CheckAuthenticationEmailCode(T.EmailAddressAuthenticationCode(value.trim())))
            else->error("Unsupported sign-in step")
        }
    }
    fun logout()=action{
        resetWaveOwner();resetQuery();if(client==null){vault.remove("telegram");root.deleteRecursively();_state.value=TgState()}
        else {loggingOut=true;try{call(T.LogOut())}catch(e:Throwable){loggingOut=false;throw e}}
    }
    private fun action(block:suspend ()->Unit):Job=scope.launch {
        if(!mutex.tryLock()) return@launch
        try{_state.update{it.copy(busy=true,notice="")};block()}
        catch(t:Throwable){if(t !is CancellationException) issue(t.message?:"Unable to complete operation")}
        finally{_state.update{it.copy(busy=false,fraction=null)};mutex.unlock()}
    }
    @Synchronized private fun resetQuery(){refresh?.cancel(); chat=0;bot=0;baseline=Long.MAX_VALUE;selectedSent=0;pendingSend=0;earlySends.clear();
        _state.update{it.copy(audios=emptyList(),choices=emptyList(),inline=emptyList(),notice="",connectedBot="",collection=null,card=null,gate=null)}}
    fun configuredBot():String?=ctx.getSharedPreferences("tg-source-settings",Context.MODE_PRIVATE)
        .getString("bot",null)?.takeIf{it.matches(Regex("[A-Za-z0-9_]{5,32}"))}
    fun lastBot():String=configuredBot() ?: "DeezLoadApp"
    fun cancelSearch(){resetQuery()}
    fun search(handle:String,query:String,inline:Boolean)=action{
        require(query.isNotBlank() && query.length<=512){"Enter a search or a Spotify collection link"}
        val user=handle.trim().removePrefix("@");require(user.matches(Regex("[A-Za-z0-9_]{5,32}"))){"Invalid bot username"}
        resetQuery()
        val room=call(T.SearchPublicChat(user));val uid=(room.type as? T.ChatTypePrivate)?.userId?:error("Choose a public bot")
        val info=call(T.GetUser(uid));require(info.type is T.UserTypeBot){"Choose a bot, not a person"}
        ctx.getSharedPreferences("tg-source-settings",Context.MODE_PRIVATE).edit().putString("bot",user).apply()
        val last=call(T.GetChatHistory(room.id,0L,0,1,false)).messages?.maxOfOrNull{it.id}?:0L
        val link=TgRules.collection(query)
        synchronized(this){chat=room.id;bot=uid;baseline=last;_state.update{it.copy(connectedBot=user,collection=link)}}
        if(inline && link==null){
            val result=call(T.GetInlineQueryResults(uid,room.id,null,query.trim(),""))
            val rows=result.results.orEmpty().mapNotNull{item->when(item){
                is T.InlineQueryResultArticle->TgInline(result.inlineQueryId,item.id,item.title,item.description)
                is T.InlineQueryResultAudio->TgInline(result.inlineQueryId,item.id,item.audio.title,item.audio.performer)
                else->null}}.take(80)
            _state.update{it.copy(inline=rows,notice=if(rows.isEmpty())"No inline results" else "")}
        }else {
            recordOutgoing(call(T.SendMessage(room.id,null,null,null,null,T.InputMessageText(T.FormattedText(link?:query.trim(),emptyArray()),null,false))))
            follow(room.id)
        }
    }
    @Synchronized private fun recordOutgoing(m:T.Message){
        val fresh=earlySends.remove(m.id)
        when{fresh!=null->{selectedSent=fresh.id;ingest(fresh)};m.sendingState==null->{selectedSent=m.id;ingest(m)};else->pendingSend=m.id}
    }
    fun select(item:TgInline)=action{
        require(state.value.inline.contains(item) && chat!=0L)
        recordOutgoing(call(T.SendInlineQueryResultMessage(chat,null,null,null,item.query,item.id,false)))
        _state.update{it.copy(inline=emptyList())};follow(chat)
    }
    private fun follow(id:Long){
        refresh?.cancel()
        refresh=scope.launch{
            repeat(8){delay(2500);if(chat!=id)return@launch
                runCatching {call(T.GetChatHistory(id,0,0,60,false)).messages.orEmpty().reversed().forEach{m->synchronized(this@TelegramSource){ingest(m)}} }
            }
            _state.update{if(it.audios.isEmpty()&&it.choices.isEmpty()&&it.notice.isEmpty()) it.copy(notice="No new audio reply. Retry or choose another query.") else it}
        }
    }
    private fun ingest(m:T.Message){
        val selected=selectedSent>0 && m.id==selectedSent && m.chatId==chat && m.isOutgoing && m.sendingState==null && m.viaBotUserId==bot
        if(!selected && !TgRules.accepts(chat,bot,baseline,m))return
        val parent=m.replyTo as? T.MessageReplyToMessage
        if(parent!=null && (parent.chatId!=chat || (selectedSent>0 && parent.messageId!=selectedSent && parent.messageId!=state.value.card?.message && state.value.choices.none{it.message==parent.messageId})))return
        val buttonRows=(m.replyMarkup as? T.ReplyMarkupInlineKeyboard)?.rows.orEmpty().flatMap{it.asList()}
        val gate=buttonRows.firstNotNullOfOrNull{b->
            val url=(b.type as? T.InlineKeyboardButtonTypeUrl)?.url
            if(b.text.contains("join updates channel",true)&&url!=null&&TgRules.channel(url)!=null)TgGate(url,b.text.take(120),m.id)else null
        }
        val textBody=when(val ct=m.content){is T.MessageText->ct.text.text;is T.MessagePhoto->ct.caption?.text.orEmpty();else->""}
        val card=parseCard(m,textBody)
        val audio=TgRules.audio(m)
        val rows=(m.replyMarkup as? T.ReplyMarkupInlineKeyboard)?.rows.orEmpty().flatMap{it.asList()}.mapNotNull{
            val d=(it.type as? T.InlineKeyboardButtonTypeCallback)?.data?:return@mapNotNull null
            if(d.isEmpty()||d.size>192 || Regex("""(?i)\bzip\b""").containsMatchIn(it.text))null else TgButton(m.id,it.text.take(160),d)
        }.take(60)
        val text=(m.content as? T.MessageText)?.text?.text?.take(600)
        _state.update{s->s.copy(audios=if(audio==null)s.audios else (s.audios.filterNot{it.message==m.id}+audio).sortedBy{it.message}.takeLast(500),
            choices=(s.choices.filterNot{it.message==m.id}+rows).takeLast(100),notice=text?:s.notice,gate=gate?:s.gate,card=card?:s.card)}
    }
    private fun parseCard(m:T.Message,body:String):TgCard?{
        if(body.length !in 3..12000)return null
        fun field(key:String)=Regex("(?im)^.{0,8}"+key+"\\s*[:：]\\s*(.+?)\\s*$").find(body)?.groupValues?.get(1)?.trim()?.take(250)
        val t=field("Album")?:field("Playlist")?:return null
        val kind=if(field("Album")!=null)"album" else "playlist"
        val expected=state.value.collection
        if(expected!=null){
            if(!expected.contains("/$kind/"))return null
            val preview=(m.content as? T.MessageText)?.linkPreview?.url
            if(!preview.isNullOrBlank()&&TgRules.collection(preview)!=expected)return null
            if((t.startsWith("http")||t.startsWith("spotify:")) && TgRules.collection(t)!=expected)return null
        }
        val total=(field("Tracks?")?:field("Total tracks?")?:return null).filter(Char::isDigit).toIntOrNull()?.takeIf{it in 1..10000}?:return null
        val label=if(t.startsWith("http")||t.startsWith("spotify:"))(m.content as? T.MessageText)?.linkPreview?.title.orEmpty().ifBlank{"Spotify · "+t.takeLast(6)} else t
        return TgCard(label,field("Artists?").orEmpty(),total,kind,m.id)
    }
    /** The precise verified invite is shown to the person first. Never join a paid invite. */
    fun join(g:TgGate)=action {
        require(state.value.gate==g){"Channel invitation changed"}
        val link=TgRules.channel(g.url)?:error("Invalid Telegram channel")
        val id=if(link.startsWith("https:")){
            val info=call(T.CheckChatInviteLink(g.url));require(info.type is T.InviteLinkChatTypeChannel && info.subscriptionInfo==null){"Only free Telegram channels are supported"}
            val result=call(T.JoinChatByInviteLink(g.url))
            (result as? T.ChatJoinResultSuccess)?.chatId?:error("Channel membership not yet confirmed")
        }else{
            val target=call(T.SearchPublicChat(link));require((target.type as? T.ChatTypeSupergroup)?.isChannel==true){"This invitation is not a channel"}
            call(T.JoinChat(target.id));target.id
        }
        val self=call(T.GetMe());val status=call(T.GetChatMember(id,T.MessageSenderUser(self.id))).status
        require(status is T.ChatMemberStatusMember || status is T.ChatMemberStatusAdministrator || (status is T.ChatMemberStatusCreator && status.isMember) || (status is T.ChatMemberStatusRestricted && status.isMember)){"Channel membership not yet confirmed"}
        val check=state.value.choices.firstOrNull{it.message==g.source && (it.label.equals("check",true) || it.label.contains("✅")||it.label.contains("✔"))}
        if(check!=null)call(T.GetCallbackQueryAnswer(chat,check.message,T.CallbackQueryPayloadData(check.payload)))
        _state.update{it.copy(gate=null,notice="Channel joined. Search again if the provider has not responded.")};follow(chat)
    }
    fun choose(item:TgButton)=action{
        require(state.value.choices.any{it.message==item.message && it.payload.contentEquals(item.payload)})
        call(T.GetCallbackQueryAnswer(chat,item.message,T.CallbackQueryPayloadData(item.payload)));follow(chat)
    }
    fun cancelDownload(){
        val file=activeFile; if(file!=0){activeFile=0;client?.send(T.CancelDownloadFile(file,false),null)}
    }
    private suspend fun resolveBot(handle:String):Pair<Long,Long>{
        check(state.value.phase=="Ready"){"Connect Telegram first"}
        val name=handle.removePrefix("@")
        require(name.matches(Regex("[A-Za-z0-9_]{5,32}"))){"Invalid bot username"}
        val room=call(T.SearchPublicChat(name))
        val id=(room.type as? T.ChatTypePrivate)?.userId?:error("Choose a private bot chat")
        require(call(T.GetUser(id)).type is T.UserTypeBot){"Choose a bot, not a person"}
        return room.id to id
    }
    suspend fun waveAccountIdentity():String=withContext(Dispatchers.IO){
        require(state.value.phase=="Ready"){"Connect Telegram first"}
        val epoch=synchronized(this@TelegramSource){waveAuthEpoch}
        val owner=call(T.GetMe()).id.takeIf{it>0}?.toString()?:error("Telegram account unavailable")
        synchronized(this@TelegramSource){
            require(waveAuthEpoch==epoch&&state.value.phase=="Ready"){"Telegram account changed"}
            waveOwner=owner
        }
        owner
    }
    /** Result token belongs to this verified private bot, not the manual browser's result set. */
    data class WaveOption(val room:Long,val sender:Long,val query:Long,val result:String,val title:String,val artist:String,val seconds:Int)
    suspend fun waveSuggestions(handle:String,query:String):List<WaveOption> =
        inlineAudioSuggestions(handle,query,30..480,distinct=true)
    /** User-authorized artist lookup preserves competing versions for ambiguity checks. */
    suspend fun artistSuggestions(handle:String,query:String):List<WaveOption> =
        inlineAudioSuggestions(handle,query,1..3600,distinct=false)
    private suspend fun inlineAudioSuggestions(handle:String,query:String,durationRange:IntRange,distinct:Boolean):List<WaveOption> =
        withContext(Dispatchers.IO){mutex.withLock{
            require(dev.magictiles.android.wave.WaveRank.validQuery(query))
            val (room,sender)=resolveBot(handle);ensureActive()
            val inline=call(T.GetInlineQueryResults(sender,room,null,query.trim(),""))
            inline.results.orEmpty().mapNotNull{item->
                when(item){
                    is T.InlineQueryResultAudio->WaveOption(room,sender,inline.inlineQueryId,item.id,item.audio.title.orEmpty(),item.audio.performer.orEmpty(),item.audio.duration)
                    is T.InlineQueryResultArticle->{
                        val artist=Regex("""(?im)(?:^|[\n|;])\s*(?:Artist|Артист|Исполнитель)\s*:\s*([^\n|;]+)""").find(item.description.orEmpty())?.groupValues?.get(1)?.trim()
                        if(artist.isNullOrBlank()||Regex("""(?im)^\s*(?:album|playlist|альбом|плейлист)\s*:""").containsMatchIn(item.description.orEmpty())) null
                        else WaveOption(room,sender,inline.inlineQueryId,item.id,item.title.orEmpty(),artist,0)
                    }
                    else->null
                }
            }.filter{dev.magictiles.android.wave.WaveRank.validQuery(it.title)&&dev.magictiles.android.wave.WaveRank.validQuery(it.artist)&&(it.seconds==0||it.seconds in durationRange)}
                .let{results->if(distinct)results.distinctBy{dev.magictiles.android.wave.WaveRank.identity(it.title,it.artist)}.take(16) else results}
        }}
    /** Post one chosen suggestion, then accept only fresh permitted audio from that bot matching its exact title and artist. */
    suspend fun waveResolve(handle:String,selected:WaveOption):TgAudio?=
        resolveInlineAudio(handle,selected,30..480,null)
    suspend fun artistResolve(handle:String,selected:WaveOption,account:String):TgAudio?=
        resolveInlineAudio(handle,selected,1..3600,account)
    private suspend fun resolveInlineAudio(handle:String,selected:WaveOption,durationRange:IntRange,account:String?):TgAudio?=
        withContext(Dispatchers.IO){mutex.withLock{
            if(account!=null)require(lastBot()==handle&&waveAccountIdentity()==account){"Telegram account or bot changed"}
            val (room,sender)=resolveBot(handle);require(room==selected.room&&sender==selected.sender)
            val last=call(T.GetChatHistory(room,0,0,1,false)).messages.orEmpty().maxOfOrNull{it.id}?:0
            ensureActive()
            call(T.SendInlineQueryResultMessage(room,null,null,null,selected.query,selected.result,false))
            val result=withTimeoutOrNull(14_000L){
                var match:TgAudio?=null
                while(match==null){
                    delay(1100)
                    match=call(T.GetChatHistory(room,0,0,40,false)).messages.orEmpty().asSequence().filter{TgRules.accepts(room,sender,last,it)}
                        .mapNotNull(TgRules::audio).filter{a->a.duration in durationRange&&(selected.seconds==0||kotlin.math.abs(a.duration-selected.seconds)<=12)
                        &&dev.magictiles.android.wave.WaveRank.norm(a.title)==dev.magictiles.android.wave.WaveRank.norm(selected.title)
                        &&dev.magictiles.android.wave.WaveRank.norm(a.artist)==dev.magictiles.android.wave.WaveRank.norm(selected.artist)}.firstOrNull()
                }
                match
            }
            result
        }}
    /** Does not send a message or inline query. Inspect only the explicitly selected bot. */
    suspend fun waveHistory(handle:String):List<TgAudio> = withContext(Dispatchers.IO){
        val (room,sender)=resolveBot(handle);val out=LinkedHashMap<Long,TgAudio>();var cursor=0L
        repeat(5){
            ensureActive();val page=call(T.GetChatHistory(room,cursor,0,90,false)).messages.orEmpty()
            for(m in page) if(TgRules.accepts(room,sender,0,m))TgRules.audio(m)?.let{a->out[a.message]=a}
            val next=page.filter{it.chatId==room}.minOfOrNull{it.id}
            if(next==null||next==cursor||out.size>=160)return@withContext out.values.toList()
            cursor=next
        };out.values.toList()
    }
    suspend fun wavePreview(handle:String,a:TgAudio):Track=withContext(Dispatchers.IO){
        mutex.withLock{
            val (room,sender)=resolveBot(handle)
            require(room==a.chatId){"Source account changed"}
            transfer(a,false,room,sender,0)
        }
    }
    /** Explicit Wave Save/Heart: revalidate permission and identity, export only the ready cached file. */
    suspend fun waveFileForSave(handle:String,account:String,a:TgAudio,verifiedUri:String,checkAccess:()->Unit):Uri=withContext(Dispatchers.IO){
        mutex.withLock{
            // A transfer can wait behind another operation. Test the live grant again inside the lock and before each read.
            checkAccess()
            require(lastBot()==handle&&waveAccountIdentity()==account){"Telegram account or bot changed"}
            checkAccess()
            val room=call(T.GetChat(a.chatId))
            val sender=(room.type as? T.ChatTypePrivate)?.userId?:error("Choose a private bot chat")
            require(room.id==a.chatId){"Source account changed"}
            checkAccess()
            val bot=call(T.GetUser(sender))
            require(bot.type is T.UserTypeBot&&bot.usernames?.activeUsernames.orEmpty().any{it.equals(handle.removePrefix("@"),true)}){
                "Telegram account or bot changed"
            }
            checkAccess()
            val message=call(T.GetMessage(room.id,a.message))
            val fresh=TgRules.audio(message)?:error("This audio cannot be saved")
            require(TgRules.accepts(room.id,sender,0,message)&&message.id==a.message&&fresh.file==a.file&&fresh.key==a.key&&
                fresh.title==a.title&&fresh.artist==a.artist&&fresh.duration==a.duration){"Source audio changed"}
            checkAccess()
            val props=call(T.GetMessageProperties(room.id,a.message))
            require(props.canBeSaved&&!props.hasProtectedContentByCurrentUser&&!props.hasProtectedContentByOtherUser){"Protected audio cannot be imported"}
            checkAccess()
            val cached=call(T.GetFile(a.file))
            require(cached.local.isDownloadingCompleted){"Preview is no longer available"}
            val path=File(cached.local.path).canonicalFile
            val uri=Uri.fromFile(path)
            require(path.path.startsWith(media.canonicalPath+File.separator)&&path.isFile&&path.length() in 1..TgRules.maxAudio&&
                (cached.size==0L||path.length()==cached.size)&&uri.toString()==verifiedUri){"Preview is no longer available"}
            checkAccess()
            require(lastBot()==handle&&waveAccountIdentity()==account){"Telegram account or bot changed"}
            checkAccess()
            uri
        }
    }
    /** Re-check source, account, permission and the selected audio before importing to private storage. */
    suspend fun artistDownload(handle:String,a:TgAudio,account:String):Track=withContext(Dispatchers.IO){mutex.withLock{
        require(lastBot()==handle&&waveAccountIdentity()==account){"Telegram account or bot changed"}
        val (room,sender)=resolveBot(handle)
        require(room==a.chatId){"Source account changed"}
        transfer(a,true,room,sender,0,strictMetadata=true)
    }}
    private fun albumText(m:T.Message):String=when(val body=m.content){
        is T.MessageText->body.text?.text.orEmpty()
        is T.MessagePhoto->body.caption?.text.orEmpty()
        else->""
    }
    private fun albumReply(m:T.Message):AlbumReply {
        val buttons=(m.replyMarkup as? T.ReplyMarkupInlineKeyboard)?.rows.orEmpty().flatMap{it.asList()}.take(101).mapNotNull{b->
            val callback=(b.type as? T.InlineKeyboardButtonTypeCallback)?.data?:return@mapNotNull null
            AlbumCallback(b.text.orEmpty().take(500),callback)
        }
        val parent=when(val p=m.replyTo) {
            is T.MessageReplyToMessage->AlbumReplyParent(p.chatId,p.messageId,p.origin!=null)
            null->null
            else->AlbumReplyParent(m.chatId,0,true)
        }
        val audio=TgRules.audio(m)?.let{a->AlbumAudio(a.file,a.key,a.title,a.artist,a.duration,true)}
        return AlbumReply(m.chatId,(m.senderId as? T.MessageSenderUser)?.userId?:0L,m.id,m.isOutgoing,
            m.paidMessageStarCount>0||m.isPaidStarSuggestedPost||m.isPaidGramSuggestedPost||m.forwardInfo!=null,
            parent,albumText(m),buttons,audio)
    }

    /**
     * The previewed Deezer edition is the only allowed request. Don't fan out per-song posts,
     * follow Join/ZIP buttons, accept unsolicited replies, or retry a callback after an uncertain send.
     */
    suspend fun artistAlbum(
        handle:String,account:String,ref:ArtistAlbumReference,onProgress:suspend(ArtistAlbumProgress)->Unit
    ):ArtistAlbumOutcome=withContext(Dispatchers.IO){mutex.withLock{
        require(ref.valid)
        suspend fun verify(){
            ensureActive()
            require(configuredBot()==handle&&waveAccountIdentity()==account){"Telegram account or bot changed"}
        }
        verify()
        val (room,sender)=resolveBot(handle)
        val library=LibraryStore.get(ctx)
        val total=ref.tracks.size
        val saved=sortedMapOf<Int,String>()
        val used=hashSetOf<String>()
        suspend fun progress(phase:ArtistAlbumPhase,count:Int=saved.size)=onProgress(ArtistAlbumProgress(phase,count,total))
        suspend fun persist(){if(saved.isNotEmpty())library.replaceCollection(ref.collectionKey,ref.title,saved.values.toList())}
        progress(ArtistAlbumPhase.Checking)
        val audioDir=File(ctx.filesDir,"LibraryMedia").canonicalFile
        val local=library.observeTracks().first().filter{track->
            val uri=Uri.parse(track.uri)
            uri.scheme=="file"&&uri.path?.let{path->runCatching{File(path).canonicalFile}.getOrNull()}
                ?.let{it.parentFile==audioDir&&it.isFile}==true
        }
        val localClaims=ref.tracks.mapIndexedNotNull{index,t->
            local.filter{AlbumProtocol.matches(it.title,it.artist,(it.durationMs/1000).toInt(),t)}
                .map{it.id}.distinct().singleOrNull()?.let{id->index to id}
        }
        for((index,id) in localClaims.groupBy{it.second}.values.mapNotNull{it.singleOrNull()}){
            saved[index]=id;used.add(id)
        }
        persist()
        val needed=ref.tracks.indices.toSet()-saved.keys
        if(needed.isEmpty())return@withLock ArtistAlbumOutcome(saved.size,total,false)

        progress(ArtistAlbumPhase.Requesting)
        val baseline=call(T.GetChatHistory(room,0,0,1,false)).messages.orEmpty().maxOfOrNull{it.id}?:0L
        verify()
        val sent=call(T.SendMessage(room,null,null,null,null,T.InputMessageText(T.FormattedText(ref.link,emptyArray()),null,false)))
        require(sent.chatId==room&&sent.isOutgoing&&albumText(sent)==ref.link&&sent.sendingState !is T.MessageSendingStateFailed){"Could not send this album request"}
        fun isRequest(m:T.Message)=m.chatId==room&&m.isOutgoing&&m.id>baseline&&m.sendingState==null&&albumText(m)==ref.link
        var request=sent.takeIf(::isRequest)?.id
        val observed=linkedMapOf<Long,T.Message>()
        suspend fun snapshot():List<AlbumReply>{
            verify()
            val now=call(T.GetChatHistory(room,0,0,100,false)).messages.orEmpty().filter{it.chatId==room&&it.id>baseline}
            now.forEach{observed[it.id]=it}
            check(observed.size<=460){"The album reply is too large"}
            if(request==null){
                val requests=observed.values.filter(::isRequest)
                check(requests.size<=1){"Telegram request is ambiguous"}
                request=requests.singleOrNull()?.id
            }
            request?.let{id->check(observed.values.none{it.isOutgoing&&it.sendingState==null&&it.id!=id}){
                "Another request interrupted this album"
            }}
            return observed.values.map(::albumReply)
        }
        var card:Long?=null
        var dispatch:Long?=null
        var dispatchAfter=0L
        var requestedList=false
        val cardDeadline=SystemClock.elapsedRealtime()+35_000
        while(SystemClock.elapsedRealtime()<cardDeadline&&dispatch==null){
            val rows=snapshot()
            val id=request
            if(id!=null){
                val replies=rows.filter{AlbumProtocol.fresh(it,room,sender,id,setOfNotNull(id,card))}
                if(card==null){
                    val cards=replies.filter{AlbumProtocol.exactCard(it,ref)}
                    check(cards.size<=1){"Multiple matching album cards were returned"}
                    card=cards.singleOrNull()?.message
                    if(card==null){
                        val lists=replies.filter{AlbumProtocol.trackList(it,ref)&&AlbumProtocol.getAll(it)!=null}
                        check(lists.size<=1){"Multiple matching album lists were returned"}
                        card=lists.singleOrNull()?.message
                    }
                }
                val existing=card
                if(existing!=null){
                    val related=replies.filter{AlbumProtocol.provesAlbum(it,ref,existing)}
                    check(related.none(AlbumProtocol::ambiguousGetAll)){"Multiple matching Get All options were returned"}
                    val choices=related.mapNotNull{row->AlbumProtocol.getAll(row)?.let{row to it}}
                    check(choices.size<=1){"Multiple matching Get All options were returned"}
                    val authorized=choices.singleOrNull()
                    if(authorized!=null){
                        val (row,button)=authorized
                        verify()
                        val checked=albumReply(call(T.GetMessage(room,row.message)))
                        val fresh=AlbumProtocol.getAll(checked)
                        require(AlbumProtocol.fresh(checked,room,sender,id,setOf(id,existing))&&
                            AlbumProtocol.provesAlbum(checked,ref,existing)&&fresh!=null&&
                            fresh.payload.contentEquals(button.payload)){"The album button changed"}
                        dispatch=row.message
                        dispatchAfter=rows.maxOf{it.message}
                        // A timed-out callback can already have been delivered. Never repeat it.
                        try{call(T.GetCallbackQueryAnswer(room,row.message,T.CallbackQueryPayloadData(fresh.payload)))}
                        catch(_:TimeoutCancellationException){currentCoroutineContext().ensureActive()}
                    }else if(!requestedList){
                        val root=replies.singleOrNull{it.message==existing&&AlbumProtocol.exactCard(it,ref)}
                        val button=root?.let(AlbumProtocol::showTracks)
                        if(root!=null&&button!=null){
                            verify()
                            val checked=albumReply(call(T.GetMessage(room,root.message)))
                            val fresh=AlbumProtocol.showTracks(checked)
                            require(AlbumProtocol.fresh(checked,room,sender,id,setOf(id))&&AlbumProtocol.exactCard(checked,ref)&&
                                fresh!=null&&fresh.payload.contentEquals(button.payload)){"The track list button changed"}
                            requestedList=true
                            try{call(T.GetCallbackQueryAnswer(room,checked.message,T.CallbackQueryPayloadData(fresh.payload)))}
                            catch(_:TimeoutCancellationException){currentCoroutineContext().ensureActive()}
                        }
                    }
                }
            }
            if(dispatch==null)delay(1800)
        }
        val sentGetAll=dispatch?:return@withLock ArtistAlbumOutcome(saved.size,total,false)
        val allowed=setOfNotNull(request,card,sentGetAll)
        val timeout=SystemClock.elapsedRealtime()+150_000
        progress(ArtistAlbumPhase.Waiting)
        var previous=emptyList<dev.magictiles.android.library.AlbumMatch>()
        var quietSince=SystemClock.elapsedRealtime()
        while(SystemClock.elapsedRealtime()<timeout){
            val replies=snapshot()
            val matches=AlbumProtocol.audioMatches(replies,room,sender,dispatchAfter,allowed,ref,needed)
            val now=SystemClock.elapsedRealtime()
            if(matches!=previous){previous=matches;quietSince=now;progress(ArtistAlbumPhase.Waiting,saved.size+matches.size)}
            val done=replies.any{reply->
                AlbumProtocol.fresh(reply,room,sender,dispatchAfter,allowed)&&reply.parent!=null&&reply.text.trim().equals("Finished",true)
            }
            if((matches.size==needed.size||done)&&now-quietSince>=4500)break
            delay(1800)
        }
        for(match in previous){
            verify()
            val metadata=ref.tracks[match.index]
            val original=observed[match.message]?:continue
            val a=TgRules.audio(original)?:continue
            progress(ArtistAlbumPhase.Saving)
            val imported=try{
                val current=call(T.GetMessage(room,a.message))
                val row=albumReply(current)
                require(AlbumProtocol.fresh(row,room,sender,dispatchAfter,allowed)&&row.audio==match.audio&&
                    AlbumProtocol.matches(a.title,a.artist,a.duration,metadata)){"Album recording changed"}
                transfer(a,true,room,sender,dispatchAfter,strictMetadata=true,expectedDurationMs=metadata.seconds*1000L)
            }catch(_:TimeoutCancellationException){currentCoroutineContext().ensureActive();null}
            catch(e:CancellationException){throw e}
            catch(_:Exception){null}
            if(imported!=null&&used.add(imported.id)){saved[match.index]=imported.id;persist();progress(ArtistAlbumPhase.Saving)}
        }
        ArtistAlbumOutcome(saved.size,total,true)
    }}
    suspend fun download(a:TgAudio,persist:Boolean=true):Track=withContext(Dispatchers.IO){
        mutex.withLock {
            require(state.value.audios.contains(a) && chat!=0L){"Search again before importing"}
            transfer(a,persist,chat,bot,baseline)
        }
    }
    private suspend fun transfer(a:TgAudio,persist:Boolean,room:Long,sender:Long,after:Long,strictMetadata:Boolean=false,expectedDurationMs:Long?=null):Track {
            val m=call(T.GetMessage(room,a.message));val fresh=TgRules.audio(m)?:error("This audio cannot be saved")
            require((TgRules.accepts(room,sender,after,m)||(room==chat && m.chatId==room && m.id==selectedSent && m.isOutgoing && m.viaBotUserId==sender && m.sendingState==null))&&fresh.file==a.file&&(a.key.isEmpty()||fresh.key==a.key)){"Source audio changed"}
            if(strictMetadata)require(fresh.title==a.title&&fresh.artist==a.artist&&fresh.duration==a.duration){"Recording metadata changed"}
            val props=call(T.GetMessageProperties(room,a.message));require(props.canBeSaved&&!props.hasProtectedContentByCurrentUser&&!props.hasProtectedContentByOtherUser){"Protected audio cannot be imported"}
            activeFile=a.file
            _state.update{it.copy(busy=true,fraction=if(a.bytes>0)0f else null)}
            return try{
                var f=call(T.DownloadFile(a.file,16,0,TgRules.maxAudio+1,false))
                withTimeout(10*60*1000L){while(!f.local.isDownloadingCompleted){ensureActive();require(activeFile==a.file){"Download cancelled"}
                    require(maxOf(f.size,f.expectedSize,f.local.downloadedSize)<=TgRules.maxAudio){"100 MiB limit exceeded"}
                    delay(450);f=call(T.GetFile(a.file))
                }}
                require(activeFile==a.file){"Download cancelled"}
                val file=File(f.local.path).canonicalFile
                require(file.path.startsWith(media.canonicalPath+File.separator) && file.isFile && file.length() in 1..TgRules.maxAudio && (f.size==0L || file.length()==f.size)){"Incomplete download"}
                if(persist){
                    val library=LibraryStore.get(ctx)
                    val name=a.filename.ifBlank{file.name}
                    val track=if(strictMetadata)library.importVerifiedFile(Uri.fromFile(file),name,a.title,a.artist,expectedDurationMs?:a.duration*1000L)
                    else library.importFile(Uri.fromFile(file),name)
                    library.setOrigin(track.id,"Telegram")
                    track
                } else Track(id="telegram:$room:${a.message}",title=a.title,artist=a.artist,uri=Uri.fromFile(file).toString(),durationMs=((m.content as? T.MessageAudio)?.audio?.duration?:0)*1000L)
            }finally{cancelDownload();_state.update{it.copy(busy=false,fraction=null)}}
    }
    companion object {
        @Volatile private var instance:TelegramSource?=null
        fun get(c:Context)=instance?:synchronized(this){instance?:TelegramSource(c.applicationContext).also{instance=it}}
    }
}
