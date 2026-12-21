package dev.magictiles.android.sources.online

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** All requests go to a loopback socket. Incomplete responses leave it open to block the actual client. */
class CatalogCancellationTest {
    private class Delayed(response:MockResponse):AutoCloseable {
        private val server=MockWebServer()
        val bodyStarted=CountDownLatch(1)
        val root:HttpUrl
        private val transport:CatalogTransport
        init {
            server.enqueue(response)
            server.start(InetAddress.getByName("127.0.0.1"),0)
            root=server.url("/")
            val client=OkHttpClient.Builder().readTimeout(20,TimeUnit.SECONDS).eventListener(object:EventListener(){
                override fun responseBodyStart(call:Call){bodyStarted.countDown()}
            }).build()
            transport=CatalogTransport(client){it.host==root.host&&it.port==root.port}
        }
        suspend fun requestStarted()=withContext(Dispatchers.IO){server.takeRequest(5,TimeUnit.SECONDS)!=null}
        suspend fun readingBody()=withContext(Dispatchers.IO){bodyStarted.await(5,TimeUnit.SECONDS)}
        suspend fun json()=transport.json(root,{true})
        suspend fun audio(out:File)=transport.download(root,out,16_384,{true}){}
        suspend fun range()=transport.initialRange(root,8,{true})
        override fun close(){server.shutdown()}
    }

    private fun incomplete(type:String,status:Int,declared:Int,bytes:Int)=MockResponse()
        .setResponseCode(status)
        .setHeader("Content-Type",type)
        .setBody(Buffer().write(ByteArray(bytes)))
        .setHeader("Content-Length",declared)
        .setSocketPolicy(SocketPolicy.KEEP_OPEN)

    @Test fun cancelSearchWhileProviderStallsBeforeSendingHeaders()=runBlocking {
        Delayed(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE)).use { server->
            val fetch=async {server.json()}
            try {
                assertTrue(server.requestStarted())
                withTimeout(1_500){fetch.cancelAndJoin()}
                assertTrue(fetch.isCancelled)
            }finally{fetch.cancel()}
        }
    }

    @Test fun cancelDownloadWhileResponseBodyIsStalled()=runBlocking {
        val temp=File.createTempFile("catalog-delay-",".wav")
        try {
            Delayed(incomplete("audio/wav",200,16_384,1_024)).use{server->
                val download=async{server.audio(temp)}
                try{
                    assertTrue(server.readingBody())
                    withTimeout(1_500){download.cancelAndJoin()}
                    assertTrue(download.isCancelled)
                    assertTrue(temp.length()<16_384)
                }finally{download.cancel()}
            }
        }finally{temp.delete()}
    }

    @Test fun cancelInitialPlaybackWhileFirstChunkIsStalled()=runBlocking {
        Delayed(incomplete("audio/mpeg",206,8,1).setHeader("Content-Range","bytes 0-7/16")).use{server->
            val opening=async{server.range()}
            try{
                assertTrue(server.readingBody())
                withTimeout(1_500){opening.cancelAndJoin()}
                assertTrue(opening.isCancelled)
            }finally{opening.cancel()}
        }
    }

    @Test fun paginationSkipsFilteredPagesAndStopsNonAdvancingOrRepeatedResults() {
        val key:(String)->String={it}
        val old=listOf("original")
        assertEquals(SearchPage(old,3),CatalogPaging.merge(old,SearchPage(emptyList(),3),2,key))
        assertEquals(SearchPage(old,null),CatalogPaging.merge(old,SearchPage(old,3),2,key))
        assertEquals(SearchPage(old+listOf("new"),null),CatalogPaging.merge(old,SearchPage(listOf("new"),2),2,key))
        assertEquals(SearchPage(old+listOf("new"),3),CatalogPaging.merge(old,SearchPage(listOf("original","new"),3),2,key))
    }
}
