package dev.magictiles.android.player

import android.content.ComponentName
import android.net.Uri
import android.os.SystemClock
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.MainActivity
import dev.magictiles.android.model.Track
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DeviceTransportTest {
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private fun <T> ui(block:()->T):T {
        var result:Result<T>?=null
        instrumentation.runOnMainSync { result=runCatching(block) }
        return result!!.getOrThrow()
    }
    private fun awaitState(seconds:Long=15, block:()->Boolean) {
        val deadline=SystemClock.elapsedRealtime()+seconds*1000
        while(SystemClock.elapsedRealtime()<deadline){if(ui(block))return;SystemClock.sleep(80)}
        assertTrue("MediaSession did not reach expected state in ${seconds}s",ui(block))
    }
    private fun tone(file:File,hz:Int):Track{
        val rate=8000;val n=rate*10
        val b=ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36+n*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n*2)
        repeat(n){b.putShort((sin(it*2*PI*hz/rate)*1200).toInt().toShort())}
        file.writeBytes(b.array())
        return Track(id=file.name,title=file.name,artist="Instrumentation",uri=Uri.fromFile(file).toString(),durationMs=10_000)
    }
    @Test fun sessionControlsSeekSkipAndTwoDeckHandoverOnRealMedia(){
        val ctx=instrumentation.targetContext;val scenario=ActivityScenario.launch(MainActivity::class.java)
        val a=File.createTempFile("device-A",".wav",ctx.cacheDir);val b=File.createTempFile("device-B",".wav",ctx.cacheDir)
        val tracks=listOf(tone(a,350),tone(b,410));val prefs=ctx.visualPrefs()
        val previous=prefs.getBoolean("crossfade",false)
        val future=ui { MediaController.Builder(ctx,SessionToken(ctx,ComponentName(ctx,PlaybackService::class.java))).buildAsync() }
        val controller=future.get(15,TimeUnit.SECONDS)
        try {
            ui {
                prefs.storeFade(tracks[0].id,FadeEdit("manual",2500,3500,"equalPower"))
                controller.setMediaItems(tracks.map{it.toMediaItem()},0,0L)
                controller.prepare();controller.play()
            }
            awaitState {controller.currentMediaItem?.mediaId==tracks[0].id && controller.isPlaying && controller.currentPosition>100}
            val started=SystemClock.elapsedRealtime()
            // An ordinary natural transition at ten seconds must *not* satisfy the manual cue.
            awaitState(seconds=7) {controller.currentMediaItem?.mediaId==tracks[1].id && controller.isPlaying}
            val incomingPosition=ui{controller.currentPosition}
            assertTrue("The second deck should already have played the overlap: "+incomingPosition,incomingPosition in 200..4000)
            assertTrue(SystemClock.elapsedRealtime()-started<7500)
            ui {controller.pause();controller.seekTo(5000)}
            awaitState { !controller.isPlaying && abs(controller.currentPosition-5000)<250 }
            ui {controller.seekToDefaultPosition(0)}
            awaitState {controller.currentMediaItem?.mediaId==tracks[0].id && controller.currentPosition<500}
        } finally {
            ui {controller.pause();controller.clearMediaItems();MediaController.releaseFuture(future)
                prefs.edit().remove("trackFade."+tracks[0].id).putBoolean("crossfade",previous).apply()}
            scenario.close();a.delete();b.delete()
        }
    }
}
