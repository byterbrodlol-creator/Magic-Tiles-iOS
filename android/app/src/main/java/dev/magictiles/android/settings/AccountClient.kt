package dev.magictiles.android.settings
import android.content.Context
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.*
import java.io.File
import java.io.IOException
import java.net.URI
import java.util.concurrent.Executors

internal fun obj(vararg pairs:Pair<String,Any?>)=JSONObject().also{o->pairs.forEach{(k,v)->o.put(k,v?:JSONObject.NULL)}}
internal fun JSONArray?.items():List<JSONObject> = if(this==null) emptyList() else (0 until length()).mapNotNull{optJSONObject(it)}
class AccountClient private constructor(
    private val vault:AccountVault,
    private val transport:AccountTransport,
    private val worker:CoroutineDispatcher,
    private val milliseconds:()->Long,
){
    companion object {
        const val SERVER="https://magic-tiles-multiplayer.x8k4v9m2q7n6r3w5z1c8t4p6.workers.dev"
        @Volatile private var instance:AccountClient?=null
        fun get(context:Context):AccountClient=instance?:synchronized(this){
            instance?:AccountClient(
                AndroidAccountVault(File(context.applicationContext.noBackupFilesDir,"account.v1")),
                OfficialAccountTransport,
                Executors.newSingleThreadExecutor{r->Thread(r,"magic-account").apply{isDaemon=true}}.asCoroutineDispatcher(),
                System::currentTimeMillis,
            ).also{instance=it}
        }

        /** For tests only. Does not replace or alter the pinned production singleton. */
        internal fun fixture(vault:AccountVault,transport:AccountTransport,worker:CoroutineDispatcher,milliseconds:()->Long)=
            AccountClient(vault,transport,worker,milliseconds)
        private val tokenPattern=Regex("[0-9a-f]{64}")
        private val profilePattern=Regex("[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")
        private val roomCode=Regex("[0-9]{6}")
        private val noticeId=Regex("[0-9a-f]{32}")
    }
    private val state=MutableStateFlow<JSONObject?>(null)
    val profile:StateFlow<JSONObject?> =state.asStateFlow()
    private val statsValue=MutableStateFlow<JSONObject?>(null)
    val stats:StateFlow<JSONObject?> =statsValue.asStateFlow()
    private var data=JSONObject()
    private var loaded=false
    private fun load(){
        if(loaded)return
        data=vault.read()?:JSONObject()
        loaded=true;notifyState()
    }
    private fun notifyState(){
        state.value=data.optJSONObject("profile")?.let{JSONObject(it.toString())}
        statsValue.value=data.optJSONObject("sync")?.let{JSONObject(it.toString())}
    }
    private fun commit(next:JSONObject){
        vault.write(next)
        data=next;notifyState()
    }
    private fun cloneState()=JSONObject(data.toString())
    // Account-local unsent plays survive sign-out; never reassigned when someone else signs in.
    // Copy nested objects rather than mutating the committed state before an AtomicFile write succeeds.
    private fun clearedState():JSONObject {
        val next=cloneState()
        return obj("revocations" to (next.optJSONArray("revocations")?:JSONArray()),
            "progressByOwner" to (next.optJSONObject("progressByOwner")?:JSONObject()))
    }
    suspend fun restoreLocal()=withContext(worker){load()}
    suspend fun initialize()=withContext(worker){load();revokePending()}
    private fun post(route:String,body:JSONObject,access:String?=null):JSONObject {
        require(route.matches(Regex("[a-z-]+")))
        check(access==null||tokenPattern.matches(access))
        return transport.post(route,body,access)
    }
    private fun responseProfile(reply:JSONObject,owner:String?=null):JSONObject {
        val profile=reply.getJSONObject("profile")
        val id=profile.getString("id")
        if(!profilePattern.matches(id)||(owner!=null&&id!=owner))throw IOException("Account response does not match your session.")
        return profile
    }
    private fun install(grant:JSONObject,owner:String?=null,sessionId:String?=null) {
        val p=responseProfile(grant,owner)
        val s=grant.getJSONObject("session")
        if(!tokenPattern.matches(s.getString("refresh"))||!tokenPattern.matches(s.getString("access"))||
            !profilePattern.matches(s.getString("id"))||(sessionId!=null&&s.getString("id")!=sessionId)||
            s.getLong("accessExpiresMs")<=0L||s.getLong("refreshExpiresMs")<s.getLong("accessExpiresMs"))
            throw IOException("The account server returned an invalid session.")
        val same=data.optJSONObject("profile")?.optString("id")==p.getString("id")
        val next=if(same)cloneState() else clearedState()
        next.put("profile",p).put("session",s);commit(next)
    }
    private fun token(force:Boolean=false):String{
        val s=data.optJSONObject("session")?:throw IOException("Sign in to your account.")
        val currentAccess=s.getString("access")
        if(!tokenPattern.matches(currentAccess))throw IOException("Sign in to your account.")
        if(!force && milliseconds()+30_000L<s.getLong("accessExpiresMs"))return currentAccess
        val owner=data.getJSONObject("profile").getString("id")
        try{
            val grant=post("refresh",obj("refresh" to s.getString("refresh")))
            install(grant,owner,s.getString("id"))
            return grant.getJSONObject("session").getString("access")
        }catch(e:AccountHttpProblem){if(e.status==401)commit(clearedState());throw e}
    }
    suspend fun tokenFor(server:String):String=withContext(worker){load();val u=URI(server);val home=URI(SERVER)
        require(u.scheme=="https"&&home.host.equals(u.host,true)&&(u.port==-1||u.port==443)&&u.rawPath.orEmpty() in setOf("","/")&&u.rawUserInfo==null&&u.rawQuery==null&&u.rawFragment==null){"Use the official server to join with your account."};token()}
    private fun auth(route:String,body:JSONObject):JSONObject {
        val access=token()
        return try{post(route,body,access)}catch(e:AccountHttpProblem){if(e.status!=401 || !(route=="sync"||route.startsWith("social-")||route=="public-profile"))throw e;post(route,body,token(true))}
    }
    suspend fun signIn(route:String,username:String,password:String,nickname:String,code:String):List<String> =withContext(worker){
        load();require(data.optJSONObject("session")==null);require(route in setOf("register","login","recover"))
        val fields=when(route){
            "register"->obj("username" to username,"nickname" to nickname,"password" to password)
            "recover"->obj("username" to username,"newPassword" to password,"code" to code)
            else->obj("username" to username,"password" to password)
        }
        val grant=post(route,fields)
        val codes=codes(grant)
        install(grant)
        codes
    }
    private fun codes(o:JSONObject):List<String> =o.optJSONArray("recoveryCodes")?.let{a->(0 until a.length()).map{a.getString(it)}}?:emptyList()
    suspend fun stageClaims(owner:String,rows:List<JSONObject>):Boolean=withContext(worker){
        load();stage(owner,rows)
    }
    private fun stage(owner:String,rows:List<JSONObject>):Boolean{
        if(owner.isBlank()||data.optJSONObject("profile")?.optString("id")!=owner)return false
        if(rows.isEmpty())return true
        val next=cloneState();val global=next.optJSONObject("progressByOwner")?:JSONObject()
        val pending=global.optJSONObject(owner)?:JSONObject()
        rows.forEach{row->
            require(row.getString("fingerprint").matches(Regex("[0-9a-f]{64}")))
            val id=java.util.UUID.fromString(row.getString("id")).toString()
            if(global.keys().asSequence().any{it!=owner&&global.optJSONObject(it)?.has(id)==true})return false
            pending.put(id,JSONObject(row.toString()).put("id",id))
        }
        global.put(owner,pending);commit(next.put("progressByOwner",global));return true
    }
    suspend fun capture(owner:String,row:JSONObject):Boolean=withContext(worker){
        load();if(!stage(owner,listOf(row)))return@withContext false
        try{upload(JSONArray(),JSONArray())}catch(e:IOException){/* retained for next sync */}
        true
    }
    suspend fun sync(records:JSONArray=JSONArray(),settings:JSONArray=JSONArray()):JSONObject=withContext(worker){load();upload(records,settings)}
    private fun upload(records:JSONArray,settings:JSONArray):JSONObject{
        val owner=data.optJSONObject("profile")?.optString("id")?:throw IOException("Sign in to your account.")
        require(records.length()<=30&&settings.length()<=16)
        var explicit=true
        while(true){
            val q=data.optJSONObject("progressByOwner")?.optJSONObject(owner)?:JSONObject()
            val batch=if(explicit)JSONArray(records.toString())else JSONArray()
            val explicitIds=(0 until batch.length()).mapNotNull{batch.optJSONObject(it)?.optString("id")?.lowercase()}.toSet()
            val firstBatchFull=explicit&&batch.length()==30
            val candidates=q.keys().asSequence().filterNot{it in explicitIds}
                .sortedBy{q.getJSONObject(it).optDouble("playedMs")}.take(30-batch.length()).toList()
            candidates.forEach{batch.put(q.getJSONObject(it))}
            val attempted=explicitIds+candidates
            val r=auth("sync",obj("records" to batch,"settings" to if(explicit)settings else JSONArray()))
            val next=cloneState().put("profile",responseProfile(r,owner)).put("sync",r)
            val pend=next.optJSONObject("progressByOwner")?.optJSONObject(owner)
            var removed=0
            listOf("accepted","rejected").forEach{k->r.optJSONArray(k)?.let{arr->for(i in 0 until arr.length()){
                val ack=arr.getString(i).lowercase()
                if(ack in attempted&&pend?.remove(ack)!=null)removed++
            }}}
            commit(next);explicit=false
            if(batch.length()<30||pend==null||pend.length()==0||(!firstBatchFull&&removed==0))return r
        }
    }
    suspend fun saveProfile(username:String,nick:String,avatar:String,photo:String?,appearance:String?,revision:Int)=withContext(worker){
        load();val owner=data.optJSONObject("profile")?.getString("id")?:throw IOException("Sign in to your account.")
        val r=auth("profile",obj("username" to username,"nickname" to nick,"avatar" to avatar,"avatarJpeg" to photo,"appearance" to appearance,"revision" to revision))
        commit(cloneState().put("profile",responseProfile(r,owner)))}
    suspend fun publicProfile(id:String):JSONObject=withContext(worker){load();auth("public-profile",obj("id" to id))}
    suspend fun social(action:String,payload:JSONObject=JSONObject()):JSONObject=withContext(worker){
        load()
        val body=when(action){
            "invite"->{
                val target=payload.opt("target") as? String
                val code=payload.opt("code") as? String
                require(target!=null&&code!=null&&profilePattern.matches(target)&&roomCode.matches(code)){"Open a room first."}
                obj("target" to target,"code" to code)
            }
            "dismiss-invite"->{
                val id=payload.opt("id") as? String
                require(id!=null&&noticeId.matches(id)){"Invalid invitation."}
                obj("id" to id)
            }
            else->payload
        }
        auth("social-"+action,body)
    }
    suspend fun secure(route:String,password:String,newPassword:String=""):List<String> =withContext(worker){
        load();require(route in setOf("codes","password","delete"))
        val owner=data.optJSONObject("profile")?.getString("id")?:throw IOException("Sign in to your account.")
        val r=auth(route,if(route=="password")obj("password" to password,"newPassword" to newPassword)else obj("password" to password))
        when(route){"password"->install(r,owner);"delete"->{val next=clearedState();next.optJSONObject("progressByOwner")?.remove(owner);commit(next)}}
        codes(r)
    }
    private fun revokePending(){
        while(true){
            val list=data.optJSONArray("revocations")?:return
            if(list.length()==0)return
            try{post("logout",obj("refresh" to list.getString(0)))}
            catch(e:AccountHttpProblem){if(e.status!=401)return}
            catch(e:IOException){return}
            val next=cloneState()
            next.getJSONArray("revocations").remove(0)
            commit(next)
        }
    }
    suspend fun signOut()=withContext(worker){load();val next=clearedState()
        data.optJSONObject("session")?.getString("refresh")?.let{next.getJSONArray("revocations").put(it)}
        commit(next);revokePending()}
}

