package dev.magictiles.android.game

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Real MediaCodec -> shipped Adaptive decoder and rule pipeline. No test hooks in app code. */
@RunWith(AndroidJUnit4::class) class AdaptiveStereoProductionTest {
    @Test fun productionDecodedStereoMatchesEveryOriginalNativeNoteAtAllFourLevels()=runBlocking{
        val runtime=InstrumentationRegistry.getInstrumentation()
        assumeTrue("Opt in with verified original offline native chart fixtures",
            InstrumentationRegistry.getArguments().getString("measuredProductFixtures")=="1")
        val dir=File(runtime.targetContext.filesDir,"measured-product-qa")
        val audio=File(dir,"adaptive-stereo.wav")
        check(audio.length()==2_116_844L)
        val sha=MessageDigest.getInstance("SHA-256").digest(audio.readBytes()).joinToString(""){"%02x".format(it)}
        check(sha=="d1c1213cfb35d2ce7f335895e45120488a81846644a3e5a53b57c7290a7cf8ae")
        val receipt=JSONObject(File(dir,"ios-adaptive-stereo.json").readText())
        check(receipt.getString("referenceCommit")=="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0")
        check(receipt.getString("audioSha256")==sha)
        val rows=receipt.getJSONArray("cases")
        check(rows.length()==Difficulty.entries.size)
        val byDifficulty=(0 until rows.length()).map(rows::getJSONObject).associateBy{it.getString("difficulty")}
        val result=AdaptiveAudio.analyze(runtime.targetContext,Uri.fromFile(audio)){}
        check(result.duration==12.0&&result.loudness.isNotEmpty())
        var notes=0
        for(difficulty in Difficulty.entries){
            val native=byDifficulty.getValue(difficulty.title).getJSONArray("notes")
            val local=AdaptiveChart.generate(result.attacks,result.duration,difficulty)
            check(native.length()==local.size){"${difficulty.title}: iOS ${native.length()}, Android ${local.size} notes"}
            local.forEachIndexed{i,t->
                val ios=native.getJSONObject(i)
                check(t.id==ios.getInt("id")&&t.lane==ios.getInt("lane")&&t.chord==ios.getBoolean("chord")&&ios.getInt("slide")==0&&ios.getDouble("height")==.225){
                    "${difficulty.title} index $i: different ordered note geometry"
                }
                check(t.time.toRawBits()==ios.getDouble("time").toRawBits()&&t.hold.toRawBits()==ios.getDouble("hold").toRawBits()&&
                    t.speed.toRawBits()==ios.getDouble("scrollSpeed").toRawBits()){
                    "${difficulty.title} index $i: different exact onset/hold/speed"
                }
                val bends=ios.getJSONArray("bends")
                check(bends.length()==t.bends.size&&(0 until bends.length()).all{j->t.bends[j].toRawBits()==bends.getDouble(j).toRawBits()}){
                    "${difficulty.title} index $i: different exact slide"
                }
            }
            notes+=local.size
        }
        check(notes==26){"Frozen four-level native 44.1 kHz stereo fixture expected 26 ordered notes"}
    }
}
