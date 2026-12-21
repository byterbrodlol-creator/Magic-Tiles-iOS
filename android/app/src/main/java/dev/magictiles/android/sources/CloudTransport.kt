package dev.magictiles.android.sources

import android.util.Xml
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import kotlinx.coroutines.ensureActive
import org.xmlpull.v1.XmlPullParser
import org.json.JSONObject
import org.json.JSONArray
import com.amazonaws.auth.BasicAWSCredentials
import com.amazonaws.ClientConfiguration
import com.amazonaws.services.s3.AmazonS3Client
import com.amazonaws.services.s3.S3ClientOptions
import com.amazonaws.services.s3.model.GetObjectRequest
import com.amazonaws.services.s3.model.ListObjectsV2Request
import java.io.Closeable
import java.io.InputStream
import java.util.concurrent.TimeUnit

internal class CloudTransport(private val store:CloudStore, private val slot:CloudSlot):Closeable{
    init { if(slot.kind=="MEGA") MegaCloud.requireAvailable() } // Before accessing a legacy credential.
    private val secret=JSONObject(store.vault.get(slot.id)?:error("Reconnect this account"))
    private val isS3=slot.kind=="S3 / R2"
    private val endpoint by lazy{endpoint(slot.endpoint)}
    private val s3:AmazonS3Client?=if(!isS3)null else AmazonS3Client(BasicAWSCredentials(secret.getString("user"),secret.getString("password")),
        ClientConfiguration().apply{signerOverride="AWSS3V4SignerType";maxErrorRetry=2;connectionTimeout=12000;socketTimeout=30000}).apply{
        val e=this@CloudTransport.endpoint
        require(e.pathSegments.filter(String::isNotBlank).size==1){"S3 address must include exactly one bucket"}
        setEndpoint(e.newBuilder().encodedPath("/").build().toString().trimEnd('/'));setSignerRegionOverride(slot.region.ifBlank{"auto"})
        setS3ClientOptions(S3ClientOptions.builder().setPathStyleAccess(true).build())
    }
    override fun close(){s3?.shutdown()}
    private val api get()=slot.kind in setOf("Dropbox","Yandex Disk","Google Drive")
    fun root():String=when(slot.kind){"S3 / R2","Dropbox","MEGA"->"";"Google Drive"->"root";"Yandex Disk"->"disk:/";else->endpoint.toString()}
    fun children(folder:String):List<CloudEntry>{
        if(slot.kind=="MEGA")return MegaCloud.folder(store,slot,folder,secret.getString("session"))
        if(api)return OAuthCloud.list(store,slot,folder)
        if(isS3){
            val result=ArrayList<CloudEntry>();var token:String?=null
            val pages=HashSet<String>()
            do{
                val req=ListObjectsV2Request().withBucketName(endpoint.pathSegments.first()).withPrefix(folder).withDelimiter("/").withMaxKeys(1000).withContinuationToken(token)
                val page=s3!!.listObjectsV2(req)
                result.addAll(page.commonPrefixes.orEmpty().filter{it!=folder}.map{CloudEntry(it,it.trimEnd('/').substringAfterLast('/'),0,true)})
                result.addAll(page.objectSummaries.orEmpty().filter{!it.key.endsWith('/')}.map{CloudEntry(it.key,it.key.substringAfterLast('/'),it.size,false,it.eTag.orEmpty())})
                require(result.size<=50000){"Folder too large"};token=if(page.isTruncated)page.nextContinuationToken else null
                if(token!=null)require(pages.add(token)){"Invalid S3 pagination"}
            }while(token!=null)
            return result
        }
        val url=within(endpoint,folder)?:error("Invalid folder")
        val request=Request.Builder().url(url).header("Authorization",Credentials.basic(secret.getString("user"),secret.getString("password"),Charsets.UTF_8))
            .header("Depth","1").method("PROPFIND",("""<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/><d:getetag/></d:prop></d:propfind>""").toRequestBody("application/xml".toMediaType())).build()
        return http.newCall(request).execute().use{r->require(r.code==207 || r.code==200){"Folder request failed (${r.code})"}
            val stream=r.body?.byteStream()?:error("Empty response");davRows(stream,endpoint,url)}
    }
    suspend fun upload(file:java.io.File,name:String){
        require(store.flag(slot,"write")&&name.matches(Regex("Spectrum[A-Za-z0-9._-]{1,160}\\.spectrum")))
        if(api){OAuthCloud.upload(store,slot,file,name);return}
        if(slot.kind=="MEGA"){MegaCloud.upload(store,slot,file,name,secret.getString("session"));return}
        if(isS3){
            val bucket=endpoint.pathSegments.first();val sdk=requireNotNull(s3)
            if(file.length()<=16L*1024*1024){sdk.putObject(bucket,name,file);return}
            val upload=sdk.initiateMultipartUpload(com.amazonaws.services.s3.model.InitiateMultipartUploadRequest(bucket,name)).uploadId
            try{
                var offset=0L;var index=1;val parts=ArrayList<com.amazonaws.services.s3.model.PartETag>()
                val chunk=maxOf(8L shl 20,(file.length()/9000L)+1)
                while(offset<file.length()){kotlinx.coroutines.currentCoroutineContext().ensureActive();val len=minOf(chunk,file.length()-offset)
                    val req=com.amazonaws.services.s3.model.UploadPartRequest().withBucketName(bucket).withKey(name).withUploadId(upload).withPartNumber(index++).withFileOffset(offset).withFile(file).withPartSize(len)
                    parts.add(sdk.uploadPart(req).partETag);offset+=len
                }
                sdk.completeMultipartUpload(com.amazonaws.services.s3.model.CompleteMultipartUploadRequest(bucket,name,upload,parts))
            }catch(t:Throwable){runCatching{sdk.abortMultipartUpload(com.amazonaws.services.s3.model.AbortMultipartUploadRequest(bucket,name,upload))};throw t};return
        }
        val url=endpoint.newBuilder().addPathSegment(name).build()
        val req=Request.Builder().url(url).header("Authorization",Credentials.basic(secret.getString("user"),secret.getString("password"),Charsets.UTF_8))
            .header("If-None-Match","*").put(file.asRequestBody("application/octet-stream".toMediaType())).build()
        http.newCall(req).execute().use{require(it.isSuccessful){"Backup upload failed (${it.code})"}}
    }
    fun read(entry:CloudEntry,start:Long,length:Int):ByteArray{
        require(start>=0&&length in 1..(512*1024))
        if(slot.kind=="MEGA")return MegaCloud.read(store,slot,entry,start,length,secret.getString("session"))
        if(api)return OAuthCloud.read(store,slot,entry,start,length)
        if(isS3){
            val req=GetObjectRequest(endpoint.pathSegments.first(),entry.key).withRange(start,start+length-1)
            if(entry.rev.isNotBlank())req.setMatchingETagConstraints(listOf(entry.rev))
            val obj=s3!!.getObject(req);return obj.objectContent.use{bounded(it,length)}
        }
        val url=within(endpoint,entry.key)?:error("Invalid recording address")
        val req=Request.Builder().url(url).header("Authorization",Credentials.basic(secret.getString("user"),secret.getString("password"),Charsets.UTF_8))
            .apply{if(entry.rev.isNotBlank() && !entry.rev.startsWith("W/"))header("If-Match",entry.rev)}.build()
        return range(req,start,length,entry.size)
    }
    companion object{
        val http=OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).connectTimeout(12,TimeUnit.SECONDS).readTimeout(35,TimeUnit.SECONDS).build()
        fun endpoint(raw:String):HttpUrl {val u=raw.trim().toHttpUrl()
            require(u.isHttps&&u.username.isEmpty()&&u.password.isEmpty()&&u.query==null&&u.fragment==null&&
                !Regex("""(?i)(?:^|/)(?:\.|%2e){1,2}(?:/|$)|%2f|%5c""").containsMatchIn(raw)){"Use a clean HTTPS collection endpoint"}
            return u
        }
        fun within(root:HttpUrl,raw:String):HttpUrl?{
            if(Regex("""(?i)(?:^|/)(?:\.|%2e){1,2}(?:/|$)|%2f|%5c""").containsMatchIn(raw))return null
            val u=root.resolve(raw)?:return null;val prefix=root.encodedPath.trimEnd('/')
            return u.takeIf{u.isHttps&&u.host==root.host&&u.port==root.port&&u.username.isEmpty()&&u.password.isEmpty()&&u.query==null&&u.fragment==null&&
                (u.encodedPath==prefix || u.encodedPath.startsWith(prefix+"/"))}
        }
        fun davRows(input:InputStream,root:HttpUrl,folder:HttpUrl):List<CloudEntry>{
            val x=Xml.newPullParser();x.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES,true);x.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL,false);x.setInput(input,null)
            val out=ArrayList<CloudEntry>();var active=false;var href="";var name="";var size=-1L;var dir=false;var rev=""
            var event=x.eventType;var n=0
            while(event!=XmlPullParser.END_DOCUMENT){
                require(++n<=250000){"Folder response too large"}
                if(event==XmlPullParser.START_TAG)when(x.name){
                    "response"->{active=true;href="";name="";size=-1;dir=false;rev=""}
                    "href"->if(active)href=x.nextText()
                    "displayname"->if(active)name=x.nextText()
                    "getcontentlength"->if(active)size=x.nextText().toLongOrNull()?:-1L
                    "getetag"->if(active)rev=x.nextText()
                    "collection"->if(active)dir=true
                }
                if(event==XmlPullParser.END_TAG&&x.name=="response"){
                    val candidate=folder.resolve(href)?.toString()?.let{within(root,it)}
                    if(candidate!=null&&candidate.encodedPath.trimEnd('/')!=folder.encodedPath.trimEnd('/')){
                        out.add(CloudEntry(candidate.toString(),name.ifBlank{candidate.pathSegments.lastOrNull{it.isNotBlank()}.orEmpty()},size,dir,rev))
                    }
                    active=false
                };event=x.next()
            };return out
        }
        fun bounded(input:InputStream,length:Int):ByteArray{
            val bytes=ByteArray(length);var filled=0;while(filled<length){val n=input.read(bytes,filled,length-filled);if(n<0)break;if(n==0)break;filled+=n}
            return if(filled==length)bytes else bytes.copyOf(filled)
        }
        fun range(req:Request,start:Long,length:Int,size:Long):ByteArray{
            val q=req.newBuilder().header("Range","bytes=$start-${start+length-1}").header("Accept-Encoding","identity").build()
            return http.newCall(q).execute().use{r->
                if(r.code==206){
                    val match=Regex("""bytes (\d+)-(\d+)/(\d+|\*)""").matchEntire(r.header("Content-Range").orEmpty()) ?: error("Invalid range")
                    val end=match.groupValues[2].toLong();require(match.groupValues[1].toLong()==start && end in start until start+length && (size<0||match.groupValues[3]==size.toString())){"Source recording changed"}
                    bounded(r.body?.byteStream()?:error("Empty audio"),(end-start+1).toInt()).also{require(it.size.toLong()==end-start+1){"Incomplete audio"}}
                }else{require(r.code==200 && start==0L && size in 0..length.toLong()){"Provider did not return the requested audio range (${r.code})"}
                    bounded(r.body?.byteStream()?:error("Empty audio"),length)}
            }
        }
    }
}
