package dev.magictiles.android.game

import android.net.Uri
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.player.LocalWaveform
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.*

@RunWith(AndroidJUnit4::class) class NativeVionWaveformTest {
    @get:Rule val compose=createComposeRule()
    @Test fun decoderBuildsGeometryAndNativeSwipeCommitsSeek(){
        val c=InstrumentationRegistry.getInstrumentation().targetContext
        val f=File.createTempFile("vion-wave-",".wav",c.cacheDir)
        try{
            val rate=44100;val frames=rate*4
            val b=ByteBuffer.allocate(44+frames*2).order(ByteOrder.LITTLE_ENDIAN)
            b.put("RIFF".toByteArray()).putInt(36+frames*2).put("WAVEfmt ".toByteArray()).putInt(16)
                .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
                .put("data".toByteArray()).putInt(frames*2)
            repeat(frames){i->
                val level=when(i/rate){0->0;1->1200;2->24000;else->9000}
                b.putShort((level*sin(2*PI*220*i/rate)).toInt().toShort())
            }
            f.writeBytes(b.array())
            val peaks=checkNotNull(runBlocking{LocalWaveform.load(c,Uri.fromFile(f).toString(),4096)})
            val bars=VionWaveGeometry.bars(peaks,4.0,0.0,4.0,16)
            assertEquals(16,bars.size)
            assertTrue(bars.take(4).all{it.level<.05f})
            assertTrue(bars.slice(8..11).any{it.level>.95f})
            var finalSecond=-1.0;var moves=0
            compose.setContent {
                var t by remember{mutableDoubleStateOf(0.0)}
                MaterialTheme { VionWaveform(peaks,4.0,t,false,true){sec,committed->
                    t=sec;if(committed)finalSecond=sec else moves++
                }}
            }
            compose.onNodeWithTag("vion-waveform").performTouchInput{
                swipe(Offset(width*.15f,height/2f),Offset(width*.75f,height/2f),durationMillis=400)
            }
            compose.runOnIdle{assertTrue(moves>=2);assertEquals(3.0,finalSecond,.06)}
        }finally{f.delete()}
    }
}
