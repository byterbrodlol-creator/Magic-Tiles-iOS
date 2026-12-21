package dev.magictiles.android.sources.online

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

internal enum class PublicCatalog(val title:String){
    AUDIUS("Audius"), ARCHIVE("Internet Archive")
}
internal data class CatalogRights(val playback:Boolean,val importAudio:Boolean,val license:HttpUrl?=null)
internal data class CatalogTrack(
    val provider:PublicCatalog,val id:String,val title:String,val artist:String,val album:String,
    val seconds:Double,val rights:CatalogRights,val details:HttpUrl?,val file:String?=null,
    val expectedBytes:Long?=null,val trackNo:Int?=null,val artwork:HttpUrl?=null
)
internal data class ArchiveRelease(val id:String,val title:String,val artist:String,val details:HttpUrl,val artwork:HttpUrl)
internal data class SearchPage<T>(val items:List<T>,val next:Int?)
internal data class CatalogAudio(val item:CatalogTrack,val endpoint:HttpUrl,val within:(HttpUrl)->Boolean,val extension:String,val forImport:Boolean)

internal object CatalogRules {
    private val audiusId=Regex("[A-Za-z0-9_-]{1,64}")
    private val archiveId=Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,159}")
    private val durationReg=Regex("[0-9]+(?:\\.[0-9]+)?")
    val formats=listOf("mp3","flac","m4a","aac","wav","aiff","aif","ogg","opus")
    fun id(provider:PublicCatalog,value:String)=when(provider){PublicCatalog.AUDIUS->audiusId;PublicCatalog.ARCHIVE->archiveId}.matches(value)
    fun format(name:String)=name.substringAfterLast('.',"").lowercase(Locale.ROOT).takeIf{it in formats}
    fun parts(name:String):List<String>?=name.takeIf{it.encodeToByteArray().size in 1..1024}
        ?.split('/')?.takeIf{parts->parts.all{it.isNotBlank()&&it!="."&&it!=".."&&it.none{c->c=='\\'||c.isISOControl()}}}
    fun query(raw:String)=raw.trim().take(160).filterNot(Char::isISOControl).trim()
    fun duration(raw:String?):Double {
        val parts=raw.orEmpty().split(':')
        if(parts.size !in 1..3||parts.any{!durationReg.matches(it)})return 0.0
        val values=parts.map{it.toDoubleOrNull()?:return 0.0}
        if(values.size>1&&values.drop(1).any{it>=60})return 0.0
        return values.fold(0.0){a,b->a*60+b}.takeIf{it.isFinite()&&it in 0.0..86400.0}?:0.0
    }
    fun flag(o:JSONObject,key:String):Boolean {
        val v=o.opt(key);if(v==null||v==JSONObject.NULL)return false
        if(v is JSONArray)return (0 until v.length()).any{i->flag(JSONObject().put("v",v.opt(i)),"v")}
        return if(v is Boolean)v else v.toString().trim().lowercase(Locale.ROOT) !in setOf("0","false","no","n","off","")
    }
    fun archiveLicense(raw:String?):CatalogRights {
        val blocked=CatalogRights(false,false)
        val u=raw?.let{runCatching{it.trim().toHttpUrl()}.getOrNull()}?:return blocked
        if(u.host !in setOf("creativecommons.org","www.creativecommons.org")||u.username.isNotEmpty()||u.password.isNotEmpty()||
            u.port!=(if(u.isHttps)443 else 80))return blocked
        val segments=u.pathSegments.filter(String::isNotBlank).map{it.lowercase(Locale.ROOT)}
        if(segments.size !in 3..4||(segments.size==4&&!segments.last().matches(Regex("legalcode|deed(?:\\.[a-z-]+)?"))))return blocked
        val (root,code,version)=segments
        val public=root=="publicdomain"&&version=="1.0"&&code in setOf("zero","mark")
        val cc=root=="licenses"&&version in setOf("1.0","2.0","2.5","3.0","4.0")&&
            code in setOf("by","by-sa","by-nc","by-nc-sa","by-nd","by-nc-nd")
        if(!public&&!cc)return blocked
        val clean="https://creativecommons.org/".toHttpUrl().newBuilder()
            .addPathSegment(root).addPathSegment(code).addPathSegment(version).addPathSegment("").build()
        return CatalogRights(true,public||code=="by"||code=="by-sa",clean)
    }
}
private fun JSONObject.text(key:String):String? {
    fun clean(v:Any?):String?=v?.takeUnless{it==JSONObject.NULL}?.toString()?.trim()?.filterNot(Char::isISOControl)?.take(1024)?.takeIf(String::isNotBlank)
    return when(val raw=opt(key)){
        is JSONArray->(0 until minOf(raw.length(),12)).mapNotNull{clean(raw.opt(it))}.joinToString(", ").takeIf(String::isNotBlank)
        else -> clean(raw)
    }
}
private fun JSONArray.objects()=(0 until length()).asSequence().mapNotNull(::optJSONObject)
internal class OnlineCatalog(
    private val http:CatalogTransport,
    private val audius:HttpUrl="https://api.audius.co/v1/".toHttpUrl(),
    private val archive:HttpUrl="https://archive.org/".toHttpUrl()
){
    companion object { fun production()=OnlineCatalog(CatalogTransport.production()) }
    private val audiusApi:(HttpUrl)->Boolean={u->u.host==audius.host}
    private val archiveApi:(HttpUrl)->Boolean={u->domain(u,archive.host)}
    private val audiusPage="https://audius.co/".toHttpUrl()
    private fun path(base:HttpUrl,vararg elements:String)=base.newBuilder().apply{elements.forEach(::addPathSegment)}
    private fun archiveFile(id:String,name:String):HttpUrl? {
        if(!CatalogRules.id(PublicCatalog.ARCHIVE,id))return null
        val parts=CatalogRules.parts(name)?:return null
        return path(archive,"download",id,*parts.toTypedArray()).build()
    }
    private fun knownAudiusLink(raw:String?):HttpUrl?=raw?.let{
        val link=if(it.startsWith("/")&&!it.startsWith("//"))audiusPage.resolve(it) else runCatching{it.toHttpUrl()}.getOrNull()
        link?.takeIf{u->approvedCatalogHttps(u)&&domain(u,"audius.co")}
    }
    private fun audiusTrack(o:JSONObject):CatalogTrack? {
        val id=o.text("id")?.takeIf{CatalogRules.id(PublicCatalog.AUDIUS,it)}?:return null
        val title=o.text("title")?:return null
        if(listOf("is_unlisted","is_private","is_deleted").any{CatalogRules.flag(o,it)})return null
        val gated=listOf("is_purchaseable","is_purchasable").any{CatalogRules.flag(o,it)}||o.optJSONArray("allowed_api_keys").let{it!=null&&it.length()>0}
        val canStream=!gated&&!CatalogRules.flag(o,"is_stream_gated")&&o.isNull("stream_conditions")&&
            (o.isNull("is_streamable")||o.opt("is_streamable")==true)
        val canImport=!gated&&!CatalogRules.flag(o,"is_download_gated")&&o.isNull("download_conditions")&&
            (o.opt("downloadable")==true||o.opt("is_downloadable")==true)
        val art=o.optJSONObject("artwork")?.let{a->listOf("480x480","150x150","1000x1000").firstNotNullOfOrNull{knownAudiusLink(a.text(it))}}
        return CatalogTrack(PublicCatalog.AUDIUS,id,title,o.optJSONObject("user")?.text("name").orEmpty(),
            o.text("album").orEmpty(),CatalogRules.duration(o.text("duration")),CatalogRights(canStream,canImport),knownAudiusLink(o.text("permalink")),artwork=art)
    }
    suspend fun audiusSearch(raw:String,page:Int):SearchPage<CatalogTrack> {
        require(page in 1..80)
        val q=CatalogRules.query(raw);require(q.isNotBlank()){"Enter a track or artist."}
        val size=12
        val url=path(audius,"tracks","search").addQueryParameter("query",q).addQueryParameter("limit",size.toString())
            .addQueryParameter("offset",((page-1)*size).toString()).addQueryParameter("app_name","MagicTilesAndroid").build()
        val rows=http.json(url,audiusApi).optJSONArray("data")?:throw CatalogFailure("Audius returned no search page.")
        return SearchPage(rows.objects().mapNotNull(::audiusTrack).distinctBy{it.id}.take(size).toList(),if(rows.length()>=size&&page<80)page+1 else null)
    }
    suspend fun archiveSearch(raw:String,page:Int):SearchPage<ArchiveRelease> {
        require(page in 1..100)
        val q=Regex("[\\p{L}\\p{N}]+").findAll(CatalogRules.query(raw)).take(10).map{it.value}.toList()
        require(q.isNotEmpty()){"Enter a track or artist."}
        val scope="(collection:netlabels OR collection:musopen OR collection:etree OR (collection:opensource_audio AND subject:music AND licenseurl:*))"
        val terms=q.joinToString(" AND "){token->listOf("title","creator","album","subject").joinToString(" OR ","(",")"){f->"$f:(\"$token\")"}}
        val size=12
        val url=path(archive,"advancedsearch.php").addQueryParameter("q","mediatype:audio AND $scope AND NOT (subject:podcast OR subject:audiobook) AND $terms")
            .addQueryParameter("output","json").addQueryParameter("rows",size.toString()).addQueryParameter("page",page.toString())
            .addQueryParameter("sort[]","downloads desc").addQueryParameter("sort[]","identifier asc").apply{listOf("identifier","title","creator").forEach{addQueryParameter("fl[]",it)}}.build()
        val body=http.json(url,archiveApi).optJSONObject("response")?:throw CatalogFailure("Internet Archive returned no search page.")
        val rows=body.optJSONArray("docs")?:throw CatalogFailure("Internet Archive returned no releases.")
        val result=rows.objects().mapNotNull{o->
            val id=o.text("identifier")?.takeIf{CatalogRules.id(PublicCatalog.ARCHIVE,it)}?:return@mapNotNull null
            ArchiveRelease(id,o.text("title")?:id,o.text("creator").orEmpty(),path(archive,"details",id).build(),path(archive,"services","img",id).build())
        }.distinctBy{it.id}.take(size).toList()
        return SearchPage(result,if(rows.length()>0&&page<100&&page*size<body.optLong("numFound",0L))page+1 else null)
    }
    suspend fun archiveTracks(id:String):List<CatalogTrack> {
        require(CatalogRules.id(PublicCatalog.ARCHIVE,id))
        val root=http.json(path(archive,"metadata",id).addQueryParameter("extended_err","1").build(),archiveApi)
        val meta=root.optJSONObject("metadata")?:throw CatalogFailure("The archive release is not available.")
        if(meta.text("identifier")?.let{it!=id}==true||meta.text("mediatype")?.lowercase(Locale.ROOT)!="audio"||
            CatalogRules.flag(root,"is_dark")||CatalogRules.flag(root,"access-restricted-item")||CatalogRules.flag(meta,"is_dark")||CatalogRules.flag(meta,"access-restricted-item"))return emptyList()
        if(Regex("(?i)audiobook|audio book|podcast|spoken[ -]word").containsMatchIn(meta.text("subject").orEmpty()))return emptyList()
        val rows=root.optJSONArray("files")?.objects()?.take(5000)?.toList().orEmpty()
        fun key(o:JSONObject)=o.text("original")?:o.text("name").orEmpty()
        fun strictLicense(o:JSONObject)=if(o.isNull("licenseurl"))null else CatalogRules.archiveLicense(o.text("licenseurl"))
        return rows.groupBy(::key).mapNotNull{(originalName,variants)->
            if(variants.any{(it.text("name")==originalName)&&
                (CatalogRules.flag(it,"private")||CatalogRules.flag(it,"access-restricted-item"))})return@mapNotNull null
            val media=variants.filter{file->val n=file.text("name").orEmpty()
                !CatalogRules.flag(file,"private")&&!CatalogRules.flag(file,"access-restricted-item")&&CatalogRules.format(n)!=null&&archiveFile(id,n)!=null}
            val selected=media.minWithOrNull(compareBy<JSONObject>{if(it.text("source")=="original")0 else 1}
                .thenBy{CatalogRules.formats.indexOf(CatalogRules.format(it.text("name").orEmpty()))}.thenBy{it.text("name")})?:return@mapNotNull null
            val original=variants.firstOrNull{it.text("name")==originalName}
            val name=selected.text("name")?:return@mapNotNull null
            val size=selected.text("size")?.toLongOrNull()?.takeIf{it>0}
            val originalRights=original?.let(::strictLicense)
            val chosen=strictLicense(selected)?:originalRights?:strictLicense(meta)?:CatalogRights(false,false)
            val rights=if(originalRights==null)chosen else chosen.copy(
                playback=chosen.playback&&originalRights.playback,importAudio=chosen.importAudio&&originalRights.importAudio)

            val number=(original?.text("track")?:selected.text("track"))?.substringBefore('/')?.toIntOrNull()?.takeIf{it>0}
            CatalogTrack(PublicCatalog.ARCHIVE,id,original?.text("title")?:selected.text("title")?:name.substringAfterLast('/').substringBeforeLast('.'),
                original?.text("artist")?:selected.text("artist")?:meta.text("creator").orEmpty(),
                original?.text("album")?:selected.text("album")?:meta.text("album")?:meta.text("title").orEmpty(),
                CatalogRules.duration(original?.text("length")?:selected.text("length")),rights.copy(importAudio=rights.importAudio&&(size?:0)<=AUDIO_IMPORT_MAX),
                path(archive,"details",id).build(),file=name,expectedBytes=size,trackNo=number,artwork=path(archive,"services","img",id).build())
        }.sortedWith(compareBy<CatalogTrack>{it.trackNo?:Int.MAX_VALUE}.thenBy{it.file}).take(300)
    }
    /** Re-check provider rights at the time of each explicit play/import, never trust old search rows. */
    suspend fun activate(old:CatalogTrack,importAudio:Boolean):CatalogAudio {
        val provider=old.provider
        val allowed=if(importAudio)old.rights.importAudio else old.rights.playback
        if(!allowed||!CatalogRules.id(provider,old.id))throw CatalogFailure("The provider does not allow this action.")
        val current=when(provider){
            PublicCatalog.AUDIUS->http.json(path(audius,"tracks",old.id).addQueryParameter("app_name","MagicTilesAndroid").build(),audiusApi)
                .optJSONObject("data")?.let(::audiusTrack)?.takeIf{it.id==old.id}
            PublicCatalog.ARCHIVE->archiveTracks(old.id).firstOrNull{it.file==old.file}
        }?:throw CatalogFailure("This audio is no longer available.")
        if(!(if(importAudio)current.rights.importAudio else current.rights.playback))throw CatalogFailure("The publisher changed access to this track.")
        return audio(current,importAudio)
    }
    suspend fun activateArchiveAlbum(id:String,offered:List<CatalogTrack>):List<CatalogAudio> {
        require(offered.size in 1..50 && offered.all{it.id==id&&it.provider==PublicCatalog.ARCHIVE&&it.rights.importAudio})
        val current=archiveTracks(id).filter{it.rights.importAudio}.associateBy{it.file}
        return offered.distinctBy{it.file}.mapNotNull{old->current[old.file]?.let{audio(it,true)}}
    }
    private fun audio(current:CatalogTrack,importAudio:Boolean)=when(current.provider){
            PublicCatalog.AUDIUS->CatalogAudio(current,path(audius,"tracks",current.id,if(importAudio)"download" else "stream")
                .addQueryParameter("app_name","MagicTilesAndroid").apply{if(importAudio)addQueryParameter("original","false")}.build(),
                {true},"mp3",importAudio)
            PublicCatalog.ARCHIVE->{
                val name=checkNotNull(current.file)
                CatalogAudio(current,checkNotNull(archiveFile(current.id,name)),archiveApi,checkNotNull(CatalogRules.format(name)),importAudio)
            }
        }
    suspend fun poster(provider:PublicCatalog,url:HttpUrl):ByteArray =
        http.poster(url,if(provider==PublicCatalog.ARCHIVE)archiveApi else { u->domain(u,"audius.co") })
    suspend fun initialRange(audio:CatalogAudio,length:Int=CATALOG_BLOCK):CatalogPart {
        require(!audio.forImport&&audio.item.rights.playback)
        return http.initialRange(audio.endpoint,length,audio.within)
    }
    fun range(audio:CatalogAudio,start:Long,length:Int):CatalogPart{
        require(!audio.forImport&&audio.item.rights.playback)
        return http.range(audio.endpoint,start,length,audio.within)
    }
    suspend fun download(audio:CatalogAudio,output:java.io.File,progress:(Float?)->Unit){
        require(audio.forImport&&audio.item.rights.importAudio)
        http.download(audio.endpoint,output,audio.item.expectedBytes,audio.within,progress)
    }
}
