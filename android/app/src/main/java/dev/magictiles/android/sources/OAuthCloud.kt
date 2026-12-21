package dev.magictiles.android.sources

import android.content.Context
import android.net.Uri
import net.openid.appauth.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import kotlinx.coroutines.ensureActive
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.concurrent.CompletableFuture

internal object OAuthCloud {
    private const val DRIVE="https://www.googleapis.com/drive/v3/files"
    private const val DISK="https://cloud-api.yandex.net/v1/disk/resources"
    private const val BOX="https://api.dropboxapi.com/2/files/"
    const val GDRIVE_SCOPE="https://www.googleapis.com/auth/drive.readonly"
    private fun config(kind:String)=when(kind){
        "Dropbox"->AuthorizationServiceConfiguration(Uri.parse("https://www.dropbox.com/oauth2/authorize"),Uri.parse("https://api.dropboxapi.com/oauth2/token"))
        "Yandex Disk"->AuthorizationServiceConfiguration(Uri.parse("https://oauth.yandex.com/authorize"),Uri.parse("https://oauth.yandex.com/token"))
        else->error("Unsupported authorization")
    }
    fun request(kind:String,id:String,write:Boolean=false):AuthorizationRequest {
        require(id.matches(Regex("[A-Za-z0-9._-]{3,160}"))){"Enter the registered public client ID"}
        val b=AuthorizationRequest.Builder(config(kind),id,ResponseTypeValues.CODE,Uri.parse("dev.magictiles.android.oauth://callback/"+if(kind=="Dropbox")"dropbox" else "yandex"))
        if(kind=="Dropbox")b.setScopes(listOf("files.metadata.read","files.content.read")+if(write)listOf("files.content.write")else emptyList()).setAdditionalParameters(mapOf("token_access_type" to "offline"))
        else b.setScopes(listOf("cloud_api:disk.read")+if(write)listOf("cloud_api:disk.write")else emptyList())
        return b.build()
    }
    /** Called on a worker, never blocks the UI thread. AppAuth validates state and handles PKCE. */
    fun exchange(c:Context,response:AuthorizationResponse):JSONObject{
        val service=AuthorizationService(c)
        try{
            val tokens=CompletableFuture<TokenResponse>()
            service.performTokenRequest(response.createTokenExchangeRequest()){result,e->if(result!=null)tokens.complete(result) else tokens.completeExceptionally(IllegalStateException("Authorization exchange failed (${e?.code})"))}
            val auth=AuthState(response,null);auth.update(tokens.get(45,TimeUnit.SECONDS),null)
            val kind=response.request.redirectUri.lastPathSegment
            val access=auth.accessToken?:error("No access token")
            val requested=response.request.scope.orEmpty().split(" ").toSet()
            val granted=auth.scope?.split(" ")?.toSet()?:requested
            val readScopes=if(kind=="dropbox")setOf("files.metadata.read","files.content.read") else setOf("cloud_api:disk.read")
            require(granted.containsAll(readScopes)){"Read access was not granted."}
            val who=if(kind=="dropbox")auth.lastTokenResponse?.additionalParameters?.get("account_id") else
                json(auth("Yandex Disk",access,"https://cloud-api.yandex.net/v1/disk",mapOf("fields" to "user.uid"))).optJSONObject("user")?.optString("uid")
            require(!who.isNullOrBlank()){"The cloud account identity could not be verified."}
            val writeScope=if(kind=="dropbox")"files.content.write" else "cloud_api:disk.write"
            return JSONObject().put("auth",auth.jsonSerializeString()).put("principal",who).put("write",writeScope in requested && writeScope in granted)
        }finally{service.dispose()}
    }
    private fun clientIdFrom(secret:JSONObject?):String?=secret?.optString("auth")
        ?.takeIf{it.isNotBlank()}?.let{AuthState.jsonDeserialize(it).lastAuthorizationResponse?.request?.clientId}
    fun savedClientId(store:CloudStore,s:CloudSlot):String =
        clientIdFrom(store.vault.get(s.id)?.let(::JSONObject))?:error("The registered client for this source could not be verified.")

    /** Applies a completed provider exchange. This function never starts OAuth or contacts a provider. */
    fun acceptRenewal(store:CloudStore,id:String,provider:String,grant:JSONObject,clientId:String?,
                      intent:OAuthIntent):CloudSlot=synchronized(this){
        val s=store.slot(id)?:error("Source disconnected")
        require(s.kind==provider && provider in setOf("Google Drive","Dropbox","Yandex Disk")){"Sign in with the provider for this source"}
        val raw=store.vault.get(id)
        val previous=raw?.let(::JSONObject)
        val isDrive=s.kind=="Google Drive"
        val known=if(isDrive)s.endpoint else previous?.optString("principal").orEmpty()
        val writing=CloudRenewal.confirm(s,provider,known,grant.optString("principal"),
            if(isDrive)null else clientIdFrom(previous),clientId,intent,grant.optBoolean("write"))
        val approved=JSONObject(grant.toString()).put("write",writing)
        store.replaceOAuthSecret(s,raw,approved.toString(),writing)
        s
    }
    private fun token(store:CloudStore,s:CloudSlot):String=synchronized(this){
        val raw=store.vault.get(s.id)?:error("Reconnect this account")
        val data=JSONObject(raw)
        if(s.kind=="Google Drive"){
            if(data.optLong("expires",0)>System.currentTimeMillis())return@synchronized data.getString("token")
            val scopes=listOf(com.google.android.gms.common.api.Scope(GDRIVE_SCOPE))+if(data.optBoolean("write"))listOf(com.google.android.gms.common.api.Scope("https://www.googleapis.com/auth/drive.file"))else emptyList()
            val request=com.google.android.gms.auth.api.identity.AuthorizationRequest.builder().setRequestedScopes(scopes).build()
            val task=com.google.android.gms.auth.api.identity.Identity.getAuthorizationClient(store.appContext).authorize(request)
            val res=com.google.android.gms.tasks.Tasks.await(task,30,TimeUnit.SECONDS)
            require(!res.hasResolution()){"Reconnect this Google account in Sources"};val fresh=res.accessToken?:error("Reconnect this Google account")
            require(identity(s.kind,fresh)==s.endpoint){"The Google account has changed; reconnect this source"}
            store.replaceOAuthSecret(s,raw,data.put("token",fresh).put("expires",System.currentTimeMillis()+45*60*1000L).toString())
            return@synchronized fresh
        }
        val auth=AuthState.jsonDeserialize(data.getString("auth"))
        if(!auth.needsTokenRefresh)return@synchronized auth.accessToken?:error("Reconnect this account")
        val service=AuthorizationService(store.appContext)
        try{
            val fresh=CompletableFuture<String>()
            auth.performActionWithFreshTokens(service){token,_,_->if(token!=null)fresh.complete(token) else fresh.completeExceptionally(IllegalStateException("Reconnect this account"))}
            val value=fresh.get(45,TimeUnit.SECONDS)
            store.replaceOAuthSecret(s,raw,data.put("auth",auth.jsonSerializeString()).toString())
            value
        }finally{service.dispose()}
    }
    private fun auth(kind:String,t:String,raw:String,args:Map<String,String> = emptyMap(),post:JSONObject?=null):Request{
        val url=raw.toHttpUrl().newBuilder().apply{args.forEach{(k,v)->addQueryParameter(k,v)}}.build()
        return Request.Builder().url(url).header("Authorization",(if(kind=="Yandex Disk")"OAuth " else "Bearer ")+t)
            .apply{if(post!=null)post(post.toString().toRequestBody("application/json".toMediaType()))}.build()
    }
    private fun json(request:Request):JSONObject=CloudTransport.http.newCall(request).execute().use{r->
        require(r.isSuccessful){if(r.code==401 || r.code==403)"Reconnect this account in Sources" else "Cloud request failed (${r.code})"}
        val body=r.body?:error("Empty response");require(body.contentLength()<=16*1024*1024){"Response too large"}
        val bytes=body.source();require(!bytes.request(16L*1024*1024+1)){"Response too large"};JSONObject(bytes.readUtf8())
    }
    fun identity(kind:String,token:String):String=when(kind){
        "Google Drive"->json(auth(kind,token,"https://www.googleapis.com/drive/v3/about",mapOf("fields" to "user(permissionId)"))).getJSONObject("user").getString("permissionId")
        else->error("Unsupported provider")
    }
    fun list(store:CloudStore,s:CloudSlot,key:String):List<CloudEntry>{
        val token=token(store,s);val result=ArrayList<CloudEntry>();var cursor="";val visited=HashSet<String>();var offset=0
        do{
            require(visited.add(cursor)){"Invalid cloud pagination"}
            when(s.kind){
                "Google Drive"->{
                    val args=mutableMapOf("q" to "'"+key.replace("\\","\\\\").replace("'","\\'")+"' in parents and trashed=false","fields" to "nextPageToken,files(id,name,mimeType,size,version)","pageSize" to "1000")
                    if(cursor.isNotEmpty())args["pageToken"]=cursor
                    val obj=json(auth(s.kind,token,DRIVE,args));val rows=obj.getJSONArray("files")
                    for(i in 0 until rows.length()){val a=rows.getJSONObject(i);result+=CloudEntry(a.getString("id"),a.getString("name"),a.optLong("size",-1),a.getString("mimeType")=="application/vnd.google-apps.folder",a.optString("version"))}
                    cursor=obj.optString("nextPageToken")
                }
                "Yandex Disk"->{
                    val obj=json(auth(s.kind,token,DISK,mapOf("path" to key,"offset" to offset.toString(),"limit" to "500"))).getJSONObject("_embedded")
                    val rows=obj.getJSONArray("items")
                    for(i in 0 until rows.length()){val a=rows.getJSONObject(i);result+=CloudEntry(a.getString("path"),a.getString("name"),a.optLong("size",-1),a.getString("type")=="dir",a.optString("modified"))}
                    offset+=rows.length();cursor=if(rows.length()>0 && offset<obj.getInt("total"))offset.toString() else ""
                }
                "Dropbox"->{
                    val first=cursor.isEmpty();val req=if(first)JSONObject().put("path",key).put("recursive",false).put("limit",1000) else JSONObject().put("cursor",cursor)
                    val obj=json(auth(s.kind,token,BOX+if(first)"list_folder" else "list_folder/continue",post=req));val rows=obj.getJSONArray("entries")
                    for(i in 0 until rows.length()){val a=rows.getJSONObject(i);if(a.optString(".tag")!="deleted")result+=CloudEntry(a.getString("id"),a.getString("name"),a.optLong("size",-1),a.getString(".tag")=="folder",a.optString("rev"))}
                    cursor=if(obj.optBoolean("has_more"))obj.getString("cursor") else ""
                }
                else->error("Unknown provider")
            };require(result.size<=50000){"Folder too large"}
        }while(cursor.isNotEmpty())
        return result
    }
    suspend fun upload(store:CloudStore,s:CloudSlot,file:java.io.File,name:String){
        require(store.flag(s,"write")&&JSONObject(store.vault.get(s.id)!!).optBoolean("write"))
        val t=token(store,s);val size=file.length();val bin="application/octet-stream".toMediaType()
        when(s.kind){
            "Google Drive"->{
                val req=auth(s.kind,t,"https://www.googleapis.com/upload/drive/v3/files",mapOf("uploadType" to "resumable"),JSONObject().put("name",name)).newBuilder()
                    .header("X-Upload-Content-Length",size.toString()).header("X-Upload-Content-Type","application/octet-stream").build()
                val target=CloudTransport.http.newCall(req).execute().use{r->require(r.isSuccessful);r.header("Location")?.toHttpUrl()?:error("No upload session")}
                require(target.isHttps && target.host.endsWith(".googleapis.com")&&target.username.isEmpty()&&target.password.isEmpty())
                java.io.DataInputStream(file.inputStream().buffered()).use{input->
                    var pos=0L;while(pos<size){kotlinx.coroutines.currentCoroutineContext().ensureActive();val data=ByteArray(minOf(5L shl 20,size-pos).toInt()).also{input.readFully(it)}
                        val last=pos+data.size-1
                        val q=Request.Builder().url(target).header("Content-Range","bytes $pos-$last/$size").put(data.toRequestBody(bin)).build()
                        CloudTransport.http.newCall(q).execute().use{r->if(last+1==size)require(r.code in setOf(200,201)) else require(r.code==308 && r.header("Range")=="bytes=0-$last")}
                        pos=last+1
                    }
                }
            }
            "Yandex Disk"->{
                val link=json(auth(s.kind,t,DISK+"/upload",mapOf("path" to "disk:/"+name,"overwrite" to "false"))).getString("href").toHttpUrl()
                require(link.isHttps&&link.username.isEmpty()&&link.password.isEmpty())
                CloudTransport.http.newCall(Request.Builder().url(link).put(file.asRequestBody(bin)).build()).execute().use{require(it.isSuccessful){"Upload failed (${it.code})"}}
            }
            "Dropbox"->{
                fun send(method:String,arg:JSONObject,data:ByteArray):String{
                    val req=Request.Builder().url("https://content.dropboxapi.com/2/files/upload_session/"+method).header("Authorization","Bearer "+t).header("Dropbox-API-Arg",arg.toString()).post(data.toRequestBody(bin)).build()
                    return CloudTransport.http.newCall(req).execute().use{r->require(r.isSuccessful){"Upload failed (${r.code})"}
                        r.body?.source()?.let{require(!it.request(1024L*1024+1));it.readUtf8()}.orEmpty()}
                }
                val session=JSONObject(send("start",JSONObject().put("close",false),ByteArray(0))).getString("session_id")
                java.io.DataInputStream(file.inputStream().buffered()).use{input->
                    var offset=0L;while(offset<size){kotlinx.coroutines.currentCoroutineContext().ensureActive();val data=ByteArray(minOf(8L shl 20,size-offset).toInt()).also{input.readFully(it)}
                        val cursor=JSONObject().put("session_id",session).put("offset",offset);send("append_v2",JSONObject().put("cursor",cursor).put("close",offset+data.size==size),data);offset+=data.size
                    }
                }
                send("finish",JSONObject().put("cursor",JSONObject().put("session_id",session).put("offset",size)).put("commit",JSONObject().put("path","/"+name).put("mode","add")),ByteArray(0))
            }
        }
    }
    fun read(store:CloudStore,s:CloudSlot,e:CloudEntry,start:Long,length:Int):ByteArray{
        val t=token(store,s)
        val q=when(s.kind){
            "Google Drive"->auth(s.kind,t,DRIVE.toHttpUrl().newBuilder().addPathSegment(e.key).build().toString(),mapOf("alt" to "media"))
            else->{
                val link=if(s.kind=="Dropbox")json(auth(s.kind,t,BOX+"get_temporary_link",post=JSONObject().put("path",e.key))).getString("link")
                    else json(auth(s.kind,t,DISK+"/download",mapOf("path" to e.key))).getString("href")
                val u=link.toHttpUrl();require(u.isHttps&&u.username.isEmpty()&&u.password.isEmpty()){"Invalid download URL"};Request.Builder().url(u).build()
            }
        };return CloudTransport.range(q,start,length,e.size)
    }
}
