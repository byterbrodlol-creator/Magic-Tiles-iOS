package dev.magictiles.android.player

import android.content.ContentValues
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.sources.CloudStore
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class OfflinePinDeviceTest {
    @Test fun realIndexedPinDecodesWaveformWithoutAnyProvider()=runBlocking {
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        val slot="test-slot-"+UUID.randomUUID();val id="cloud-"+UUID.randomUUID()
        val revision="known-v1";val rate=8000;val samples=16000
        val wav=ByteBuffer.allocate(44+samples*2).order(ByteOrder.LITTLE_ENDIAN).apply{
            put("RIFF".toByteArray()).putInt(36+samples*2).put("WAVEfmt ".toByteArray()).putInt(16)
                .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
                .put("data".toByteArray()).putInt(samples*2)
            repeat(samples){i->putShort((sin(i*2*PI*440/rate)*1200).toInt().toShort())}
        }.array()
        val dir=File(ctx.noBackupFilesDir,"cloud-pins").apply{mkdirs()}
        val pin=File(dir,UUID.nameUUIDFromBytes("$id|$revision|${wav.size}".toByteArray(Charsets.UTF_8)).toString())
        val db=CloudStore.get(ctx).writableDatabase
        try{
            // The provider configuration is intentionally nonexistent; only an actual file can succeed.
            db.insertOrThrow("slots",null,ContentValues().apply{
                put("id",slot);put("name","Offline pin test");put("kind","Fixtures");put("endpoint","");put("region","")
            })
            db.insertOrThrow("audio",null,ContentValues().apply{
                put("id",id);put("slot",slot);put("locator","fake-key");put("name","Tone.wav")
                put("size",wav.size);put("revision",revision);put("scan","test")
            })
            val uri=requireNotNull(CloudStore.get(ctx).byId(id)).uri
            assertNull(LocalAnalysisInput.resolve(ctx,uri,id))
            pin.writeBytes(wav)
            val local=requireNotNull(LocalAnalysisInput.resolve(ctx,uri,id))
            assertEquals("file",local.scheme);assertEquals(pin.canonicalPath,local.path)
            val peaks=requireNotNull(LocalWaveform.load(ctx,local.toString()))
            assertTrue(peaks.any{it>.2f})
            pin.writeBytes(wav.copyOf(wav.size-7))
            assertNull(LocalAnalysisInput.resolve(ctx,uri,id))
            pin.writeBytes(wav)
            db.update("audio",ContentValues().apply{put("revision","other-version")},"id=?",arrayOf(id))
            assertNull(LocalAnalysisInput.resolve(ctx,uri,id))
        }finally{
            db.delete("audio","id=?",arrayOf(id));db.delete("slots","id=?",arrayOf(slot));pin.delete()
        }
        Unit
    }
}
