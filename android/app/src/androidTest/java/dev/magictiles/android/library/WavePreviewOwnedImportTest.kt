package dev.magictiles.android.library

import android.net.Uri
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Generated PCM only. Exercises the private copy and rollback without TDLib, accounts or providers. */
@RunWith(AndroidJUnit4::class)
class WavePreviewOwnedImportTest {
    @Test fun approvedWaveCopyKeepsAliasAndExistingRightsAndRevocationRollsBack(){runBlocking{
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val store=LibraryStore.get(context)
        val clip=File.createTempFile("wave-heart-fixture-",".wav",context.cacheDir)
        val ids=mutableListOf<String>()
        fun wav(changed:Boolean){
            val rate=8000;val n=rate*32
            val b=ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN)
            b.put("RIFF".toByteArray()).putInt(36+n*2).put("WAVEfmt ".toByteArray()).putInt(16)
                .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
                .put("data".toByteArray()).putInt(n*2).putLong(SystemClock.elapsedRealtime()).putShort(if(changed)130 else 903)
            clip.writeBytes(b.array())
        }
        try{
            wav(false)
            val fileUri=Uri.fromFile(clip)
            val first=store.importWavePreview(fileUri,"Generated Wave preview.wav","Wave fixture","Fixture artist",32_000L,true){true}
            ids+=first.id
            assertNotEquals(fileUri.toString(),first.uri)
            assertEquals("Telegram",store.origin(first.id)?.origin)
            assertTrue(first.id in store.observeFavorites().first())
            store.setOrigin(first.id,"Archive","Synthetic attribution")
            assertTrue(store.toggleWaveFavorite(first.id){true})
            assertFalse(first.id in store.observeFavorites().first())
            val repeat=store.importWavePreview(fileUri,"Duplicate.wav","Ignore duplicate edit","Ignored",32_000L,true){true}
            assertEquals(first.id,repeat.id)
            assertEquals("Wave fixture",repeat.title)
            assertEquals(LibraryOrigin("Archive","Synthetic attribution"),store.origin(first.id))
            assertTrue(first.id in store.observeFavorites().first())
            val previous=store.observeTracks().first().map{it.id}.toSet()
            wav(true)
            val checks=AtomicInteger()
            val attempt=runCatching{store.importWavePreview(fileUri,"Revoked fixture.wav","Revoked fixture","Fixture artist",32_000L,true){
                // Revoke after staged audio was decoded, copied, and ready to be published in the transaction.
                checks.incrementAndGet()<3
            }}
            assertTrue(attempt.isFailure)
            assertEquals(previous,store.observeTracks().first().map{it.id}.toSet())
            assertTrue(clip.isFile)
        }finally{ids.forEach{store.deleteTrack(it)};clip.delete()}
        Unit
    }}
}
