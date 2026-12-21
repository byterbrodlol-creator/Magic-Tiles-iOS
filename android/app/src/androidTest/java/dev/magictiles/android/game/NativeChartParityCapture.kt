package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.UUID
import kotlin.math.roundToLong

/** Opt-in offline APK fixture. Missing iOS inputs must not be reported as parity. */
@RunWith(AndroidJUnit4::class) class NativeChartParityCapture {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private val manifestId="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
    private val phonon="phonon-abi2-analysis4-generator5-"
    private val adaptive="android-spectral-adaptive-v1"
    private fun hash(file:File):String {
        val d=MessageDigest.getInstance("SHA-256")
        file.inputStream().use{stream->val b=ByteArray(65536);while(true){val n=stream.read(b);if(n<0)break;d.update(b,0,n)}}
        return VionEnvelope.hex(d.digest())
    }
    private fun events(tiles:List<Tile>):JSONArray=JSONArray().apply{
        tiles.forEach{n->put(JSONObject().put("id",n.id).put("lane",n.lane).put("time",n.time).put("hold",n.hold)
            .put("chord",n.chord).put("slide",0).put("bends",JSONArray(n.bends)).put("scrollSpeed",n.speed).put("height",.225))}
    }
    private fun capture(name:String,ingress:String,sha:String,engine:String,d:Difficulty,revision:String,
        backend:String,notes:List<Tile>?,unsupported:String?=null):JSONObject {
        val c=JSONObject().put("fixture",name).put("ingress",ingress).put("audioSha256",sha).put("engine",engine)
            .put("difficulty",d.title).put("revision",revision).put("actualBackend",backend)
            .put("seed",if(engine.startsWith("Phonon "))sha.take(16) else JSONObject.NULL)
        if(notes!=null){
            c.put("notes",events(notes))
            if(engine.startsWith("Phonon ")){
                c.put("onsetUs",JSONArray(notes.map{(it.time*1e6).roundToLong()}))
                c.put("holdUs",JSONArray(notes.map{(it.hold*1e6).roundToLong()}))
            }
        }else c.put("unsupported",checkNotNull(unsupported))
        return c
    }
    private fun receipt(artifact:File,track:Track,map:StudioMap,lyrics:String,signer:String?):JSONObject =
        JSONObject().put("filename",artifact.name).put("artifactFileSha256",hash(artifact)).put("audioSha256",track.id).put("mode",map.mode.title)
            .put("notes",events(map.normalized())).put("lyrics",lyrics)
            .put("tempo",JSONArray().apply{map.tempo.forEach{put(JSONObject().put("time",it.time).put("bpm",it.bpm))}})
            .put("author",signer?:JSONObject.NULL)

    @Test fun recordProductionChartsAndVionReceipts()=runBlocking {
        val args=InstrumentationRegistry.getArguments()
        assumeTrue("Manually staged, digest-checked cross-platform inputs required",args.getString("magic.chartCapture")=="1")
        val dir=File(context.filesDir,"NativeChartFixtures")
        val inputs=JSONObject(File(dir,"inputs.json").readText())
        val testInputs=inputs.getJSONArray("cases")
        check(inputs.getString("baseline")==manifestId&&inputs.getInt("schema")==1&&testInputs.length()==6)
        val out=File(dir,"output").apply{mkdirs()}
        val frames=JSONArray()
        val report=JSONObject().put("schema","magic-chart-capture/v1").put("platform","android")
            .put("referenceCommit",manifestId).put("os",android.os.Build.VERSION.RELEASE)
            .put("build",dev.magictiles.android.BuildConfig.VERSION_NAME).put("cases",frames)
        for(i in 0 until testInputs.length()){
            val row=testInputs.getJSONObject(i);val name=row.getString("name");check(name.matches(Regex("[a-z0-9_]+")))
            val wav=File(dir,"$name.wav");val sha=hash(wav)
            check(sha==row.getString("sha256")&&sha.take(16)==row.getString("seed_hex"))
            val rate=row.getInt("sample_rate");val count=row.getInt("frames")
            val track=Track(sha,"Synthetic chart $name","Offline QA",uri=Uri.fromFile(wav).toString(),durationMs=(count*1000.0/rate).roundToLong())
            fun recordAdaptive(ingress:String,digest:String,a:TrackAnalysis){
                for(d in Difficulty.entries){
                    frames.put(capture(name,ingress,digest,"Adaptive",d,adaptive,"Android decoder/Adaptive",AdaptiveChart.generate(a.attacks,a.duration,d)))
                    frames.put(capture(name,ingress,digest,"Classic",d,"legacy-analysis2-rules-e07a2c2","unavailable",null,"iOS Legacy engine is not implemented on Android"))
                }
            }
            val a=AdaptiveAudio.analyze(context,Uri.parse(track.uri)){}
            recordAdaptive("wav-file",sha,a)
            if(!row.isNull("raw_f32")){
                val raw=File(dir,"$name.f32");val rawSha=hash(raw)
                check(rawSha==row.getString("raw_sha256")&&raw.length()==count*4L)
                val pcm=FloatArray(count);ByteBuffer.wrap(raw.readBytes()).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(pcm)
                recordAdaptive("f32-core",rawSha,AdaptiveAudio.analyzePcmForParity(pcm,rate))
            }
            val dsp=PhononEngine.analyzeWithBackend(context,track,false){}
            assertFalse(dsp.hybrid)
            val model=PhononEngine.analyze(context,track){}
            val readiness=DemucsStems.readiness(context)
            val separate=name in setOf("polyphonic","polyphonic_stereo_44k")
            var separationError:String?=if(readiness==StemReadiness.READY)null else readiness.reason
            val v3=if(separate&&readiness==StemReadiness.READY)try{DemucsStems.analyze(context,track){}.fuse(model).also{check(it.neuralSeparation)}}
                catch(e:CancellationException){throw e}catch(e:Exception){separationError=e.localizedMessage?:"stem runtime failed";null} else null
            for(d in Difficulty.entries){
                frames.put(capture(name,"wav-file",sha,"Phonon DSP",d,phonon+"dsp","DSP",dsp.chart(d)))
                frames.put(capture(name,"wav-file",sha,"Phonon 2",d,phonon+"basic-pitch-fa5997af",if(model.hybrid)"Hybrid" else "DSP fallback",
                    model.takeIf{it.hybrid}?.chart(d),"Expected ONNX model, not DSP fallback"))
                if(separate)frames.put(capture(name,"wav-file",sha,"Phonon 3",d,phonon+"demucs-d6fe735f-fp16-78-fusion2-color3",
                    if(v3!=null)"Phonon 3" else "unavailable",v3?.chart(d),separationError?:"Exact stem backend did not run"))
            }
        }
        // An Android-authored chart is exported independently of whether a Swift-authored input is staged.
        val authorship=(0 until testInputs.length()).map(testInputs::getJSONObject).first{it.getString("name")=="polyphonic"}
        val authoredAudio=File(dir,"polyphonic.wav")
        val authoredTrack=Track(hash(authoredAudio),"Android authored synthetic Vion","Offline QA",uri=Uri.fromFile(authoredAudio).toString(),
            durationMs=(authorship.getInt("frames")*1000.0/authorship.getInt("sample_rate")).roundToLong())
        val d=Difficulty.NORMAL
        val authored=StudioMap(d,listOf(
            Tile(0,.44,2,0.0,d.speed),Tile(1,1.65,3,.65,d.speed),
            Tile(2,3.10,0,.95,d.speed,listOf(0.0,1.0,0.0)),
            Tile(3,4.94,1,0.0,d.speed,chord=true),Tile(4,4.94,3,0.0,d.speed,chord=true)
        ),listOf(Tempo(0.0,110.0),Tempo(4.80,150.0)))
        val authoredLyrics="[00:00.44]Android-authored fixture only\n[00:03.10]Проверка карты"
        val exported=File(out,"android-export.vion")
        VionDocuments.export(context,authoredTrack,listOf(authored),authoredLyrics,Uri.fromFile(exported))
        val q=VionDocuments.inspect(context,Uri.fromFile(exported))
        try{
            assertFalse(q.signer.isNullOrBlank())
            val m=q.maps.single();val embeddedLyrics=q.header.getString("lyrics")
            assertEquals(authored.normalized(),m.normalized());assertEquals(authored.tempo,m.tempo)
            assertEquals(authoredLyrics,embeddedLyrics);assertEquals(authoredTrack.id,hash(q.audio))
            report.put("vionExport",receipt(exported,authoredTrack,m,embeddedLyrics,q.signer))
        }finally{q.clean()}

        val fromIos=File(dir,"ios-export.vion")
        if(fromIos.isFile){
            val p=VionDocuments.inspect(context,Uri.fromFile(fromIos))
            var installed:Track?=null
            try{
                assertFalse("Cross-platform reference must have a verified author",p.signer.isNullOrBlank())
                val t=VionDocuments.install(context,p);installed=t
                val map=p.maps.single();val m=map.mode
                val one=checkNotNull(VionDocuments.load(context,t,m,false,"Adaptive"))
                val two=checkNotNull(VionDocuments.load(context,t,m,false,"Phonon"))
                assertEquals(map.normalized(),one.first.normalized());assertEquals(one,two)
                assertEquals(one.first.normalized(),VionDocuments.savedForGame(context,t,m,"Adaptive"))
                assertEquals(two.first.normalized(),VionDocuments.savedForGame(context,t,m,"Phonon"))
                report.put("iosImport",receipt(fromIos,t,one.first,one.second,p.signer))
            } finally {
                installed?.let{t->
                    for(m in p.maps)for(bank in listOf("Adaptive","Phonon"))VionDocuments.clear(context,t,m.mode,false,bank)
                    LibraryStore.get(context).deleteTrack(t.id)
                }
                p.clean()
            }
        }
        File(out,"android-chart-capture.json").writeText(report.toString(2))
    }

    @Test fun scopedBanksAndLegacyImportMigrationDoNotLeakOrResurrect(){
        val d=Difficulty.NORMAL
        val a=StudioMap(d,listOf(Tile(0,.5,1,0.0,d.speed),Tile(1,1.5,2,.75,d.speed)))
        val b=StudioMap(d,listOf(Tile(0,.5,3,0.0,d.speed),Tile(1,1.5,0,.75,d.speed)))
        val fallbackAssets=File(context.filesDir,"VionMaps").apply{mkdirs()}
        for(imported in listOf(false,true)){
            val t=Track(UUID.randomUUID().toString(),"Synthetic migration","Offline",uri="",durationMs=8000)
            val key=VionEnvelope.hex(MessageDigest.getInstance("SHA-256").digest(t.id.toByteArray()))
            val legacy=File(fallbackAssets,"$key-${d.name}.chart")
            try {
                legacy.writeText(JSONObject().put("map",a.copy(imported=imported).json(t.id,8.0)).put("lyrics","Fixture only").toString())
                VionDocuments.save(context,t,b,"Phonon draft is separate",true)
                assertEquals(if(imported)a.normalized() else null,VionDocuments.savedForGame(context,t,d,"Phonon"))
                assertEquals(a.normalized(),VionDocuments.savedForGame(context,t,d,"Adaptive"));assertFalse(legacy.exists())
                assertNull(VionDocuments.savedForGame(context,t,Difficulty.HARD,"Adaptive"))
                VionDocuments.save(context,t,b,"Phonon bank",false,"Phonon")
                assertEquals(b.normalized(),VionDocuments.savedForGame(context,t,d,"Phonon"))
                VionDocuments.clear(context,t,d,false,"Phonon")
                assertNull(VionDocuments.savedForGame(context,t,d,"Phonon"))
                assertEquals(a.normalized(),VionDocuments.savedForGame(context,t,d,"Adaptive"))
                assertEquals(b.normalized(),VionDocuments.load(context,t,d,true)?.first?.normalized())
            } finally {
                legacy.delete()
                for(bank in listOf("Adaptive","Phonon"))VionDocuments.clear(context,t,d,false,bank)
                VionDocuments.clear(context,t,d,true)
            }
        }
    }
}
