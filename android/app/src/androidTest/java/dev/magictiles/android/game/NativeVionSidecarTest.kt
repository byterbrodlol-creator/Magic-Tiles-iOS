package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

@RunWith(AndroidJUnit4::class) class NativeVionSidecarTest {
    @Test fun iosSchemaRoundTripAndDraftClear()=runBlocking{
        val c=InstrumentationRegistry.getInstrumentation().targetContext
        val inFile=File.createTempFile("legacy-vion-in-",".json",c.cacheDir)
        val outFile=File.createTempFile("legacy-vion-out-",".json",c.cacheDir)
        val sampleCount=44100*4
        val pcm=ByteBuffer.allocate(44+sampleCount*2).order(ByteOrder.LITTLE_ENDIAN)
        pcm.put("RIFF".toByteArray()).putInt(36+sampleCount*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(44100).putInt(88200).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(sampleCount*2)
        repeat(sampleCount){i->pcm.putShort((i%32*8).toShort())}
        val fp=VionEnvelope.hex(MessageDigest.getInstance("SHA-256").digest(pcm.array()))
        val track=Track(fp,"Synthetic sidecar","Fixture",uri=Uri.fromFile(inFile).toString(),durationMs=4000)
        val normal=Difficulty.NORMAL
        val fixture="""
            {"version":1,"fingerprint":"$fp","mode":"Normal","duration":4.0,
             "tempo":[{"time":0,"bpm":120}],
             "notes":[{"id":7,"time":0.5,"lane":0,"hold":0.6,"chord":false,"slide":1,"scrollSpeed":0.55,"bends":[],"height":0.225},
                      {"id":9,"time":2.0,"lane":3,"hold":0.0,"chord":false,"slide":0,"scrollSpeed":0.55,"bends":[],"height":0.225}]}
        """.trimIndent()
        try {
            inFile.writeText(fixture)
            val read=VionDocuments.readSidecar(c,track,normal,Uri.fromFile(inFile))
            assertTrue(read.imported)
            assertEquals(listOf(0.0,1.0),read.notes.first().bends)
            assertEquals(listOf(Tempo(0.0,120.0)),read.tempo)
            VionDocuments.writeSidecar(c,track,read,Uri.fromFile(outFile))
            val round=VionDocuments.readSidecar(c,track,normal,Uri.fromFile(outFile))
            assertTrue(VionEdits.matches(read.notes,round.notes))
            assertTrue(round.imported)
            assertTrue(runCatching{VionDocuments.readSidecar(c,track,Difficulty.HARD,Uri.fromFile(inFile))}.isFailure)
            assertTrue(runCatching{VionDocuments.readSidecar(c,track.copy(id="a".repeat(64)),normal,Uri.fromFile(inFile))}.isFailure)
            inFile.writeText(fixture+" false")
            assertTrue(runCatching{VionDocuments.readSidecar(c,track,normal,Uri.fromFile(inFile))}.isFailure)
            VionDocuments.save(c,track,read,"Kept lyrics",false)
            VionDocuments.save(c,track,read,"Abandoned lyrics edit",true)
            VionDocuments.clear(c,track,normal,true)
            VionDocuments.save(c,track,read,"Stale writer",true){false}
            assertNull(VionDocuments.load(c,track,normal,true))
            assertEquals("Kept lyrics",VionDocuments.load(c,track,normal,false)?.second)
        }finally{
            VionDocuments.clear(c,track,normal,true);VionDocuments.clear(c,track,normal,false)
            inFile.delete();outFile.delete()
        }
        Unit
    }
}
