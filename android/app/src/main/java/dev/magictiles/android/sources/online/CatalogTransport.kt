package dev.magictiles.android.sources.online

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.Inet6Address
import java.net.InetAddress
import java.net.Proxy
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

internal const val AUDIO_IMPORT_MAX=100L*1024*1024
internal const val CATALOG_BLOCK=512*1024
internal class CatalogFailure(message:String):IOException(message)
internal data class CatalogPart(val bytes:ByteArray,val total:Long)

internal fun publicCatalogAddress(ip:InetAddress):Boolean {
    if(ip.isAnyLocalAddress||ip.isLoopbackAddress||ip.isLinkLocalAddress||ip.isSiteLocalAddress||ip.isMulticastAddress)return false
    val b=ip.address.map{it.toInt() and 255}
    if(b.size==4)return b[0] !in listOf(0,127,255) && b[0]<224 &&
        !(b[0]==100&&b[1] in 64..127) && !(b[0]==198&&b[1] in 18..19) &&
        !(b[0]==192&&b[1]==0&&b[2] in 0..2) && !(b[0]==198&&b[1]==51&&b[2]==100) && !(b[0]==203&&b[1]==0&&b[2]==113)
    // Only global-unicast IPv6. Exclude transition/documentation ranges even when they are global-looking.
    return ip is Inet6Address && b.size==16 && (b[0] and 0xe0)==0x20 &&
        !(b[0]==0x20&&b[1]==0x02) && !(b[0]==0x20&&b[1]==0x01&&b[2] in (0x00..0x0f))
}
internal fun approvedCatalogHttps(u:HttpUrl)=u.isHttps&&u.port==443&&u.username.isEmpty()&&u.password.isEmpty()&&
    u.host.contains('.')&&u.host.none{it==':'}&&u.host.any{it in 'a'..'z'}&&u.fragment==null
internal fun domain(u:HttpUrl,host:String)=u.host==host||u.host.endsWith("."+host)

/** Fixed provider roots. Only test code injects an alternate HTTP transport and fixture roots. */
internal class CatalogTransport(client:OkHttpClient,private val approved:(HttpUrl)->Boolean) {
    private val client=client.newBuilder().followRedirects(false).followSslRedirects(false).build()
    companion object {
        fun production()=CatalogTransport(OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .proxy(Proxy.NO_PROXY).dns(object:Dns {
                override fun lookup(hostname:String):List<InetAddress> =
                    Dns.SYSTEM.lookup(hostname).filter(::publicCatalogAddress).ifEmpty{throw UnknownHostException("Provider returned no public address")}
            }).connectTimeout(12,TimeUnit.SECONDS).readTimeout(20,TimeUnit.SECONDS).build(),::approvedCatalogHttps)
    }
    /** Own the socket until the body is closed; cancellation works while reading headers or audio. */
    private class Exchange {
        private val cancelled=AtomicBoolean(false)
        private val inFlight=AtomicReference<Call?>()
        fun attach(call:Call){
            inFlight.set(call)
            if(cancelled.get())call.cancel()
        }
        fun cancel(){cancelled.set(true);inFlight.getAndSet(null)?.cancel()}
    }
    private suspend fun <T> cancellable(body:suspend(Exchange)->T):T=coroutineScope {
        val exchange=Exchange()
        // The IO child may be blocked in a socket read. A sibling remains free to close that socket.
        val observer=launch(start=CoroutineStart.UNDISPATCHED){
            try {awaitCancellation()} finally {exchange.cancel()}
        }
        try {withContext(Dispatchers.IO){body(exchange)}}
        catch(e:IOException){
            // OkHttp reports a socket close as an ordinary IOException. Preserve coroutine
            // cancellation semantics instead of turning a tap on Cancel into a provider error.
            currentCoroutineContext().ensureActive()
            throw e
        } finally {observer.cancel()}
    }
    private fun request(url:HttpUrl,accept:String,within:(HttpUrl)->Boolean,range:String?=null,exchange:Exchange?=null,timeoutSeconds:Long=25):Response {
        var next=url
        repeat(5){
            if(!approved(next)||!within(next))throw CatalogFailure("The provider redirected outside its supported public service.")
            val r=Request.Builder().url(next).header("Accept",accept).header("Accept-Encoding","identity")
                .header("Cache-Control","no-store").header("User-Agent","MagicTiles-Android/MusicCatalog")
                .apply{if(range!=null)header("Range",range)}.get().build()
            val call=client.newCall(r)
            call.timeout().timeout(timeoutSeconds,TimeUnit.SECONDS)
            exchange?.attach(call)
            val out=call.execute()
            if(out.code !in listOf(301,302,303,307,308))return out
            out.use{next=out.header("Location")?.let(next::resolve)?:throw CatalogFailure("Invalid provider redirect.")}
        }
        throw CatalogFailure("The provider redirected too many times.")
    }
    private fun check(code:Int) {
        if(code==401||code==403||code==451)throw CatalogFailure("The provider did not grant public access. Open its official page.")
        if(code==404)throw CatalogFailure("This track or release is no longer available.")
        if(code==429)throw CatalogFailure("The provider is busy. Wait before trying again.")
        if(code !in 200..299)throw CatalogFailure("The provider could not complete this request.")
    }
    suspend fun json(url:HttpUrl,within:(HttpUrl)->Boolean):JSONObject = cancellable{exchange->
        request(url,"application/json",within,exchange=exchange).use { r->
            check(r.code)
            val limit=8L*1024*1024
            val b=r.body?:throw CatalogFailure("No catalog response.")
            if(b.contentLength()>limit)throw CatalogFailure("Catalog response is too large.")
            val bytes=ByteArrayOutputStream().also{copy(b.byteStream(),limit,it)}
            try{JSONObject(bytes.toString("UTF-8"))}catch(_:Exception){throw CatalogFailure("The provider returned an unsupported catalog response.")}
        }
    }
    suspend fun poster(url:HttpUrl,within:(HttpUrl)->Boolean):ByteArray = cancellable{exchange->
        request(url,"image/webp, image/jpeg, image/png",within,exchange=exchange,timeoutSeconds=15).use { r->
            check(r.code)
            val mime=r.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase(java.util.Locale.ROOT)
            if(mime !in setOf("image/jpeg","image/png","image/webp"))throw CatalogFailure("No supported catalog artwork.")
            val body=r.body?:throw CatalogFailure("No catalog artwork.")
            val limit=512L*1024
            if(body.contentLength()>limit)throw CatalogFailure("Catalog artwork is too large.")
            ByteArrayOutputStream().also{copy(body.byteStream(),limit,it)}.toByteArray()
        }
    }
    private fun audioMime(r:Response):Boolean {
        val type=r.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase(java.util.Locale.ROOT)
        return type.startsWith("audio/")||type in setOf("application/octet-stream","application/x-flac")
    }
    fun range(url:HttpUrl,start:Long,length:Int,within:(HttpUrl)->Boolean):CatalogPart =
        readRange(url,start,length,within,null)
    suspend fun initialRange(url:HttpUrl,length:Int,within:(HttpUrl)->Boolean):CatalogPart =
        cancellable{exchange->readRange(url,0,length,within,exchange)}
    private fun readRange(url:HttpUrl,start:Long,length:Int,within:(HttpUrl)->Boolean,exchange:Exchange?):CatalogPart {
        require(start>=0&&start<8L*1024*1024*1024&&length in 1..CATALOG_BLOCK)
        request(url,"audio/*, application/octet-stream",within,"bytes=$start-${start+length-1}",exchange).use { r->
            check(r.code)
            if(!audioMime(r))throw CatalogFailure("The provider did not return audio.")
            val b=r.body?:throw CatalogFailure("The provider returned no audio.")
            val size=b.contentLength()
            val bounds=r.header("Content-Range")?.let{Regex("bytes (\\d+)-(\\d+)/(\\d+)").matchEntire(it)}
            val first=bounds?.groupValues?.get(1)?.toLongOrNull()
            val last=bounds?.groupValues?.get(2)?.toLongOrNull()
            val total=bounds?.groupValues?.get(3)?.toLongOrNull()
            val (expected,full)=when {
                r.code==200 && start==0L && size in 1..length.toLong()->size to size
                r.code==206 && first==start && last!=null && total!=null && total in 1..(8L shl 30) &&
                    start<total && last==minOf(start+length-1,total-1) -> (last-start+1) to total
                else->throw CatalogFailure("The provider did not return a seekable public stream.")
            }
            if(size>=0 && size!=expected)throw CatalogFailure("The provider returned an incomplete audio segment.")
            val buffer=ByteArray(expected.toInt())
            val input=b.byteStream();var pos=0
            while(pos<buffer.size){val n=input.read(buffer,pos,buffer.size-pos);if(n<=0)throw CatalogFailure("The provider cut off the audio.");pos+=n}
            if(input.read()!=-1)throw CatalogFailure("The provider returned unexpected extra audio.")
            return CatalogPart(buffer,full)
        }
    }
    suspend fun download(url:HttpUrl,out:File,expected:Long?,within:(HttpUrl)->Boolean,progress:(Float?)->Unit)=cancellable{exchange->
        request(url,"audio/*, application/octet-stream",within,exchange=exchange,timeoutSeconds=300).use { r->
            check(r.code)
            if(r.code!=200||!audioMime(r))throw CatalogFailure("The provider did not return a downloadable audio file.")
            val b=r.body?:throw CatalogFailure("The provider returned no audio.")
            val size=b.contentLength().takeIf{it>0}
            if((size?:0)>AUDIO_IMPORT_MAX||(expected?:0)>AUDIO_IMPORT_MAX||
                (size!=null&&expected!=null&&size!=expected))throw CatalogFailure("This audio exceeds the limit or changed on the provider.")
            val total=size?:expected
            progress(if(total!=null)0f else null)
            var last=0L
            val count=out.outputStream().buffered().use{sink->copy(b.byteStream(),AUDIO_IMPORT_MAX,sink){done->
                val now=System.nanoTime();if(total!=null&&now-last>=120_000_000){last=now;progress((done.toDouble()/total).coerceIn(0.0,0.99).toFloat())}
            }}
            if(count<=0||total!=null&&count!=total)throw CatalogFailure("The download did not finish.")
            progress(1f)
        }
    }
    private suspend fun copy(input:java.io.InputStream,limit:Long,out:java.io.OutputStream,progress:(Long)->Unit={}):Long{
        var size=0L;val buf=ByteArray(65536)
        while(true){
            currentCoroutineContext().ensureActive()
            val n=input.read(buf);if(n<0)break;if(n==0)continue
            size+=n;if(size>limit)throw CatalogFailure("The provider response exceeds the download limit.")
            out.write(buf,0,n);progress(size)
        }
        return size
    }
}
