package dev.magictiles.android.library

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.text.Normalizer
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

internal object MetadataLookup {
    private fun canon(s:String)=Normalizer.normalize(s.trim(),Normalizer.Form.NFD).lowercase(Locale.ROOT).filter(Char::isLetterOrDigit)
    private fun same(a:String,b:String)=canon(a).let{it.isNotBlank()&&it==canon(b)}
    private fun url(base:String,vararg q:Pair<String,String>)=Uri.parse(base).buildUpon().apply{q.filter{it.second.isNotBlank()}.forEach{(k,v)->appendQueryParameter(k,v)}}.build().toString()
    private suspend fun bytes(address:String,limit:Int):ByteArray = withContext(Dispatchers.IO){
        val conn=URL(address).openConnection() as HttpURLConnection
        conn.connectTimeout=8500;conn.readTimeout=12000;conn.instanceFollowRedirects=false
        conn.setRequestProperty("User-Agent","MagicTiles-Android (local music library; github.com/byterbrodlol-creator/Magic-Tiles-iOS)")
        try{require(conn.responseCode==200){"No matching recording"}
            conn.inputStream.use{input->ByteArrayOutputStream().use{output->val buf=ByteArray(8192)
                while(true){ensureActive();val n=input.read(buf);if(n<0)break;require(output.size()+n<=limit);output.write(buf,0,n)}
                output.toByteArray()
            }}
        }finally{conn.disconnect()}
    }
    suspend fun lyrics(title:String,artist:String,album:String,durationMs:Long):String {
        val duration=durationMs/1000.0
        require(title.isNotBlank()&&artist.isNotBlank()){"Enter a title and an artist"}
        fun match(rec:JSONObject):String? {
            if(!same(title,rec.optString("trackName"))||!same(artist,rec.optString("artistName")))return null
            val d=rec.optDouble("duration",0.0)
            if(duration>0 && d>0 && abs(d-duration)>6)return null
            fun clean(key:String)=if(rec.isNull(key))"" else rec.optString(key).trim().take(200000)
            val chosen=clean("syncedLyrics").ifBlank{clean("plainLyrics")}
            return chosen.takeIf{it.isNotBlank()}
        }
        try{
            val get=url("https://lrclib.net/api/get","track_name" to title,"artist_name" to artist,"album_name" to album,"duration" to (if(duration>0)duration.roundToInt().toString() else ""))
            match(JSONObject(bytes(get,1024*1024).toString(Charsets.UTF_8)))?.let{return it}
        }catch(e:CancellationException){throw e}catch(_:Exception){}
        val arr=JSONArray(bytes(url("https://lrclib.net/api/search","track_name" to title,"artist_name" to artist),2*1024*1024).toString(Charsets.UTF_8))
        return (0 until arr.length()).firstNotNullOfOrNull{idx->arr.optJSONObject(idx)?.let(::match)}?:error("No matching lyrics")
    }
    suspend fun cover(context:Context,title:String,artist:String,album:String,durationMs:Long):File = withContext(Dispatchers.IO){
        require(title.isNotBlank()&&artist.isNotBlank())
        val result=JSONObject(bytes(url("https://itunes.apple.com/search","term" to "$artist $title","entity" to "song","limit" to "35"),1024*1024).toString(Charsets.UTF_8)).optJSONArray("results")?:error("No matching cover")
        val item=(0 until result.length()).mapNotNull{result.optJSONObject(it)}.filter{
            same(title,it.optString("trackName"))&&same(artist,it.optString("artistName"))&&(durationMs<=0||abs(it.optLong("trackTimeMillis",durationMs)-durationMs)<6000)
        }.sortedByDescending{same(album,it.optString("collectionName"))}.firstOrNull()?:error("No matching cover")
        val link=URI(item.optString("artworkUrl100"));require(link.scheme=="https"&&link.host?.lowercase(Locale.ROOT)?.endsWith(".mzstatic.com")==true&&link.rawUserInfo==null&&link.port==-1){"Unverified artwork URL"}
        val image=bytes(link.toASCIIString().replace("100x100bb","600x600bb"),8*1024*1024)
        File.createTempFile("cover-result-",".img",context.cacheDir).apply{try{writeBytes(image)}catch(e:Exception){delete();throw e}}
    }
    suspend fun importText(context:Context,uri:Uri):String=withContext(Dispatchers.IO){
        require(uri.scheme=="content")
        context.contentResolver.openInputStream(uri)?.use{ip->val out=ByteArrayOutputStream()
            val b=ByteArray(8192);while(true){ensureActive();val n=ip.read(b);if(n<0)break;require(out.size()+n<=1024*1024){"Text file exceeds 1 MiB"};out.write(b,0,n)}
            out.toString("UTF-8").removePrefix("\uFEFF").also{require(it.isNotBlank()&&!it.contains('\u0000')){"Choose a text or LRC file"}}
        }?:error("Cannot read the selected lyrics")
    }
}
