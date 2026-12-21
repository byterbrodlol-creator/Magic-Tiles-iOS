package dev.magictiles.android.settings
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.*
import java.io.*
import java.net.URI
import java.net.URL
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec
import javax.net.ssl.HttpsURLConnection

internal fun obj(vararg pairs:Pair<String,Any?>)=JSONObject().also{o->pairs.forEach{(k,v)->o.put(k,v?:JSONObject.NULL)}}
internal fun JSONArray?.items():List<JSONObject> = if(this==null) emptyList() else (0 until length()).mapNotNull{optJSONObject(it)}
private class HttpProblem(val status:Int,msg:String):IOException(msg)
class AccountClient private constructor(ctx:Context){
    companion object {
        const val SERVER="https://magic-tiles-multiplayer.x8k4v9m2q7n6r3w5z1c8t4p6.workers.dev"
        @Volatile private var instance:AccountClient?=null
        fun get(context:Context):AccountClient=instance?:synchronized(this){instance?:AccountClient(context.applicationContext).also{instance=it}}
    }
    private val worker=Executors.newSingleThreadExecutor{r->Thread(r,"magic-account").apply{isDaemon=true}}.asCoroutineDispatcher()
    private val vault=AtomicFile(File(ctx.noBackupFilesDir,"account.v1"))
    private val state=MutableStateFlow<JSONObject?>(null)
    val profile:StateFlow<JSONObject?> =state.asStateFlow()
    private val statsValue=MutableStateFlow<JSONObject?>(null)
    val stats:StateFlow<JSONObject?> =statsValue.asStateFlow()
    private var data=JSONObject()
    private var loaded=false
    private fun key():SecretKey {
        val ks=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
        (ks.getKey("magic.account.v1",null) as? SecretKey)?.let{return it}
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply{
            init(KeyGenParameterSpec.Builder("magic.account.v1",KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun load(){
        if(loaded)return
        if(vault.baseFile.exists()){
            val raw=vault.readFully();require(raw.size in 29..(8*1024*1024))
            val cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,raw,0,12))
            data=JSONObject(String(cipher.doFinal(raw,12,raw.size-12),Charsets.UTF_8))
        }
        loaded=true;notifyState()
    }
    private fun notifyState(){state.value=data.optJSONObject("profile");statsValue.value=data.optJSONObject("sync")}
    private fun commit(next:JSONObject){
        val cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,key())
        val bytes=cipher.iv+cipher.doFinal(next.toString().toByteArray())
        require(bytes.size<=8*1024*1024){"Account cache is full; sync existing progress first."}
        val file=vault.startWrite()
        try{file.write(bytes);vault.finishWrite(file)}catch(e:Exception){vault.failWrite(file);throw e}
        data=next;notifyState()
    }
    private fun cloneState()=JSONObject(data.toString())
    // Account-local unsent plays survive sign-out; never reassigned when someone else signs in.
    private fun clearedState()=obj("revocations" to (data.optJSONArray("revocations")?:JSONArray()),"progressByOwner" to (data.optJSONObject("progressByOwner")?:JSONObject()))
    suspend fun restoreLocal()=withContext(worker){load()}
    suspend fun initialize()=withContext(worker){load();revokePending()}
    private fun post(route:String,body:JSONObject,access:String?=null):JSONObject {
        require(route.matches(Regex("[a-z-]+")))
        val c=URL(SERVER+"/v1/accounts/"+route).openConnection() as HttpsURLConnection
        try{
            c.requestMethod="POST";c.connectTimeout=10000;c.readTimeout=16000;c.doOutput=true;c.instanceFollowRedirects=false
            c.setRequestProperty("Content-Type","application/json")
            access?.let{c.setRequestProperty("Authorization","Bearer "+it)}
            c.outputStream.use{it.write(body.toString().toByteArray())}
            val status=c.responseCode
            val stream=if(status in 200..299)c.inputStream else c.errorStream
            val text=stream?.use{input->val bytes=ByteArrayOutputStream();val buf=ByteArray(8192);while(true){val n=input.read(buf);if(n<0)break;require(bytes.size()+n<=8*1024*1024);bytes.write(buf,0,n)};bytes.toString("UTF-8")}.orEmpty()
            if(status !in 200..299)throw HttpProblem(status,runCatching{JSONObject(text).getString("error")}.getOrDefault("Account server returned HTTP $status."))
            return JSONObject(text)
        }finally{c.disconnect()}
    }
    private fun install(grant:JSONObject){
        val p=grant.getJSONObject("profile");p.getString("id")
        val s=grant.getJSONObject("session");s.getString("refresh");s.getString("access");s.getLong("accessExpiresMs")
        val same=data.optJSONObject("profile")?.optString("id")==p.getString("id")
        val next=if(same)cloneState() else clearedState()
        next.put("profile",p).put("session",s);commit(next)
    }
    private fun token(force:Boolean=false):String{
        val s=data.optJSONObject("session")?:throw IOException("Sign in to your account.")
        if(!force && System.currentTimeMillis()+30000<s.getLong("accessExpiresMs"))return s.getString("access")
        try{val grant=post("refresh",obj("refresh" to s.getString("refresh")));install(grant);return grant.getJSONObject("session").getString("access")}
        catch(e:HttpProblem){if(e.status==401)commit(clearedState());throw e}
    }
    suspend fun tokenFor(server:String):String=withContext(worker){load();val u=URI(server);val home=URI(SERVER)
        require(u.scheme=="https"&&home.host.equals(u.host,true)&&(u.port==-1||u.port==443)&&u.rawPath.orEmpty() in setOf("","/")&&u.rawUserInfo==null&&u.rawQuery==null&&u.rawFragment==null){"Use the official server to join with your account."};token()}
    private fun auth(route:String,body:JSONObject):JSONObject {
        val access=token()
        return try{post(route,body,access)}catch(e:HttpProblem){if(e.status!=401 || !(route=="sync"||route.startsWith("social-")||route=="public-profile"))throw e;post(route,body,token(true))}
    }
    suspend fun signIn(route:String,username:String,password:String,nickname:String,code:String):List<String> =withContext(worker){
        load();require(data.optJSONObject("session")==null);require(route in setOf("register","login","recover"))
        val grant=post(route,obj("username" to username,"nickname" to nickname,"password" to password,"newPassword" to password,"code" to code));install(grant);codes(grant)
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
            val candidates=q.keys().asSequence().sortedBy{q.getJSONObject(it).optDouble("playedMs")}.take(30-batch.length()).toList()
            candidates.forEach{batch.put(q.getJSONObject(it))}
            val r=auth("sync",obj("records" to batch,"settings" to if(explicit)settings else JSONArray()))
            val next=cloneState().put("profile",r.getJSONObject("profile")).put("sync",r)
            val pend=next.optJSONObject("progressByOwner")?.optJSONObject(owner)
            var removed=0
            listOf("accepted","rejected").forEach{k->r.optJSONArray(k)?.let{arr->for(i in 0 until arr.length())if(pend?.remove(arr.getString(i).lowercase())!=null)removed++}}
            commit(next);explicit=false
            if(batch.length()<30||pend==null||pend.length()==0||removed==0)return r
        }
    }
    suspend fun saveProfile(username:String,nick:String,avatar:String,photo:String?,appearance:String?,revision:Int)=withContext(worker){
        load();val r=auth("profile",obj("username" to username,"nickname" to nick,"avatar" to avatar,"avatarJpeg" to photo,"appearance" to appearance,"revision" to revision))
        commit(cloneState().put("profile",r.getJSONObject("profile")))}
    suspend fun publicProfile(id:String):JSONObject=withContext(worker){load();auth("public-profile",obj("id" to id))}
    suspend fun social(action:String,payload:JSONObject=JSONObject()):JSONObject=withContext(worker){load();auth("social-"+action,payload)}
    suspend fun secure(route:String,password:String,newPassword:String=""):List<String> =withContext(worker){
        load();require(route in setOf("codes","password","delete"))
        val r=auth(route,obj("password" to password,"newPassword" to newPassword))
        when(route){"password"->install(r);"delete"->{val next=clearedState();next.optJSONObject("progressByOwner")?.remove(data.optJSONObject("profile")?.optString("id").orEmpty());commit(next)}}
        codes(r)
    }
    private fun revokePending(){
        val list=data.optJSONArray("revocations")?:return
        while(list.length()>0){
            try{post("logout",obj("refresh" to list.getString(0)))}catch(e:HttpProblem){if(e.status!=401)break}catch(e:IOException){break}
            list.remove(0);commit(cloneState().put("revocations",list))
        }
    }
    suspend fun signOut()=withContext(worker){load();val next=clearedState()
        data.optJSONObject("session")?.getString("refresh")?.let{next.getJSONArray("revocations").put(it)}
        commit(next);revokePending()}
}

