package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*

@RunWith(AndroidJUnit4::class) class NativeInterchangeTest {
    private fun fixture(dir:File):File {
        val rate=44100;val frames=rate*7
        val b=ByteBuffer.allocate(44+frames*4).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36+frames*4).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(2).putInt(rate).putInt(rate*4).putShort(4).putShort(16)
            .put("data".toByteArray()).putInt(frames*4)
        repeat(frames){i->
            val t=i.toDouble()/rate;val phase=t%.5
            val note=.7*exp(-phase*19)*sin(2*PI*(220+55*(t*2).toInt().mod(4))*phase)
            val s=(note*32767).toInt().toShort();b.putShort(s).putShort(s)
        }
        return File(dir,"native-${UUID.randomUUID()}.wav").also{it.writeBytes(b.array())}
    }

    @Test fun hybridNeuralModelAndFourDifficulties()=runBlocking {
        val c=InstrumentationRegistry.getInstrumentation().targetContext
        val f=fixture(c.cacheDir)
        try{
            val t=Track(UUID.randomUUID().toString(),"Offline fixture","Test",uri=Uri.fromFile(f).toString(),durationMs=7000)
            val p=PhononEngine.analyze(c,t){}
            assertTrue("Real model must load, not silently use DSP",p.hybrid)
            assertEquals(7.0,p.duration,.03)
            for(d in Difficulty.entries) {
                val n=p.chart(d);assertTrue("Empty chart for "+d,n.isNotEmpty())
                assertEquals(null,StudioMap(d,n).issue(p.duration))
            }
        }finally{f.delete()}
        Unit
    }

    @Test fun androidPcmProducesAnAdaptiveChartAndAReplayableScoringTrace()=runBlocking {
        val c=InstrumentationRegistry.getInstrumentation().targetContext
        val f=fixture(c.cacheDir)
        try{
            val uri=Uri.fromFile(f)
            val a=AdaptiveAudio.analyze(c,uri){}
            assertEquals(7.0,a.duration,.03)
            assertTrue(a.loudness.any{it>0f})
            val chart=AdaptiveChart.generate(a.attacks,a.duration,Difficulty.EASY)
            assertTrue("Real decoded sample must produce at least four onsets",chart.size>=4)
            assertEquals(chart,AdaptiveChart.generate(a.attacks,a.duration,Difficulty.EASY))
            assertTrue(chart.all{tile->a.attacks.any{it.time==tile.time}})
            val first=chart.first()
            val run=GameRun(chart,a.duration)
            val y=if(first.hold>0) first.bottom(first.time)-.01 else .72
            run.step(first.time,0.0)
            val x=first.x(first.fraction(run.clock,y))
            run.down(1,x,y,0.0)
            if(first.hold>0) {
                val end=min(a.duration,first.time+(y-first.top(first.time))/first.speed)
                run.step(end,end-first.time)
            }
            assertEquals(1,run.perfect)
            assertEquals(1,run.timingCount)
            assertEquals(0,run.misses)
            assertFalse(run.failed)
        }finally{f.delete()}
        Unit
    }

    @Test fun signedDocumentRoundTripUsesDeviceKeyAndVerifiesAudio()=runBlocking {
        val c=InstrumentationRegistry.getInstrumentation().targetContext;val f=fixture(c.cacheDir)
        val out=File.createTempFile("device-key-",".vion",c.cacheDir)
        try{
            val t=Track("fixture","Studio test","Android",uri=Uri.fromFile(f).toString(),durationMs=7000)
            val d=Difficulty.NORMAL;val m=StudioMap(d,listOf(Tile(0,.5,1,0.0,d.speed),Tile(1,1.5,2,.75,d.speed)))
            VionDocuments.export(c,t,listOf(m),"[00:00.50]Line",Uri.fromFile(out))
            val p=VionDocuments.inspect(c,Uri.fromFile(out))
            try{
                assertEquals(64,p.signer?.length);assertEquals("Studio test",p.header.getString("title"))
                assertEquals(2,p.maps.single().notes.size);assertEquals(f.length(),p.audio.length())
                assertEquals("[00:00.50]Line",p.header.getString("lyrics"))
            }finally{p.clean()}
        }finally{f.delete();out.delete()}
        Unit
    }
}
