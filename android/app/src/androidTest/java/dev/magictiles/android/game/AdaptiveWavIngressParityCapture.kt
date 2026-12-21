package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

private fun hex(bytes:ByteArray):String=bytes.joinToString(""){"%02x".format(it)}

/** Actual installed MediaCodec and app Adaptive analyzer, with no alternate Wave decoder in the device test. */
@RunWith(AndroidJUnit4::class) class AdaptiveWavIngressParityCapture {
    private class PcmDigest {
        private val states=MessageDigest.getInstance("SHA-256")
        var count=0L;private set
        fun frame(v:Float){
            val bits=v.toRawBits()
            for(shift in 0..24 step 8)states.update((bits ushr shift).toByte())
            count++
        }
        fun finish()=hex(states.digest())
    }
    private fun digest(file:File):String{
        val d=MessageDigest.getInstance("SHA-256")
        file.inputStream().use{stream->
            val b=ByteArray(65536)
            do { val size=stream.read(b);if(size>0)d.update(b,0,size) } while (size>=0)
        }
        return hex(d.digest())
    }
    @Test fun captureActualDecodedAudioAndAdaptiveRules()=runBlocking {
        val args=InstrumentationRegistry.getArguments()
        assumeTrue("Opt-in synthetic WAV fixture is required",args.getString("magic.adaptiveWav") == "1")
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(ctx.filesDir,"NativeChartFixtures")
        val inputs=JSONObject(File(dir,"inputs.json").readText())
        val baseline="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
        require(inputs.getString("baseline")==baseline)
        val inCases=inputs.getJSONArray("cases")
        require(inCases.length()==6)
        val cases=JSONArray();val pcm=JSONArray()
        val out=File(dir,"output").apply{mkdirs()}
        for(i in 0 until inCases.length()){
            val row=inCases.getJSONObject(i);val name=row.getString("name")
            require(name.matches(Regex("[a-z0-9_]+")))
            val file=File(dir,"$name.wav");val sha=digest(file)
            require(row.getString("sha256")==sha)
            val source=PcmDigest();val grouped=PcmDigest()
            var actualRate=0;var actualChannels=0;var actualAnalysisRate=0.0
            val analysis=AdaptiveAudio.traceIngressForParity(ctx,Uri.fromFile(file),onInput={r,c,v->
                if(source.count==0L){actualRate=r;actualChannels=c}
                check(actualRate==r&&actualChannels==c);source.frame(v)
            },onAnalysis={r,v->
                if(grouped.count==0L)actualAnalysisRate=r
                check(actualAnalysisRate==r);grouped.frame(v)
            })
            check(source.count>0&&grouped.count>0)
            pcm.put(JSONObject().put("fixture",name).put("audioSha256",sha)
                .put("inputRate",actualRate).put("inputChannels",actualChannels).put("sourceFrames",source.count)
                .put("sourceMonoF32Sha256",source.finish()).put("analysisRate",actualAnalysisRate)
                .put("analysisFrames",grouped.count).put("analysisF32Sha256",grouped.finish()))
            for(d in Difficulty.entries){
                val notes=JSONArray()
                for(n in AdaptiveChart.generate(analysis.attacks,analysis.duration,d)){
                    notes.put(JSONObject().put("id",n.id).put("lane",n.lane).put("time",n.time).put("hold",n.hold)
                        .put("chord",n.chord).put("slide",0).put("bends",JSONArray(n.bends))
                        .put("scrollSpeed",n.speed).put("height",.225))
                }
                cases.put(JSONObject().put("fixture",name).put("ingress","wav-file").put("audioSha256",sha)
                    .put("engine","Adaptive").put("difficulty",d.title).put("actualBackend","Android MediaCodec + Adaptive")
                    .put("revision","android-adaptive-f32-grouped-wav-probe-v1").put("seed",JSONObject.NULL).put("notes",notes))
            }
        }
        File(out,"android-adaptive-wav-capture.json").writeText(JSONObject().put("schema","magic-chart-capture/v1")
            .put("platform","android").put("referenceCommit",baseline).put("os",android.os.Build.FINGERPRINT)
            .put("cases",cases).put("decodedIngress",pcm).toString(2))
    }
}
