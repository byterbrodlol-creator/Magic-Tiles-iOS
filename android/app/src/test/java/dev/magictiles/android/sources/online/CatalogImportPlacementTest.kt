package dev.magictiles.android.sources.online

import dev.magictiles.android.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class CatalogImportPlacementTest {
    private val allowed=CatalogTrack(PublicCatalog.ARCHIVE,"private-fixture","Test recording","Artist","Album",122.0,
        CatalogRights(true,true,"https://creative.example/license".toHttpUrl()),"https://fixture.invalid/release".toHttpUrl(),"recording.mp3")
    private val saved=Track("fixture","Test recording","Artist",uri="file:///not-opened-by-test/recording.mp3")

    @Test fun destinationsApplyOnlyAfterSuccessfulImport()=runBlocking{
        val log=mutableListOf<String>()
        val importer:suspend(CatalogTrack)->Track={assertEquals(allowed,it);log+="save";saved}
        val queue:(Track,Boolean)->Unit={track,next->assertSame(saved,track);log+=if(next)"next"else"queue"}
        for(placement in CatalogImportPlacement.entries) {
            log.clear()
            assertSame(saved,CatalogImportRequest(allowed,placement).complete(importer,queue))
            when(placement){
                CatalogImportPlacement.Library->assertEquals(listOf("save"),log)
                CatalogImportPlacement.Queue->assertEquals(listOf("save","queue"),log)
                CatalogImportPlacement.Next->assertEquals(listOf("save","next"),log)
            }
        }
    }

    @Test fun protectedRecordingNeverCallsImportOrQueue()=runBlocking{
        try{
            CatalogImportRequest(allowed.copy(rights=CatalogRights(true,false)),CatalogImportPlacement.Next)
                .complete({fail("Cannot call import for streaming-only media");saved},{_,_->fail("Cannot enqueue")})
            fail("Expected import denial")
        }catch(e:CatalogFailure){assertTrue(e.message!!.contains("permission"))}
    }

    @Test fun retryKeepsExactRecordingAndPlacementWithoutQueueOnCancellation()=runBlocking{
        val confirmed=CatalogImportRequest(allowed,CatalogImportPlacement.Next)
        try{
            confirmed.complete({throw CancellationException("viewer cancelled")},{_,_->fail("Cancelled import enqueued")})
            fail("Expected cancellation")
        }catch(e:CancellationException){assertEquals("viewer cancelled",e.message)}
        var queued=false
        confirmed.complete({assertSame(allowed,it);saved},{item,next->assertSame(saved,item);queued=next})
        assertTrue(queued)
    }

    @Test fun unavailableQueueDoesNotCauseUnrequestedLibraryImport()=runBlocking {
        try{
            CatalogImportRequest(allowed,CatalogImportPlacement.Queue).complete({fail("Unexpected save");saved},null)
            fail("Expected disabled destination")
        }catch(e:CatalogFailure){assertTrue(e.message!!.contains("Queue"))}
    }
}
