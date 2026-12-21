package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*

/** One HTDemucs window of stereo percussion, bass and two spatially distinct pitched parts. */
internal object ExtendedPhononFixture {
    const val milliseconds=7600L
    fun write(file:File){
        val rate=44100;val frames=(rate*milliseconds/1000).toInt()
        val left=DoubleArray(frames);val right=DoubleArray(frames)
        fun add(start:Double,length:Double,pan:Double,signal:(Double,Int)->Double){
            val offset=(start*rate).roundToInt()
            for(j in 0 until min((length*rate).toInt(),frames-offset)){
                val n=signal(j.toDouble()/rate,j)
                left[offset+j]+=n*(1-pan);right[offset+j]+=n*(1+pan)
            }
        }
        repeat(15){i->
            val at=.20+i*.48
            add(at,.23,-.15){s,j->
                val noise=(((j*1664525+j*j*10139+1013904223) ushr 16) and 65535)/32768.0-1.0
                .33*exp(-24*s)*(sin(2*PI*(65*s+1.5*(1-exp(-40*s))))+noise*(if(i%2==0).18 else .8))
            }
            if(i%4!=3)add(at+.065,.33,.15){s,_->
                val hz=listOf(73.42,82.41,98.00,65.41)[(i/2)%4]
                .18*min(1.0,s/.012)*min(1.0,(.33-s)/.06)*(sin(2*PI*hz*s)+.26*sin(4*PI*hz*s))
            }
        }
        repeat(13){i->
            val at=.32+i*.53
            val hz=listOf(293.66,349.23,440.0,369.99,329.63,523.25)[i%6]
            add(at,.47,if(i%2==0)-.46 else .32){s,_->
                val f=2*PI*hz*s+.19*sin(2*PI*5.7*s)
                .16*min(1.0,s/.042)*min(1.0,(.47-s)/.09)*(sin(f)+.38*sin(2*f)+.19*sin(3*f)+.10*sin(4*f))
            }
        }
        val wav=ByteBuffer.allocate(44+frames*4).order(ByteOrder.LITTLE_ENDIAN)
        wav.put("RIFF".toByteArray()).putInt(36+frames*4).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(2).putInt(rate).putInt(rate*4).putShort(4).putShort(16)
            .put("data".toByteArray()).putInt(frames*4)
        repeat(frames){i->
            wav.putShort((left[i].coerceIn(-.98,.98)*32767).toInt().toShort())
            wav.putShort((right[i].coerceIn(-.98,.98)*32767).toInt().toShort())
        }
        file.writeBytes(wav.array())
    }
    @JvmStatic fun main(args:Array<String>){require(args.size==1);write(File(args.single()))}
}

@RunWith(AndroidJUnit4::class) class ExtendedPhononTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private fun scratch()=context.cacheDir.listFiles().orEmpty().filter{
        it.name.startsWith("stems-") || it.name.startsWith("demucs-model-") && it.name.endsWith(".part")
    }.mapTo(hashSetOf()){it.name}
    private fun withSuitableDevice():StemReadiness {
        val readiness=DemucsStems.readiness(context)
        assumeTrue("Extended Phonon 3 unsupported on this run: ${readiness.reason}",readiness==StemReadiness.READY)
        return readiness
    }
    private fun fixture(f:File)=Track(UUID.randomUUID().toString(),"Generated stereo","Acceptance fixture",
        uri=Uri.fromFile(f).toString(),durationMs=ExtendedPhononFixture.milliseconds)

    @Test fun gateAgreesWithInstalledAssetAndUnsupportedModePreservesOriginal()=runBlocking{
        val state=DemucsStems.readiness(context)
        val bundled=context.assets.list("phonon")?.contains("htdemucs.onnx")==true
        if(!bundled){assertEquals(StemReadiness.MODEL_MISSING,state);assertFalse(DemucsStems.available(context))}
        val mix=PhononResult(4.0,120.0,true,List(4){LongArray(0)},ByteArray(0),FloatArray(0))
        var reason:StemReadiness?=null
        val fallback=PhononThreePolicy.solo(mix,if(bundled)StemReadiness.ABI else state,{reason=it}){
            error("Unsupported device/standard package must not enter inference")
        }
        assertNotNull(reason);assertSame(mix,fallback);assertFalse(fallback.neuralSeparation)
    }

    @Test fun extendedModelSplitsGeneratedStereoAndBuildsDistinctPlayableRoles()=runBlocking{
        val ready=withSuitableDevice()
        val f=File.createTempFile("htdemucs-fixture-",".wav",context.cacheDir)
        val before=scratch()
        try {
            ExtendedPhononFixture.write(f)
            val track=fixture(f)
            val started=ArrayList<Float>()
            val mix=PhononEngine.analyze(context,track){}
            assertTrue(mix.hybrid);assertFalse(mix.neuralSeparation)
            val stems=DemucsStems.analyze(context,track){started+=it}
            assertEquals(7.6,stems.duration,.06)
            assertEquals(listOf("drums","bass","other","vocals"),stems.parts.map{it.name})
            assertTrue(stems.parts.all{p->p.rms.isFinite()&&p.peak.isFinite()&&p.peak>=p.rms&&
                p.envelope.size==16&&p.envelope.all{it.isFinite()&&it>=0f}})
            val audible=stems.parts.filter{it.rms>1e-4}
            assertTrue("At least two real separated signals must carry energy",audible.size>=2)
            val shapes=audible.map{p->p.envelope.map{it/(p.envelope.sum().coerceAtLeast(.0001f))}}
            assertTrue("Scaled copies of the mix would have the same normalized energy envelope",
                shapes.indices.any{i->shapes.indices.any{j->i!=j && shapes[i].zip(shapes[j]).sumOf{(a,b)->abs(a-b).toDouble()}>.10}})
            assertTrue(stems.vocals.isNotEmpty()&&stems.vocals.all{it.isFinite()&&it>=0})
            val difficulty=Difficulty.NORMAL
            val charts=stems.active.associateWith{stems.chart(setOf(it),difficulty)}.filterValues{it.isNotEmpty()}
            assertTrue("Two independently playable stem charts required, found: ${charts.keys}",charts.size>=2)
            val assigned=EnsemblePlanner.assign(charts,listOf("alpha","beta")){stems.chart(it,difficulty)}
            assertEquals(setOf("alpha","beta"),assigned.mapTo(hashSetOf()){it.role.player})
            assertTrue(assigned.flatMap{it.role.stems}.toSet()==charts.keys)
            assertTrue(assigned[0].role.stems.intersect(assigned[1].role.stems.toSet()).isEmpty())
            assigned.forEach{assertNull(StudioMap(difficulty,it.notes).issue(stems.duration))}
            assertNotEquals(assigned[0].notes.map{it.time},assigned[1].notes.map{it.time})
            assertEquals(0f,started.first(),0f);assertEquals(1f,started.last(),0f)
            assertTrue(started.zipWithNext().all{(a,b)->a<=b})
            val rendered=PhononThreePolicy.solo(mix,ready,{fail("Synthetic stereo unexpectedly fell back: $it")}){
                stems.fuse(mix)
            }
            assertTrue(rendered.neuralSeparation)
            assertEquals(mix.gameAnalysis().attacks.map{it.time}.sorted(),rendered.gameAnalysis().attacks.map{it.time}.sorted())
            for(d in Difficulty.entries)assertNull("Fused chart ${d.title}",StudioMap(d,rendered.chart(d)).issue(rendered.duration))
        }finally{f.delete();assertEquals("No leaked stem/partial model scratch output",before,scratch())}
    }

    @Test fun cancelledAfterScratchAllocationLeavesNoPartialStems()=runBlocking{
        withSuitableDevice()
        val f=File.createTempFile("phonon-cancel-",".wav",context.cacheDir)
        val before=scratch()
        try {
            // Callback is called after all four scratch streams opened, before starting inference.
            ExtendedPhononFixture.write(f)
            val stopped=runCatching{DemucsStems.analyze(context,fixture(f)){
                if(it==0f)throw CancellationException("Synthetic cancellation after allocation")
            }}.exceptionOrNull()
            assertTrue(stopped is CancellationException)
            assertEquals(before,scratch())
        }finally{f.delete()}
    }
}
