package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.min
import kotlin.math.roundToLong

private const val reference="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
private val cases=listOf("polyphonic","polyphonic_stereo_44k")
private const val phononRate=22050
private fun digest(bytes:ByteArray)=MessageDigest.getInstance("SHA-256").digest(bytes).joinToString(""){"%02x".format(it)}
private fun JSONArray.objects()=(0 until length()).map(::getJSONObject)
private fun JSONArray.ints()=(0 until length()).map(::getInt)

/** Release source observer + explicit isolated raw PCM replay; replay never replaces normal ingress. */
@RunWith(AndroidJUnit4::class) class NativePhononIngressCapture {
    private class Pcm {
        val data=ByteArrayOutputStream()
        val counts=ArrayList<Int>()
        fun observe(values:FloatArray,n:Int){
            require(n in 1..8192&&n<=values.size&&data.size()+n*4<=40*phononRate*4)
            val bytes=ByteBuffer.allocate(n*4).order(ByteOrder.LITTLE_ENDIAN)
            for(i in 0 until n){require(values[i].isFinite());bytes.putInt(values[i].toRawBits())}
            data.write(bytes.array());counts+=n
        }
        fun record(out:File,name:String):JSONObject {
            require(counts.isNotEmpty());val bytes=data.toByteArray();val f="$name.f32le"
            File(out,f).writeBytes(bytes)
            return JSONObject().put("fedRate",phononRate).put("fedFrames",bytes.size/4)
                .put("pcmFile",f).put("pcmSha256",digest(bytes)).put("chunkFrameCounts",JSONArray(counts))
        }
    }
    private fun maps(result:PhononResult):JSONArray=maps(result::chart)
    private fun maps(chart:(Difficulty)->List<Tile>):JSONArray=JSONArray().apply{
        for(d in Difficulty.entries){
            val t=chart(d);val notes=JSONArray()
            for(n in t){notes.put(JSONObject().put("id",n.id).put("lane",n.lane).put("time",n.time).put("hold",n.hold)
                .put("chord",n.chord).put("slide",0).put("bends",JSONArray(n.bends))
                .put("scrollSpeed",n.speed).put("height",.225))}
            put(JSONObject().put("difficulty",d.title).put("notes",notes)
                .put("onsetUs",JSONArray(t.map{(it.time*1e6).roundToLong()}))
                .put("holdUs",JSONArray(t.map{(it.hold*1e6).roundToLong()})))
        }
    }
    @Test fun observeActualDecoderAndReplayVerifiedNativePcmThroughSharedDsp()=runBlocking {
        val runtime=InstrumentationRegistry.getInstrumentation()
        assumeTrue("Opt in only with both verified native synthetic source receipts",InstrumentationRegistry.getArguments().getString("magic.phononIngress")=="1")
        val ctx=runtime.targetContext;val dir=File(ctx.filesDir,"NativePhononIngress")
        val input=JSONObject(File(dir,"inputs.json").readText());require(input.getString("baseline")==reference)
        val native=JSONObject(File(dir,"ios-phonon-ingress.json").readText())
        require(native.getString("schema")=="magic-phonon-ingress/v1"&&native.getString("platform")=="ios"&&native.getString("referenceCommit")==reference)
        require(native.getInt("abi")==2&&native.getInt("analysisRevision")==4&&native.getInt("generatorRevision")==5)
        val fromIos=native.getJSONArray("candidates").objects().associateBy{it.getString("fixture")}
        require(fromIos.keys==cases.toSet())
        val out=File(dir,"output").apply{mkdirs()};val result=JSONArray()
        for(name in cases){
            val src=input.getJSONArray("cases").objects().single{it.getString("name")==name}
            val apple=fromIos.getValue(name)
            val f=File(dir,"$name.wav");val bytes=f.readBytes();val sha=digest(bytes);val seed=sha.take(16)
            require(src.getString("sha256")==sha&&apple.getString("audioSha256")==sha&&apple.getString("engineSeed")==seed)
            val rate=src.getInt("sample_rate");val count=src.getLong("frames");val channels=src.getInt("channels")
            val sourceTime=(count.toDouble()/rate*1e6).toLong()
            require(rate==apple.getInt("sourceRate")&&count==apple.getLong("sourceFrames")&&channels==apple.getInt("sourceChannels"))
            require(apple.getInt("fedRate")==phononRate&&apple.getString("actualBackend")=="DSP fallback")
            val track=Track(sha,"Phonon diagnostic $name","Offline chart fixture",uri=Uri.fromFile(f).toString(),durationMs=sourceTime/1000)
            val own=Pcm();val dsp=PhononEngine.analyzeWithBackend(ctx,track,false,onPcm=own::observe){}
            check(!dsp.hybrid)
            val hybridPcm=Pcm();val hybrid=PhononEngine.analyzeWithBackend(ctx,track,true,onPcm=hybridPcm::observe){}
            val ownReceipt=own.record(out,"$name.android-mono")
            check(digest(hybridPcm.data.toByteArray())==ownReceipt.getString("pcmSha256")) { "Same native WAV changed decoded PCM between Android backends" }
            // Explicit QA-only isolation: real bytes exported by the native Swift converter,
            // using its same block segmentation, standard seed, and duration cap.
            val inputFile="$name.native-mono.f32le"
            require(apple.getString("pcmFile")==inputFile)
            val ios=File(dir,inputFile);require(ios.length() in 4..(40L*phononRate*4)&&ios.length()%4==0L)
            val pcm=ios.readBytes();val n=pcm.size/4;val counts=apple.getJSONArray("chunkFrameCounts").ints()
            require(digest(pcm)==apple.getString("pcmSha256")&&n==apple.getInt("fedFrames")&&counts.sum()==n&&counts.all{it in 1..8192})
            val blocks=ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN)
            val h=PhononBridge.create();check(h!=0L)
            val dUs=min(sourceTime,(n.toDouble()*1e6/phononRate).roundToLong())
            val replay=try {
                for(size in counts){
                    val block=FloatArray(size){blocks.float.also{v->require(v.isFinite())}}
                    PhononBridge.push(h,block,size)
                }
                check(!blocks.hasRemaining());PhononBridge.finish(h)
                maps{d->unpackPhonon(d,PhononBridge.chart(h,d.ordinal,d.speed,seed.toULong(16).toLong(),dUs))}
            }finally{PhononBridge.close(h)}
            result.put(JSONObject().put("fixture",name).put("audioSha256",sha).put("seed",seed)
                .put("sourceRate",rate).put("sourceFrames",count).put("sourceChannels",channels)
                .put("ordinaryAndroidPcm",ownReceipt).put("ordinaryAndroidDsp",maps(dsp))
                .put("ordinaryAndroidNeural",maps(hybrid)).put("actualAndroidNeuralBackend",if(hybrid.hybrid)"ONNX hybrid" else "DSP fallback")
                .put("sameIosPcmAndroidDsp",replay).put("replayPcmSha256",digest(pcm)).put("replayDurationUs",dUs))
        }
        File(out,"android-phonon-ingress.json").writeText(JSONObject().put("schema","magic-phonon-ingress/v1")
            .put("platform","android").put("referenceCommit",reference).put("sampleFormat","Float32").put("endian","little")
            .put("abi",2).put("analysisRevision",4).put("generatorRevision",5)
            .put("os",android.os.Build.FINGERPRINT).put("candidates",result).toString(2))
    }
}
