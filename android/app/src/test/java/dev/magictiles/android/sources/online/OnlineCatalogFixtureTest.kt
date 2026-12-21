package dev.magictiles.android.sources.online

import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.io.File
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CopyOnWriteArrayList

class OnlineCatalogFixtureTest {
    private lateinit var fixture:MockWebServer
    private lateinit var api:OnlineCatalog
    private val seen=CopyOnWriteArrayList<String>()
    @Volatile private var gate=false
    @Volatile private var badRange=false
    @Volatile private var wrongMime=false
    @Volatile private var badRedirect=false
    @Volatile private var dark=false
    private val sample=ByteBuffer.allocate(52).order(ByteOrder.LITTLE_ENDIAN).apply{
        put("RIFF".encodeToByteArray());putInt(44);put("WAVEfmt ".encodeToByteArray());putInt(16);putShort(1);putShort(1)
        putInt(8000);putInt(16000);putShort(2);putShort(16);put("data".encodeToByteArray());putInt(8);putLong(0)
    }.array()

    private fun reply(status:Int,body:ByteArray,type:String)=MockResponse()
        .setResponseCode(status).setHeader("Content-Type",type).setBody(Buffer().write(body))
    private fun json(body:String,status:Int=200)=reply(status,body.encodeToByteArray(),"application/json")
    private fun track(id:String="good",annotation:String="")="""{"id":"$id","title":"Synthetic recording","duration":12,
        "user":{"name":"Fixture Artist"},"permalink":"/fixture/synthetic","is_downloadable":true$annotation}"""
    private fun audio(request:RecordedRequest):MockResponse {
        if(badRedirect)return MockResponse().setResponseCode(302).setHeader("Location","http://localhost:1/private-media")
        val range=request.getHeader("Range")
        val type=if(wrongMime)"text/html" else "audio/wav"
        if(range==null)return reply(200,sample,type)
        val bounds=range.removePrefix("bytes=").split('-')
        val from=bounds[0].toInt();val last=minOf(bounds[1].toInt(),sample.lastIndex)
        return reply(206,sample.copyOfRange(from,last+1),type)
            .setHeader("Content-Range","bytes ${from+if(badRange)1 else 0}-$last/${sample.size}")
    }
    @Before fun init(){
        fixture=MockWebServer().apply {
            dispatcher=object:Dispatcher() {
                override fun dispatch(request:RecordedRequest):MockResponse{
                    val url=requireNotNull(request.requestUrl)
                    val path=url.encodedPath
                    val query=url.encodedQuery.orEmpty()
                    seen+="$path?$query"
                    return when{
                path=="/v1/tracks/search"&&"outage" in query->json("{}",429)
                path=="/v1/tracks/search"&&"offset=12" in query->json("""{"data":[${track("next")}]}""")
                path=="/v1/tracks/search"->json("""{"data":[${track()},${track("gated",",\"stream_conditions\":{},\"download_conditions\":{}")},${track("unlisted",",\"is_unlisted\":true")},
                    ${(0..8).joinToString(","){track("extra$it",",\"is_download_gated\":true")}}]}""")
                path=="/v1/tracks/good"->json("""{"data":${track(annotation=if(gate)",\"is_stream_gated\":true,\"is_download_gated\":true" else "")}}""")
                path=="/advancedsearch.php"->json("""{"response":{"numFound":42,"docs":[{"identifier":"fixture-album","title":"Approved","creator":["Example","Artist"]},{"identifier":"../bad","title":"Exclude"}]}}""")
                path=="/metadata/fixture-album"->json("""{"is_dark":$dark,"metadata":{"identifier":"fixture-album","mediatype":"audio","title":"Approved","creator":"Example Artist",
                    "licenseurl":"https://creativecommons.org/licenses/by/4.0/"},"files":[
                    {"name":"demo.wav","source":"original","title":"Authorized WAV","track":"1/6","size":"52","length":"00:12"},
                    {"name":"demo-enc.mp3","original":"demo.wav","source":"derivative","size":"52"},
                    {"name":"nc.mp3","source":"original","licenseurl":"https://creativecommons.org/licenses/by-nc/4.0/"},
                    {"name":"rogue.mp3","source":"original","licenseurl":"https://creativecommons.org.example/licenses/by/4.0/"},
                    {"name":"restricted.wav","access-restricted-item":"true","source":"original"},
                    {"name":"restricted.mp3","original":"restricted.wav","source":"derivative"},
                    {"name":"hidden.wav","private":"true","source":"original"},
                    {"name":"hidden.mp3","original":"hidden.wav","source":"derivative"},
                    {"name":"../escape.mp3","source":"original"}
                ]}""")
                path=="/download/fixture-album/demo.wav" || path in setOf("/v1/tracks/good/stream","/v1/tracks/good/download")->audio(request)
                        else->json("{}",404)
                    }
                }
            }
            start(InetAddress.getByName("127.0.0.1"),0)
        }
        val root="http://127.0.0.1:${fixture.port}/".toHttpUrl()
        api=OnlineCatalog(CatalogTransport(OkHttpClient()){it.host=="127.0.0.1"&&it.port==fixture.port},root.resolve("v1/")!!,root)
    }
    @After fun done(){fixture.shutdown()}

    @Test fun audiusPagingAndArchiveProviderErrorsAreIndependent()=runBlocking{
        val first=api.audiusSearch("artist",1)
        assertEquals(2,first.next)
        assertEquals("next",api.audiusSearch("artist",2).items.single().id)
        assertFalse(first.items.any{it.id=="unlisted"})
        val gated=first.items.single{it.id=="gated"}
        assertFalse(gated.rights.playback);assertFalse(gated.rights.importAudio)
        val count=seen.size
        assertTrue(runCatching{api.activate(gated,true)}.isFailure)
        assertEquals(count,seen.size)
        assertTrue(runCatching{api.audiusSearch("outage",1)}.isFailure)
        val archive=api.archiveSearch("hello* OR :*/",1)
        assertEquals("fixture-album",archive.items.single().id);assertEquals(2,archive.next)
        assertFalse(seen.last().contains("%2A+OR"))
    }

    @Test fun archiveRightsUngatedPlaybackAndExplicitImportsAreDistinct()=runBlocking{
        val songs=api.archiveTracks("fixture-album")
        assertEquals(setOf("demo.wav","nc.mp3","rogue.mp3"),songs.mapNotNull{it.file}.toSet())
        val allowed=songs.single{it.file=="demo.wav"}
        assertTrue(allowed.rights.playback);assertTrue(allowed.rights.importAudio);assertEquals(12.0,allowed.seconds,0.0)
        val nc=songs.single{it.file=="nc.mp3"}
        assertTrue(nc.rights.playback);assertFalse(nc.rights.importAudio)
        val wrong=songs.single{it.file=="rogue.mp3"}
        assertFalse(wrong.rights.playback);assertFalse(wrong.rights.importAudio)
        assertEquals(1,api.activateArchiveAlbum("fixture-album",listOf(allowed)).size)
        val stream=api.activate(allowed,false)
        assertArrayEquals(sample.copyOfRange(4,21),api.range(stream,4,17).bytes)
        assertEquals(sample.size.toLong(),api.range(stream,4,17).total)
        val temp=File.createTempFile("catalog-fixture-",".wav")
        try{val marks=mutableListOf<Float?>()
            val active=seen.size
            assertTrue(runCatching{api.download(stream,temp){}}.isFailure)
            assertEquals(active,seen.size)
            val permit=api.activate(allowed,true)
            assertTrue(runCatching{api.range(permit,0,8)}.isFailure)
            api.download(permit,temp){marks.add(it)}
            assertArrayEquals(sample,temp.readBytes());assertEquals(0f,marks.first());assertEquals(1f,marks.last())
        }finally{temp.delete()}
        dark=true
        assertTrue(api.archiveTracks("fixture-album").isEmpty())
        assertTrue(runCatching{api.activate(allowed,false)}.isFailure)
    }

    @Test fun audioRequiresLivePermissionAndValidatedMediaRanges()=runBlocking{
        val track=api.audiusSearch("normal",1).items.first()
        val live=api.activate(track,false)
        assertArrayEquals(sample.copyOfRange(0,12),api.range(live,0,12).bytes)
        val original=seen.size
        gate=true
        assertTrue(runCatching{api.activate(track,true)}.isFailure)
        assertEquals(original+1,seen.size)
        assertTrue(seen.none{it.startsWith("/v1/tracks/good/download")})
        badRange=true
        assertTrue(runCatching{api.range(live,4,8)}.isFailure)
        badRange=false;wrongMime=true
        assertTrue(runCatching{api.range(live,0,8)}.isFailure)
        wrongMime=false;badRedirect=true
        assertEquals("The provider redirected outside its supported public service.",
            runCatching{api.range(live,0,8)}.exceptionOrNull()?.message)
    }

    @Test fun onlyCanonicalRightsAndPublicAddressesAreAccepted(){
        listOf("127.0.0.1","172.16.0.1","169.254.169.254","10.0.0.1","100.64.0.1","192.0.2.1","::1","fc00::1","::ffff:127.0.0.1")
            .forEach{assertFalse(it,publicCatalogAddress(InetAddress.getByName(it)))}
        assertTrue(publicCatalogAddress(InetAddress.getByName("8.8.8.8")))
        assertNull(CatalogRules.parts("../bad.wav"))
        assertNull(CatalogRules.parts("bad//path.wav"))
        assertFalse(CatalogRules.archiveLicense("https://creativeCommons.org:444/licenses/by/4.0/").importAudio)
        assertFalse(CatalogRules.archiveLicense("https://user@creativecommons.org/licenses/by/4.0/").importAudio)
        assertFalse(CatalogRules.archiveLicense("https://creativecommons.org/licenses/by/4.0/unrelated/").importAudio)
        assertTrue(CatalogRules.archiveLicense("http://www.creativecommons.org/publicdomain/zero/1.0/").importAudio)
    }
}
