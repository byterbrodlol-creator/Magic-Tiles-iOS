package dev.magictiles.android.game

import android.annotation.SuppressLint
import android.content.Context
import android.os.SystemClock
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.*
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.AccountClient
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

internal fun matchNow()=SystemClock.elapsedRealtimeNanos()/1e9
internal fun json(vararg values:Pair<String,Any?>)=JSONObject().also{j->values.forEach{(k,v)->if(v!=null)j.put(k,v)}}
internal fun JSONArray?.objects()=this?.let{a->(0 until a.length()).mapNotNull{a.optJSONObject(it)}}.orEmpty()
internal data class MatchStart(val material:MatchMaterial,val at:Double,val round:Int)

internal class MatchRooms(private val context:Context,private val scope:CoroutineScope) {
    private val account=AccountClient.get(context)
    private val http=OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
        .connectTimeout(12,TimeUnit.SECONDS).readTimeout(20,TimeUnit.SECONDS).pingInterval(10,TimeUnit.SECONDS).build()
    private data class Session(val id:String,val code:String,val token:String)
    private data class Event(val type:String,val data:String="")
    private data class Transfer(val window:MatchWindow,val request:String,val relay:Boolean)
    private var session:Session?=null
    private var loop:Job?=null
    private var rtc:MatchRtc?=null
    private var timeout:Job?=null
    private var serve:Job?=null
    private val openRequests=HashMap<String,String>()
    private var ice=JSONArray()
    private var socket:WebSocket?=null
    private var files:MatchFiles?=null
    private var pending:MatchFiles?=null
    private var transfer:Transfer?=null
    private var relay=false
    private var sequence=0L
    private var roundSent=0
    private var generation=0L
    private val offsets=ArrayDeque<Pair<Double,Double>>()
    private val pendingSignals=ArrayDeque<Triple<String,String,String>>()
    private var lastProgress=0.0
    private var retry=0
    private var lastState=0.0
    private var statsLoop:Job?=null
    private var rtcEvents:Job?=null
    private var latestStats:JSONObject?=null
    private val events=ArrayDeque<JSONObject>()

    var room by mutableStateOf<JSONObject?>(null)
        private set
    var material by mutableStateOf<MatchMaterial?>(null)
        private set
    var match by mutableStateOf<MatchStart?>(null)
        private set
    var status by mutableStateOf("")
        private set
    var busy by mutableStateOf(false)
        private set
    var connected by mutableStateOf(false)
        private set
    var receiving by mutableStateOf(false)
        private set
    var progress by mutableFloatStateOf(0f)
        private set
    val inRoom get()=room!=null || session!=null
    val signedIn=account.profile
    val members get()=room?.optJSONArray("members").objects()
    val player get()=session?.id.orEmpty()
    val code get()=session?.code.orEmpty()
    val host get()=room?.optString("host")==session?.id && session!=null
    val me get()=members.firstOrNull{it.optString("id")==player}
    val phase get()=room?.optString("phase").orEmpty()
    val offer get()=runCatching{room?.optJSONObject("song")?.let(MatchOffer::decode)}.getOrNull()

    fun init(){scope.launch{runCatching{account.initialize()}.onFailure{status=it.localizedMessage.orEmpty()}}}
    fun attachRtc(view:WebView) {
        rtcEvents?.cancel()
        val messages=Channel<Triple<String,String,String>>(128)
        rtc=MatchRtc(view){p,k,v->messages.trySend(Triple(p,k,v))}
        rtcEvents=scope.launch{for((p,k,v) in messages)onRtc(p,k,v)}
    }
    fun create(code:String?=null,invitation:String?=null) {
        if(busy||session!=null)return
        if(code!=null&&!code.matches(Regex("[0-9]{6}"))){status="Enter a six-digit room code.";return}
        if(invitation!=null && (code==null || !invitation.matches(Regex("[0-9a-f]{32}")))){status="Invalid invitation.";return}
        busy=true;status="Connecting…"
        val revision=++generation
        loop=scope.launch {
            try {
                val access=account.tokenFor(AccountClient.SERVER)
                val route=AccountClient.SERVER+"/v2/rooms"+if(code==null) "" else "/$code/join"
                val request=Request.Builder().url(route).header("Authorization","Bearer $access")
                    .post(json("v" to 1,"chartFormat" to 4,"relay" to 1,"invitation" to invitation).toString().toRequestBody("application/json".toMediaType())).build()
                val j=withContext(Dispatchers.IO){
                    http.newCall(request).execute().use{r->
                        val b=JSONObject(r.peekBody(128*1024).string())
                        check(r.code==200){b.optString("error","Could not enter the room.")}
                        b
                    }
                }
                check(j.getInt("v")==1)
                val s=Session(j.getString("id"),j.getString("code"),j.getString("token"))
                UUID.fromString(s.id);check(s.code.matches(Regex("[0-9]{6}")) && s.token.isNotBlank())
                if(revision!=generation)return@launch
                session=s;sequence=0;roundSent=0;busy=false
                connect(s)
            } catch(e:CancellationException){throw e}
            catch(e:Exception){if(revision==generation){reset(false);status=e.localizedMessage?:"Connection failed."}}
            finally {if(revision==generation)busy=false}
        }
    }
    private suspend fun connect(s:Session) {
        var lost=matchNow();var wait=600L
        while(currentCoroutineContext().isActive&&session==s) {
            if(matchNow()-lost>45) error("Connection expired. Join the room again.")
            val access=try{account.tokenFor(AccountClient.SERVER)}catch(e:CancellationException){throw e}catch(e:Exception){
                if(account.profile.value==null)throw e
                delay(wait);continue
            }
            val url=AccountClient.SERVER.replaceFirst("https:","wss:")+"/v2/rooms/${s.code}/connect"
            val request=Request.Builder().url(url).header("Authorization","Bearer ${s.token}")
                .header("X-Account-Authorization","Bearer $access").build()
            val incoming=Channel<Event>(256)
            val conn=http.newWebSocket(request,object:WebSocketListener(){
                private fun offer(w:WebSocket,event:Event) {if(incoming.trySend(event).isFailure)w.cancel()}
                override fun onOpen(webSocket:WebSocket,response:Response)=offer(webSocket,Event("open"))
                override fun onMessage(webSocket:WebSocket,text:String){if(text.length<=256*1024)offer(webSocket,Event("text",text))}
                override fun onClosed(webSocket:WebSocket,code:Int,reason:String){offer(webSocket,Event("close",if(code==4003) reason.ifBlank{"Sign in again."} else ""));incoming.close()}
                override fun onClosing(webSocket:WebSocket,code:Int,reason:String){webSocket.close(code,null)}
                override fun onFailure(webSocket:WebSocket,t:Throwable,response:Response?){offer(webSocket,Event("close",if(response?.code==401||response?.code==403)"Sign in again." else ""));incoming.close()}
            })
            socket=conn
            var pings:Job?=null
            try {
                for(e in incoming) when(e.type) {
                    "open"->{
                        connected=true;status="";wait=600L;offsets.clear()
                        send("sync");send("turn")
                        pings=scope.launch{var i=0;while(connected&&socket===conn){
                            send("ping",json("sent" to matchNow()*1000,"rtt" to (offsets.minOfOrNull{it.second}?:0.0).toInt()))
                            delay(if(++i<=4)350L else 3000L)
                        }}
                    }
                    "text"->runCatching{process(JSONObject(e.data))}.onFailure{if(it is CancellationException)throw it else status=it.localizedMessage.orEmpty()}
                    "close"->{if(e.data.isNotBlank())error(e.data);break}
                }
            } finally {pings?.cancel();conn.cancel();incoming.cancel();if(socket===conn)socket=null}
            if(connected)lost=matchNow()
            connected=false;status="Connection lost. Reconnecting…"
            timeout?.cancel();transfer=null
            delay(wait);wait=(wait*1.6).toLong().coerceAtMost(6000)
        }
    }
    private fun send(type:String,j:JSONObject=JSONObject()) {
        if(!connected)return
        socket?.send(j.put("type",type).put("v",1).put("seq",++sequence).toString())
    }
    private suspend fun process(j:JSONObject) {
        if(j.optInt("v")!=1)return
        when(j.optString("type")) {
            "room"->{
                room=j
                val next=offer
                val staged=pending
                if(host && staged!=null && next?.id==staged.offer.id){
                    files?.let{if(it!==staged)it.close()};files=staged;pending=null
                    material=withContext(Dispatchers.IO){staged.material(context,player)}
                    busy=false;status="Song and map verified."
                }
                if(files?.offer?.id!=next?.id){
                    files?.close();files=null;material=null;receiving=false;timeout?.cancel();transfer=null;rtc?.command("","closeAll","",ice)
                    if(next!=null&&!host){
                        val f=MatchFiles.guest(context,next)
                        files=f
                        val library=dev.magictiles.android.library.LibraryStore.get(context)
                        val existing=library.findTrack(next.parts.getValue(2).sha)
                        if(existing!=null){
                            withContext(Dispatchers.IO){runCatching{f.importAudio(context,android.net.Uri.parse(existing.uri))}}
                            progress=f.fraction().toFloat()
                        }
                    }
                }
                if(material!=null && phase=="lobby" && me?.optBoolean("loaded")==false) announceLoaded()
                if(receiving && transfer==null && phase=="lobby") beginTransfer()
                if(phase=="match"){startIfReady();flushStats()}
                if(phase=="results"){match=null;statsLoop?.cancel();events.clear();latestStats=null;scope.launch{runCatching{account.sync()}}}
            }
            "pong"->{
                val now=matchNow()*1000;val sent=j.getDouble("sent");val elapsed=now-sent
                if(elapsed in 0.0..60000.0){
                    offsets.addLast((j.getDouble("server")-(now+sent)/2) to elapsed)
                    if(offsets.size>12)offsets.removeFirst()
                    startIfReady()
                }
            }
            "error"->{status=j.optString("message","Room request failed.");pending?.close();pending=null;busy=false}
            "closed"->{val reason=j.optString("message","Room closed.");reset(false);status=reason;throw CancellationException(reason)}
            "stats"->{
                if(j.optInt("round")!=room?.optInt("round"))return
                val id=j.optString("id");val update=j.optJSONObject("stats")?:return
                replaceMember(id){it.put("stats",update)}
                if(id==player) flushStats()
            }
            "pingState"->replaceMember(j.optString("id")){it.put("ping",j.optInt("ping"))}
            "turn"->{
                ice=j.optJSONArray("ice")?:JSONArray()
                while(pendingSignals.isNotEmpty()){
                    val (peer,kind,v)=pendingSignals.removeFirst();signal(peer,kind,v)
                }
                if(receiving&&!relay&&transfer==null) dial()
            }
            "signal"->if(j.optString("song")==offer?.id) {
                val p=j.optString("from");val data=j.optJSONObject("data")?:return
                val k=data.optString("kind");val v=data.optString("value")
                if(k in setOf("offer","answer","ice") && v.length<=16000 && (!relay||host)){
                    if(ice.length()==0 && host){
                        if(pendingSignals.size<64)pendingSignals.addLast(Triple(p,k,v))
                        send("turn")
                    } else signal(p,k,v)
                }
            }
            "relayRequest"->if(host&&j.optString("song")==material?.offer?.id) {
                val p=j.optString("from");val request=j.optString("request")
                if(runCatching{UUID.fromString(request)}.isSuccess) serve(p,request,MatchWindow(j.optInt("kind",-1),j.optInt("first",-1),j.optInt("count")))
            }
            "relayChunk"->if(receiving&&j.optString("song")==offer?.id&&transfer?.request==j.optString("request"))receive(j.getString("packet"))
        }
    }
    private fun signal(peer:String,kind:String,value:String){
        if(host&&kind=="offer")rtc?.command(peer,"reset","",ice)
        rtc?.command(peer,kind,value,ice)
    }
    private fun replaceMember(id:String,update:(JSONObject)->Unit) {
        val copy=room?.let{JSONObject(it.toString())}?:return
        copy.optJSONArray("members").objects().firstOrNull{it.optString("id")==id}?.let(update)
        room=copy
    }
    fun publish(track:Track,d:Difficulty,mode:MatchMode,lyrics:String) {
        if(!host||busy||phase!="lobby"||!connected)return
        busy=true;status="Preparing shared song…"
        val revision=generation
        scope.launch{
            try {
                dev.magictiles.android.library.LibraryStore.get(context).requireShareableAudio(track.id)
                val roster=members.map{it.optString("id")}.sorted()
                val stemmed=if(mode==MatchMode.ENSEMBLE){
                    check(roster.size in 2..4 && members.all{it.optInt("maxChartFormat",1)>=4}){"Ensemble requires 2–4 compatible players."}
                    DemucsStems.analyze(context,track){}
                } else null
                val phonon=if(stemmed==null && context.getSharedPreferences("interface",0).getString("engine","Adaptive")=="Phonon"){
                    check(members.all{it.optInt("maxChartFormat",1)>=2}){"Every player needs a Phonon-compatible build."}
                    PhononEngine.analyze(context,track){}
                }else if(stemmed!=null)PhononEngine.analyze(context,track){} else null
                val analysis=phonon?.gameAnalysis() ?: AdaptiveAudio.analyze(context,android.net.Uri.parse(track.uri)){}
                val assigned=stemmed?.let{s->EnsemblePlanner.assign(s.active.associateWith{s.chart(setOf(it),d)},roster){s.chart(it,d)}}.orEmpty()
                val notes=assigned.firstOrNull()?.notes ?: phonon?.chart(d) ?: AdaptiveChart.generate(analysis.attacks,analysis.duration,d)
                if(assigned.isNotEmpty())check(roster==members.map{it.optString("id")}.sorted()){"Players changed. Prepare Ensemble again."}
                val staged=withContext(Dispatchers.IO){MatchFiles.host(context,track,d,mode,analysis,notes,lyrics,
                    engine=if(phonon!=null) "Phonon" else "Adaptive",assigned=assigned)}
                if(revision!=generation||!connected){staged.close();return@launch}
                pending?.close();pending=staged
                send("song",json("song" to staged.offer.json()))
                delay(15000)
                if(pending===staged){pending=null;staged.close();send("sync");status="Song was not published. Retry."}
            }catch(e:CancellationException){throw e}
            catch(e:Exception){status=e.localizedMessage?:"Could not share the song."}
            finally{if(revision==generation)busy=false}
        }
    }
    private fun announceLoaded(){
        val offer=material?.offer?:return
        send("loaded",json("song" to offer.id,"audio" to offer.parts[2]?.sha,"map" to offer.parts[0]?.sha,"cover" to offer.parts[1]?.sha))
    }
    fun ready(value:Boolean){if(material!=null)send("ready",json("song" to material?.offer?.id,"ready" to value))}
    fun start(){if(host)send("start")}
    fun rematch(){if(host)send("rematch")}
    fun kick(id:String){if(host&&id!=player)send("kick",json("id" to id))}
    fun download() {
        if(host||receiving||files==null||material!=null||!connected)return
        receiving=true;progress=files?.fraction()?.toFloat()?:0f;lastProgress=0.0;relay=false;retry=0;beginTransfer()
    }
    private fun beginTransfer(){
        if(relay){requestWindow();return}
        status="Establishing a direct transfer…"
        if(ice.length()>0)dial() else send("turn")
        arm()
    }
    private fun dial(){
        val peer=room?.optString("host")?:return
        rtc?.command(peer,"reset","",ice);rtc?.command(peer,"dial","",ice)
    }
    private fun arm(){
        timeout?.cancel()
        timeout=scope.launch{
            delay(if(relay)25000 else 10000)
            if(!receiving)return@launch
            if(!relay&&room?.optBoolean("relayAvailable")==true)fallback()
            else if(relay&&retry++<2){send("relayCancel",json("song" to offer?.id));requestWindow()}
            else{stopTransfer();status="Transfer interrupted. Retry to resume the verified blocks."}
        }
    }
    private fun fallback(){
        if(relay)return
        if(room?.optBoolean("relayAvailable")!=true){stopTransfer();status="Direct transfer unavailable.";return}
        relay=true;retry=0;rtc?.command(room?.optString("host").orEmpty(),"reset","",ice)
        send("relayCancel",json("song" to offer?.id));requestWindow()
    }
    private fun requestWindow(){
        val f=files?:return
        val w=f.next()
        if(w==null) {
            transfer=null;timeout?.cancel()
            scope.launch{
                try {
                    val m=withContext(Dispatchers.IO){f.material(context,player)}
                    if(f!==files||!receiving)return@launch
                    material=m;receiving=false;progress=1f;announceLoaded();status="Song and map verified."
                }catch(e:CancellationException){throw e}
                catch(e:Exception){stopTransfer();status=e.localizedMessage?:"Could not verify files."}
            }
            return
        }
        val id=UUID.randomUUID().toString()
        transfer=Transfer(w,id,relay)
        if(relay)send("relayRequest",w.json().put("song",f.offer.id).put("request",id))
        else rtc?.command(room?.optString("host").orEmpty(),"control",w.json().toString(),ice)
        arm()
    }
    private suspend fun receive(packet:String) {
        val f=files?:return
        val w=transfer?:return
        try {
            val next=withContext(Dispatchers.IO){f.accept(packet,w.window)}
            if(!receiving||f!==files||w!==transfer)return
            val frac=f.fraction();progress=frac.toFloat()
            if(matchNow()-lastProgress>.25 || frac>=1){
                status=if(relay)"Receiving via room relay…" else "Receiving shared song…"
                send("download",json("song" to f.offer.id,"progress" to frac))
                lastProgress=matchNow();retry=0;arm()
            }
            if(next)requestWindow()
        }catch(e:CancellationException){throw e}
        catch(e:Exception){stopTransfer();status=e.localizedMessage?:"Transfer failed."}
    }
    private fun serve(peer:String,request:String?,window:MatchWindow) {
        val f=files?:return
        if(!host||phase!="lobby"||members.none{it.optString("id")==peer})return
        val token=request?:UUID.randomUUID().toString()
        openRequests[peer]=token
        val prev=serve
        serve=scope.launch {
            prev?.join()
            val packets=withContext(Dispatchers.IO){runCatching{f.packets(window)}.getOrDefault(emptyList())}
            for(packet in packets){
                if(f!==files||openRequests[peer]!=token||!connected)return@launch
                if(request!=null){delay(50);send("relayChunk",json("to" to peer,"song" to f.offer.id,"request" to request,"packet" to packet))}
                else rtc?.command(peer,"binary",packet,ice)
            }
        }
    }
    private suspend fun onRtc(peer:String,kind:String,value:String){
        if(!connected||!inRoom||value.length>21900)return
        when(kind){
            "offer","answer","ice"->if(!relay||host)send("signal",json("to" to peer,"song" to offer?.id,"data" to json("kind" to kind,"value" to value)))
            "open"->if(!host&&receiving&&!relay&&peer==room?.optString("host"))requestWindow()
            "closed"->if(!host&&receiving&&!relay&&peer==room?.optString("host"))fallback()
            "control"->if(host){val j=runCatching{JSONObject(value)}.getOrNull()?:return;serve(peer,null,MatchWindow(j.optInt("kind",-1),j.optInt("first",-1),j.optInt("count")))}
            "binary"->if(!host&&receiving&&!relay&&peer==room?.optString("host"))receive(value)
        }
    }
    fun stopTransfer(){
        if(receiving)send("relayCancel",json("song" to files?.offer?.id))
        receiving=false;transfer=null;timeout?.cancel();relay=false
        rtc?.command(room?.optString("host").orEmpty(),"reset","",ice)
    }
    fun importManual(uri:android.net.Uri,metadata:Boolean){
        val f=files?:return
        if(host||busy||receiving||phase!="lobby")return
        val revision=generation
        busy=true
        scope.launch{
            try {
                withContext(Dispatchers.IO){
                    if(metadata)f.importMetadata(context,uri) else f.importAudio(context,uri)
                }
                if(revision!=generation||f!==files)return@launch
                progress=f.fraction().toFloat()
                if(f.next()==null) {
                    material=withContext(Dispatchers.IO){f.material(context,player)}
                    status="Song and map verified.";announceLoaded()
                }else status=if(metadata)"Match metadata verified. Import the original audio." else "Original audio verified. Import the match metadata."
            }catch(e:CancellationException){throw e}
            catch(e:Exception){status=e.localizedMessage?:"Could not verify the manual match files."}
            finally{if(revision==generation)busy=false}
        }
    }
    fun exportManual(uri:android.net.Uri){
        val f=files?:return
        if(!host||busy||material==null)return
        scope.launch {
            try {
                withContext(Dispatchers.IO){
                    checkNotNull(context.contentResolver.openOutputStream(uri,"wt")).bufferedWriter().use{it.write(f.metadata())}
                }
                status="Match metadata exported. Share it together with the original audio."
            }catch(e:CancellationException){throw e}
            catch(e:Exception){status=e.localizedMessage?:"Could not export match metadata."}
        }
    }
    fun savedUri()=material?.track?.uri
    private fun startIfReady(){
        val r=room?:return;val m=material?:return
        val round=r.optInt("round")
        if(phase!="match"||round<=roundSent||m.offer.id!=offer?.id)return
        val offset=offsets.minByOrNull{it.second}?.first?:return
        val at=(r.getDouble("start")-offset)/1000.0
        if(matchNow()>at+m.offer.duration)return
        roundSent=round;events.clear();latestStats=null;lastState=0.0
        match=MatchStart(m,at,round)
        statsLoop?.cancel()
        statsLoop=scope.launch{
            while(phase=="match"&&roundSent==round){flushStats();delay(250)}
        }
    }
    fun submitStats(j:JSONObject,event:Boolean){
        latestStats=j
        if(event)events.addLast(j)
        if(event||matchNow()-lastState>=.25) flushStats()
    }
    private fun flushStats(){
        if(!connected||phase!="match"||roundSent!=room?.optInt("round"))return
        val ack=me?.optJSONObject("stats")?:return
        fun confirmed(j:JSONObject)=ack.optInt("continues")>j.optInt("continues") ||
            (ack.optString("state")==j.optString("state") && ack.optInt("continues")==j.optInt("continues") &&
                listOf("perfect","great","cool","miss").all{ack.optInt(it)>=j.optInt(it)} &&
                ack.optInt("score")>=j.optInt("score")&&ack.optDouble("progress")>=j.optDouble("progress"))
        while(events.firstOrNull()?.let(::confirmed)==true) events.removeFirst()
        val p=events.firstOrNull()?:latestStats?:return
        if(!confirmed(p) && matchNow()-lastState>=.20){lastState=matchNow();send("stats",json("round" to roundSent,"stats" to p))}
    }
    fun close(){reset(true)}
    private fun reset(cancel:Boolean) {
        if(cancel){send("leave");socket?.close(1000,null);loop?.cancel()} else socket?.close(1000,null)
        generation++;connected=false;busy=false;session=null;room=null;match=null;socket=null;offsets.clear();pendingSignals.clear()
        timeout?.cancel();serve?.cancel();statsLoop?.cancel();openRequests.clear();transfer=null;receiving=false;progress=0f
        material=null;files?.close();files=null;pending?.close();pending=null
        rtc?.command("","closeAll","",ice);ice=JSONArray();status=""
    }
}

@SuppressLint("SetJavaScriptEnabled")
internal class MatchRtc(private val view:WebView,private val callback:(String,String,String)->Unit) {
    private var ready=false
    private val queue=ArrayDeque<String>()
    init {
        view.settings.javaScriptEnabled=true
        view.settings.allowFileAccess=false
        view.settings.allowContentAccess=false
        view.settings.blockNetworkLoads=true
        view.settings.domStorageEnabled=false
        view.addJavascriptInterface(this,"MagicRtc")
        view.webViewClient=object:WebViewClient(){
            override fun shouldOverrideUrlLoading(view:WebView,request:WebResourceRequest)=true
            override fun onPageFinished(view:WebView,url:String){
                if(ready || !url.startsWith("https://rtc.magictiles.invalid/"))return
                ready=true
                while(queue.isNotEmpty())view.evaluateJavascript(queue.removeFirst(),null)
            }
        }
        val page=view.context.assets.open("match-rtc.html").bufferedReader().use{it.readText()}
        view.loadDataWithBaseURL("https://rtc.magictiles.invalid/",page,"text/html","UTF-8",null)
    }
    @JavascriptInterface fun emit(peer:String,kind:String,value:String){
        if(peer.length<=36 && kind.length<12 && value.length<=21900)callback(peer,kind,value)
    }
    fun command(peer:String,kind:String,value:String,ice:JSONArray) {
        val js="rtc("+JSONObject.quote(peer)+","+JSONObject.quote(kind)+","+JSONObject.quote(value)+","+ice.toString()+").catch(()=>false)"
        if(ready)view.evaluateJavascript(js,null) else if(queue.size<128)queue.addLast(js)
    }
}
