package dev.magictiles.android.player

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.Lifecycle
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
import kotlin.math.PI
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LyricPlaybackUiTest {
    @get:Rule val compose=createEmptyComposeRule()
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private fun <T> ui(block:()->T):T {
        var result:Result<T>?=null
        instrumentation.runOnMainSync{result=runCatching(block)}
        return result!!.getOrThrow()
    }
    private fun awaitSession(block:()->Boolean){
        val deadline=SystemClock.elapsedRealtime()+12_000L
        while(SystemClock.elapsedRealtime()<deadline){if(ui(block))return;SystemClock.sleep(60)}
        assertTrue("MediaSession did not reach expected state",ui(block))
    }
    private fun writeFixture(file:File){
        val rate=8000;val n=rate*30
        val b=ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36+n*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n*2)
        repeat(n){b.putShort((sin(it*2*PI*440/rate)*1000).toInt().toShort())}
        file.writeBytes(b.array())
    }
    @Test fun sidecarTapsSeekPausedAudioAndSleepPausesItInBackground(){
        val ctx=instrumentation.targetContext
        val rec=File.createTempFile("lyric-fixture",".wav",ctx.cacheDir);writeFixture(rec)
        val lrc=rec.resolveSibling(rec.nameWithoutExtension+".lrc")
        lrc.writeText("[00:01.100]<00:01.100>Silver <00:01.700>light\n[00:04.200]Waiting here\n[00:22.000]Return")
        val track=Track(rec.name,"Lyric fixture","Generated",uri=Uri.fromFile(rec).toString(),durationMs=30_000)
        val prefs=ctx.getSharedPreferences("interface",Context.MODE_PRIVATE)
        val music=ctx.visualPrefs()
        val oldIntro=prefs.getBoolean("intro.v1",false);val oldTheme=prefs.getString("appearance",null)
        val oldStartup=music.getBoolean("startupMusic",false);val oldSleep=music.getLong(SLEEP,0)
        prefs.edit().putBoolean("intro.v1",true).putString("appearance","Spectrum").commit()
        music.edit().putBoolean("startupMusic",true).remove(SLEEP).commit()
        val scenario=ActivityScenario.launch<MainActivity>(Intent(ctx,MainActivity::class.java).setAction(OPEN_PLAYBACK_ACTION))
        val handle=ui { MediaController.Builder(ctx,SessionToken(ctx,ComponentName(ctx,PlaybackService::class.java))).buildAsync() }
        val controller=handle.get(12,TimeUnit.SECONDS)
        try{
            ui{controller.pause();controller.setMediaItem(track.toMediaItem());controller.prepare()}
            awaitSession{controller.currentMediaItem?.mediaId==track.id && controller.playbackState==Player.STATE_READY}
            compose.waitUntil(12_000){compose.onAllNodesWithTag("open-player-lyrics").fetchSemanticsNodes().isNotEmpty()}
            compose.onNodeWithTag("open-player-lyrics").performClick()
            compose.waitUntil(12_000){compose.onAllNodesWithTag("lyric-line-1").fetchSemanticsNodes().isNotEmpty()}
            compose.onNodeWithTag("lyric-line-1").performClick()
            awaitSession{controller.currentPosition in 4180..4220 && !controller.playWhenReady}
            compose.waitUntil(8_000){compose.onAllNodes(hasTestTag("lyric-line-1") and isSelected()).fetchSemanticsNodes().isNotEmpty()}
            ui{controller.seekTo(12_000)}
            awaitSession{controller.currentPosition in 11_980..12_020}
            compose.waitUntil(8_000){
                compose.onAllNodes(hasTestTag("lyric-line-1") and isNotSelected()).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithTag("lyric-line-2").performClick()
            awaitSession{controller.currentPosition in 21_980..22_020}
            ui{controller.play()}
            awaitSession{controller.isPlaying}
            scenario.moveToState(Lifecycle.State.CREATED)
            val deadline=System.currentTimeMillis()+450L
            check(music.edit().putLong(SLEEP,deadline).commit())
            awaitSession{System.currentTimeMillis()>=deadline && !controller.playWhenReady && music.getLong(SLEEP,0)==0L}
            ui{assertEquals(track.id,controller.currentMediaItem?.mediaId);assertTrue(controller.currentPosition>=22_000)}
        }finally{
            ui{controller.pause();controller.clearMediaItems();MediaController.releaseFuture(handle)}
            scenario.close()
            prefs.edit().putBoolean("intro.v1",oldIntro).putString("appearance",oldTheme).commit()
            music.edit().putBoolean("startupMusic",oldStartup).putLong(SLEEP,oldSleep).commit()
            rec.delete();lrc.delete()
        }
    }
}
