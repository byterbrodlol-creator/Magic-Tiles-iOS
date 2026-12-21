package dev.magictiles.android.library

import android.net.Uri
import kotlinx.coroutines.*
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.util.Locale

internal data class ArtistSong(
    val id:Long,val artistId:Long,val title:String,val artist:String,val album:String,
    val store:String?,val sample:String?,val durationMs:Long=0
)
internal data class ArtistRelease(val id:Long,val title:String,val year:String,val count:Int,val date:String="")
internal data class ArtistInfo(val songs:List<ArtistSong>,val releases:List<ArtistRelease>,val bio:String?,val wiki:String?,val related:List<String>,val failed:Boolean,val portrait:String?=null)
internal object ArtistCatalog {
    private const val APPLE="https://itunes.apple.com/"
    private fun same(a:String,b:String)=a.trim().equals(b.trim(),true)
    private fun safe(url:String,host:(String)->Boolean):URI? = runCatching { URI(url).takeIf{it.scheme=="https"&&it.rawUserInfo==null&&it.port==-1&&host(it.host?.lowercase(Locale.ROOT).orEmpty())} }.getOrNull()
    internal fun storeURL(link:String,id:Long):String? {
        val uri=safe(link){it=="itunes.apple.com"||it=="music.apple.com"}?:return null
        val params=uri.rawQuery.orEmpty().split('&').filter{it.isNotBlank()}
        if(params.none{it=="i=$id"} && uri.path.substringAfterLast('/')!="$id")return null
        return "https://itunes.apple.com"+uri.rawPath+"?"+(params.filterNot{it.startsWith("app=")}+"app=itunes").joinToString("&")
    }
    private suspend fun fetch(base:String,vararg query:Pair<String,String>):JSONObject=withContext(Dispatchers.IO){
        val url=Uri.parse(base).buildUpon().apply{query.forEach{(k,v)->appendQueryParameter(k,v)}}.build()
        val conn=URL(url.toString()).openConnection() as HttpURLConnection
        conn.connectTimeout=12000;conn.readTimeout=14000;conn.instanceFollowRedirects=false
        conn.setRequestProperty("Accept","application/json");conn.setRequestProperty("User-Agent","MagicTiles-Android/1.0 (artist profile; github.com/byterbrodlol-creator/Magic-Tiles-iOS)")
        try {require(conn.responseCode==200){"Catalog unavailable"};val data=conn.inputStream.use{stream->
            val output=java.io.ByteArrayOutputStream(); val bytes=ByteArray(8192)
            while(true){ensureActive();val n=stream.read(bytes);if(n<0)break;require(output.size()+n<=2*1024*1024);output.write(bytes,0,n)}
            output.toString("UTF-8")};JSONObject(data)
        }finally{conn.disconnect()}
    }
    private fun JSONObject.objects(key:String)=optJSONArray(key)?.let{arr->(0 until arr.length()).mapNotNull{arr.optJSONObject(it)}}.orEmpty()
    private fun JSONObject.song():ArtistSong? {
        val id=optLong("trackId");val aid=optLong("artistId");val title=optString("trackName");val artist=optString("artistName")
        if(id<=0||aid<=0||title.isBlank()||artist.isBlank()||optString("wrapperType")!="track"||optString("kind","song")!="song")return null
        val store=storeURL(optString("trackViewUrl"),id)
        return ArtistSong(id,aid,title,artist,optString("collectionName"),store, if(store==null)null else safe(optString("previewUrl")){it.endsWith(".itunes.apple.com")}?.toASCIIString(),
            optLong("trackTimeMillis").takeIf{it in 1000..3_600_000L}?:0)
    }
    internal suspend fun album(id:Long):List<ArtistSong>{
        require(id>0)
        return fetch(APPLE+"lookup","id" to id.toString(),"entity" to "song","limit" to "200").objects("results").mapNotNull{it.song()}.distinctBy{it.id}
    }
    /** Verify a bounded canonical edition before showing a preview or contacting a Telegram bot. */
    suspend fun reference(release:ArtistRelease,artist:String):ArtistAlbumReference?{
        require(AlbumProtocol.validLabel(release.title)&&AlbumProtocol.validLabel(artist)&&release.count in 1..50)
        val a=artist.replace('"',' ')
        val t=release.title.replace('"',' ')
        val found=fetch("https://api.deezer.com/search/album","q" to "artist:\"$a\" album:\"$t\"","limit" to "30")
            .objects("data").map{album->AlbumCandidate(album.optLong("id"),album.optString("title"),
                album.optJSONObject("artist")?.optString("name").orEmpty(),album.optInt("nb_tracks").takeIf{it>0},
                album.optString("release_date").takeIf{it.isNotBlank()})}
        val choice=AlbumProtocol.chooseRelease(found,release.title,artist,release.count,release.date)?:return null
        val obj=fetch("https://api.deezer.com/album/"+choice.id)
        val title=obj.optString("title")
        val owner=obj.optJSONObject("artist")?.optString("name").orEmpty()
        if(obj.optLong("id")!=choice.id||obj.optInt("nb_tracks")!=release.count||
            !AlbumProtocol.exact(title,release.title)||!AlbumProtocol.exact(owner,artist))return null
        val tracks=obj.optJSONObject("tracks")?.objects("data").orEmpty().map{row->
            AlbumRecording(row.optLong("id"),row.optString("title"),row.optJSONObject("artist")?.optString("name").orEmpty(),row.optInt("duration"))
        }
        return ArtistAlbumReference(choice.id,title,owner,tracks).takeIf{it.valid&&it.tracks.size==release.count}
    }
    private data class Biography(val text:String,val link:String,val portrait:String?)
    internal fun trustedArtistPortrait(url:String):URI? =
        safe(url){it=="upload.wikimedia.org"}?.takeIf{it.rawPath?.startsWith("/wikipedia/")==true && it.rawQuery==null && it.rawFragment==null}
    /** Only the explicitly opened online artist profile can request a portrait. */
    internal suspend fun portrait(url:String):ByteArray?=withContext(Dispatchers.IO){
        val uri=trustedArtistPortrait(url)?:return@withContext null
        attempt {
            val conn=uri.toURL().openConnection() as HttpURLConnection
            conn.connectTimeout=10000;conn.readTimeout=12000;conn.instanceFollowRedirects=false
            conn.setRequestProperty("Accept","image/jpeg,image/png,image/webp,image/gif")
            conn.setRequestProperty("User-Agent","MagicTiles-Android/1.0 (artist profile; github.com/byterbrodlol-creator/Magic-Tiles-iOS)")
            try{
                require(conn.responseCode==200)
                require(conn.contentType?.substringBefore(';')?.lowercase(Locale.ROOT) in setOf("image/jpeg","image/png","image/webp","image/gif"))
                val max=8*1024*1024
                require(conn.contentLengthLong<=max)
                conn.inputStream.use{ input->
                    val bytes=ByteArray(8192);val result=java.io.ByteArrayOutputStream()
                    while(true){ensureActive();val len=input.read(bytes);if(len<0)break;require(result.size()+len<=max);result.write(bytes,0,len)}
                    result.toByteArray()
                }
            }finally{conn.disconnect()}
        }
    }
    private suspend fun biography(name:String,language:String):Biography?{
        val lang=if(language=="ru")"ru" else "en"
        val names=listOf(name)+ (if(lang=="ru") listOf("группа","певица","музыкант") else listOf("band","singer","musician")).map{"$name ($it)"}
        val obj=fetch("https://$lang.wikipedia.org/w/api.php","format" to "json","formatversion" to "2","action" to "query","redirects" to "1","prop" to "extracts|pageimages|info|pageprops","pithumbsize" to "450",
            "inprop" to "url","exintro" to "1","explaintext" to "1","exchars" to "680","exlimit" to "max","titles" to names.joinToString("|"))
        val pages=obj.optJSONObject("query")?.objects("pages").orEmpty()
        return pages.firstNotNullOfOrNull{p->
            val text=p.optString("extract").take(1000)
            val u=safe(p.optString("fullurl")){it=="$lang.wikipedia.org"}
            if(u==null||p.optJSONObject("pageprops")?.has("disambiguation")==true||names.none{same(it,p.optString("title"))}||
                listOf("групп","музык","пев","рэпер","исполн","дуэт","band","singer","musician","rapper","duo","producer").none{text.contains(it,true)})null else {
                val url=p.optJSONObject("thumbnail")?.optString("source")?.let(::trustedArtistPortrait)?.toASCIIString()
                Biography(text,u.toASCIIString(),url)
            }
        }
    }
    private suspend fun neighbors(name:String):List<String>{
        val exact=fetch("https://api.deezer.com/search/artist","q" to name,"limit" to "20").objects("data").filter{same(it.optString("name"),name)}
            .map{it.optLong("id")}.filter{it>0}.distinct().singleOrNull()?:return emptyList()
        return fetch("https://api.deezer.com/artist/$exact/related","limit" to "12").objects("data").map{it.optString("name").trim()}
            .filter{it.length in 1..120&&!same(it,name)&&it.none(Char::isISOControl)}.distinctBy{it.lowercase(Locale.ROOT)}.take(8)
    }
    private suspend fun <T> attempt(block:suspend ()->T):T?=try{block()}catch(e:CancellationException){throw e}catch(e:Exception){null}
    suspend fun load(name:String,seed:String,language:String):ArtistInfo=coroutineScope{
        require(name.length in 1..120 && name.none(Char::isISOControl))
        val s=async{attempt{fetch(APPLE+"search","term" to name,"entity" to "song","attribute" to "artistTerm","limit" to "150").objects("results")
            .mapNotNull{it.song()}.filter{same(it.artist,name)}.distinctBy{it.id}}}
        val r=async{attempt{fetch(APPLE+"search","term" to name,"entity" to "album","attribute" to "artistTerm","limit" to "100").objects("results")}}
        val b=async{attempt{biography(name,language)}};val n=async{attempt{neighbors(name)}}
        val songs=s.await();val aid=(songs?.firstOrNull{same(it.title,seed)}?:songs?.firstOrNull())?.artistId;val releases=r.await()
        val records=releases.orEmpty().filter{same(it.optString("artistName"),name)&&(aid==null||it.optLong("artistId")==aid)&&it.optLong("collectionId")>0}
            .map{ArtistRelease(it.optLong("collectionId"),it.optString("collectionName"),it.optString("releaseDate").take(4),it.optInt("trackCount"),it.optString("releaseDate").take(10))}.distinctBy{it.id}
        val info=b.await();ArtistInfo(songs.orEmpty().filter{it.artistId==aid},records,info?.text,info?.link,n.await().orEmpty(),songs==null&&releases==null,portrait=info?.portrait)
    }
}
