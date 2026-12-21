package dev.magictiles.android.wave

import org.junit.Assert.*
import org.junit.Test

class WaveSaveLedgerTest {
    private val app=WaveSaveAuthority("fictional-owner","1234","verified_test_bot")
    private val track=WaveSaveKey("wave-temp:telegram:29:120","file:///synthetic/clip.wav")
    @Test fun noSaveForUnknownUriOrChangedAppTelegramAndBotIdentities(){
        val ledger=WaveSaveLedger<String>()
        val session=Any()
        assertNull(ledger.begin(track,app))
        ledger.offer(session,app,track,"verified sample")
        assertNull(ledger.begin(track.copy(uri="file:///synthetic/substitute.wav"),app))
        assertNull(ledger.begin(track,app.copy(appOwner="another-owner")))
        assertNull(ledger.begin(track,app.copy(telegramOwner="4321")))
        assertNull(ledger.begin(track,app.copy(bot="different_bot")))
        val claim=ledger.begin(track,app)!!
        assertTrue(ledger.valid(claim))
        assertEquals("verified sample",claim.value)
    }
    @Test fun racingButtonsUseOneGrantThenOperateOnActualSavedId(){
        val ledger=WaveSaveLedger<String>()
        val session=Any()
        ledger.offer(session,app,track,"verified sample")
        val first=ledger.begin(track,app)!!
        assertNull(first.savedId)
        assertEquals(WaveSaveState(null,true),ledger.state(track,app))
        assertNull(ledger.begin(track,app))
        ledger.finish(first,"owned-db-id")
        assertEquals(WaveSaveState("owned-db-id",false),ledger.state(track,app))
        val next=ledger.begin(track,app)!!
        assertEquals("owned-db-id",next.savedId)
        assertFalse(ledger.valid(first))
        ledger.finish(first,"stale-alias")
        assertTrue(ledger.valid(next))
        ledger.finish(next)
        assertEquals(WaveSaveState("owned-db-id",false),ledger.state(track,app))
    }
    @Test fun closingOrReopeningTheSamePanelInvalidatesInFlightAndNeverTransfersAliases(){
        val ledger=WaveSaveLedger<String>()
        val previous=Any();val next=Any()
        ledger.offer(previous,app,track,"old proof")
        val outstanding=ledger.begin(track,app)!!
        ledger.forget(previous)
        assertFalse(ledger.valid(outstanding));assertNull(ledger.state(track,app))
        ledger.offer(next,app,track,"new proof")
        ledger.finish(outstanding,"must-not-be-bound")
        assertEquals(WaveSaveState(null,false),ledger.state(track,app))
        ledger.retain(next,emptySet())
        assertNull(ledger.begin(track,app))
    }
}
