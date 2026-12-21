package dev.magictiles.android.sources

import org.junit.Assert.*
import org.junit.Test
import org.junit.Rule
import org.junit.rules.TemporaryFolder

class CloudRenewalTest {
    @get:Rule val folder=TemporaryFolder()

    @Test fun reconnectChecksExactProviderPrincipalAndRegisteredAppWithoutRestoringWrites(){
        val source=CloudSlot("slot-a","One","Dropbox","")
        fun accept(provider:String="Dropbox",old:String="opaque-a",new:String="opaque-a",client:String?="app-a",
                   expectedClient:String?="app-a",flow:OAuthIntent=OAuthIntent.RECONNECT_READ,write:Boolean=true)=
            CloudRenewal.confirm(source,provider,old,new,expectedClient,client,flow,write)
        assertFalse(accept())
        assertTrue(accept(flow=OAuthIntent.ALLOW_WRITE))
        assertTrue(runCatching{accept(new="opaque-b")}.isFailure)
        assertTrue(runCatching{accept(old="",new="")}.isFailure)
        assertTrue(runCatching{accept(client="app-b")}.isFailure)
        assertTrue(runCatching{accept(expectedClient=null)}.isFailure)
        assertTrue(runCatching{accept(provider="Yandex Disk")}.isFailure)
        assertTrue(runCatching{accept(flow=OAuthIntent.ALLOW_WRITE,write=false)}.isFailure)
        assertTrue(runCatching{accept(flow=OAuthIntent.NEW_SOURCE)}.isFailure)
        val drive=CloudSlot("slot-b","Two","Google Drive","opaque-b")
        assertFalse(CloudRenewal.confirm(drive,drive.kind,drive.endpoint,"opaque-b",null,null,OAuthIntent.RECONNECT_READ,true))
        assertTrue(runCatching{CloudRenewal.confirm(drive,drive.kind,drive.endpoint,"opaque-a",null,null,OAuthIntent.RECONNECT_READ,true)}.isFailure)
    }

    @Test fun warmedBlocksAreOfflineAndIsolatedAcrossSlotsAndRevisions(){
        val cache=CloudBlockDisk(folder.newFolder("blocks")){32L shl 20}
        fun read(id:String,rev:String="same-revision",stream:Boolean=false,fetch:()->ByteArray)=
            cache.block(id,rev,4,0,stream,fetch)
        assertArrayEquals(byteArrayOf(1,2,3,4),read("account-a-track"){byteArrayOf(1,2,3,4)})
        assertArrayEquals(byteArrayOf(9,8,7,6),read("account-b-track"){byteArrayOf(9,8,7,6)})
        assertArrayEquals(byteArrayOf(1,2,3,4),read("account-a-track"){error("Do not authenticate on a cache hit")})
        assertArrayEquals(byteArrayOf(9,8,7,6),read("account-b-track"){error("Do not authenticate on a cache hit")})
        assertTrue(runCatching{read("account-a-track","fresh-revision"){error("Reconnect this account")}}.isFailure)
        assertTrue(runCatching{read("account-b-track",stream=true){error("The user chose cloud-only")}}.isFailure)
        assertEquals(8L,cache.used())
        cache.clear()
        assertTrue(runCatching{read("account-a-track"){error("Reconnect this account")}}.isFailure)
    }

    @Test fun strictBlocksRetryContiguousShortReadsAndNeverCacheSparseData(){
        val seen=ArrayList<Pair<Long,Int>>()
        val bytes=fillCloudBlock(160L,6){offset,count->seen+=offset to count
            ByteArray(minOf(2,count)){(offset-160+it).toByte()}
        }
        assertEquals(listOf(160L to 6,162L to 4,164L to 2),seen)
        assertArrayEquals(byteArrayOf(0,1,2,3,4,5),bytes)
        assertTrue(runCatching{fillCloudBlock(0L,8){_,_->ByteArray(0)}}.isFailure)
        assertTrue(runCatching{fillCloudBlock(0L,18){_,_->ByteArray(1)}}.isFailure)
        val cache=CloudBlockDisk(folder.newFolder("partial")){16L shl 20}
        assertTrue(runCatching{cache.block("a","r",8,0,false){ByteArray(7)}}.isFailure)
        assertTrue(runCatching{cache.block("a","r",8,1,false){error("Should not fetch an unaligned read")}}.isFailure)
        assertEquals(0L,cache.used())
    }
}
