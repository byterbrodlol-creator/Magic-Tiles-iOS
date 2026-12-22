package dev.magictiles.android.sources

import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class TelegramBatchTest {
    private val a=TgAudio(10L,100,"First","Fixture","a",1024,"one.mp3",60,55)
    private val b=TgAudio(11L,101,"Second","Fixture","b",0,"two.mp3",75,55)
    private val c=TgAudio(12L,102,"Third","Fixture","c",512,"three.mp3",45,55)
    private val state=TgState("Ready",audios=listOf(a,b,c),connectedBot="FixtureBot",
        collection="https://open.spotify.com/album/0123456789012345678901",card=TgCard("Fixture collection","Fixture",5,"album",8))
    private fun track(a:TgAudio)=Track("${a.message}",a.title,a.artist,uri="file:///not-read/${a.filename}")
    private fun plan()=TelegramBatchPlan.create(state,"owner",listOf(a,b,c),false)!!
    private suspend fun TelegramBatch.done()=withTimeout(2000){state.first{!it.running}}

    @Test fun failedRowCanBeExplicitlyRetriedWithoutResavingOrReorderingCompletedRows()=runBlocking{
        val calls=mutableListOf<Long>()
        val commits=mutableListOf<List<String>>()
        var available=false
        val runner=TelegramBatch(plan(),this,{true},download={
            calls+=it.message
            if(it==b&&!available)throw IOException("synthetic transfer failure")
            track(it)
        },persist={commits+=it})
        assertTrue(runner.start())
        val partial=runner.done()
        assertEquals(TelegramBatchPhase.Partial,partial.phase)
        assertEquals(listOf(TelegramBatchRowState.Saved,TelegramBatchRowState.Failed,TelegramBatchRowState.Saved),partial.rows.map{it.phase})
        assertEquals(.4f,partial.fraction(null),0f)
        available=true
        assertTrue(runner.start(b.message))
        val retried=runner.done()
        assertEquals(listOf(10L,11L,12L,11L),calls)
        assertEquals(listOf("10","11","12"),commits.last())
        assertEquals(.6f,retried.fraction(null),0f)
        assertFalse(runner.start(a.message))
    }

    @Test fun cancelStopsOwnedTransferAndNextFileUntilAnExplicitRetry()=runBlocking {
        val blocked=CompletableDeferred<Unit>()
        var first=true
        val calls=mutableListOf<Long>()
        val commits=mutableListOf<List<String>>()
        val runner=TelegramBatch(plan(),this,{true},download={
            calls+=it.message
            if(it==b&&first){first=false;blocked.complete(Unit);awaitCancellation()}
            track(it)
        },persist={commits+=it})
        assertTrue(runner.start())
        blocked.await()
        runner.cancel()
        val stopped=runner.done()
        assertEquals(TelegramBatchPhase.Cancelled,stopped.phase)
        assertEquals(listOf(10L,11L),calls)
        assertEquals(listOf("10"),commits.last())
        assertTrue(runner.start())
        assertEquals(3,runner.done().saved)
        assertEquals(listOf(10L,11L,11L,12L),calls)
    }

    @Test fun cancellationBeforeFirstDispatchDoesNotLeaveABusyTransfer()=runBlocking {
        val runner=TelegramBatch(plan(),this,{true},download={fail("A cancelled transfer never starts");track(it)},persist={})
        assertTrue(runner.start())
        runner.cancel()
        assertEquals(TelegramBatchPhase.Cancelled,runner.done().phase)
        assertEquals(3,runner.state.value.failed)
    }

    @Test fun changedAccountBotChatCardAndProtectedGateInvalidateAnOldConfirmation() {
        val origin=plan().origin
        assertTrue(origin.matches(state,"owner"))
        assertFalse(origin.matches(state,"another"))
        assertFalse(origin.matches(state.copy(connectedBot="OtherBot"),"owner"))
        assertFalse(origin.matches(state.copy(audios=listOf(a.copy(chatId=99))),"owner"))
        assertFalse(origin.matches(state.copy(card=state.card?.copy(message=9)),"owner"))
        assertFalse(origin.matches(state.copy(gate=TgGate("https://t.me/Fixture","Join",1)),"owner"))
        assertNull(TelegramBatchPlan.create(state,"owner",listOf(a.copy(key="mismatch")),false))
        assertEquals("spotify:album:0123456789012345678901",plan().collectionKey)
        assertNull(TelegramBatchPlan.create(state,"owner",listOf(a),true)?.collectionKey)
    }

    @Test fun changedScopeNeverPersistsLateAquiredRecordingOrRetriesIt()=runBlocking {
        var same=true
        var attempted=0
        val runner=TelegramBatch(plan(),this,{same},download={
            attempted++
            same=false
            track(it)
        },persist={fail("A replaced query must not add files to the old collection")})
        assertTrue(runner.start())
        assertEquals(TelegramBatchPhase.Cancelled,runner.done().phase)
        assertEquals(1,attempted)
        assertFalse(runner.start())
    }

    @Test fun failedPlaylistWriteUsesTheAlreadySavedLocalRecording()=runBlocking {
        val calls=mutableListOf<Long>()
        var first=true
        val runner=TelegramBatch(plan(),this,{true},download={calls+=it.message;track(it)},persist={
            if(it==listOf("10")&&first){first=false;throw IOException("simulated local database error")}
        })
        assertTrue(runner.start());assertEquals(1,runner.done().failed)
        assertTrue(runner.start(a.message));assertEquals(3,runner.done().saved)
        assertEquals(listOf(10L,11L,12L),calls)
    }
    @Test fun finalReceiptStaysPutDuringLibraryCommitButCannotCarryAcrossRetry(){
        val received=TelegramFileProgress.receive(null,1L,12L,102,.875f)
        val delayed=TelegramFileProgress.receive(received,1L,12L,102,null)
        assertSame(received,delayed)
        assertEquals(.9875f,TelegramFileProgress.albumFraction(9,10,delayed.value),0f)
        assertTrue(TelegramFileProgress.albumFraction(9,10,1f)<1f)
        assertEquals(1f,TelegramFileProgress.albumFraction(10,10,null),0f)
        assertNull(TelegramFileProgress.receive(delayed,2L,12L,102,null).value)
        assertNull(TelegramFileProgress.receive(delayed,1L,13L,103,null).value)
    }

}
