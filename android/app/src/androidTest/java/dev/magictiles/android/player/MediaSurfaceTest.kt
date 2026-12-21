package dev.magictiles.android.player

import android.content.ComponentName
import android.graphics.Bitmap
import android.net.Uri
import android.os.SystemClock
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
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
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MediaSurfaceTest {
    @get:Rule val compose=createEmptyComposeRule()
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private fun <T> ui(block:()->T):T {
        var result:Result<T>?=null
        instrumentation.runOnMainSync { result=runCatching(block) }
        return result!!.getOrThrow()
    }
    private fun waitFor(predicate:()->Boolean){
        val deadline=SystemClock.elapsedRealtime()+12_000
        while(SystemClock.elapsedRealtime()<deadline){if(ui(predicate))return;SystemClock.sleep(80)}
        assertTrue("Timed out waiting for Media3",ui(predicate))
    }
    private fun tone(file:File){
        val rate=8000;val n=rate*10
        val b=ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36+n*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n*2)
        file.writeBytes(b.array())
    }
    @Test fun appRestoresBookmarkAndNotificationTapOpensPlayerWithoutAutoplay(){
        val ctx=instrumentation.targetContext
        val audio=File.createTempFile("session-fixture",".wav",ctx.cacheDir);tone(audio)
        val art=File.createTempFile("session-art",".png",ctx.cacheDir)
        val bmp=Bitmap.createBitmap(12,12,Bitmap.Config.ARGB_8888)
        try{bmp.eraseColor(0xff4488ab.toInt());art.outputStream().use{assertTrue(bmp.compress(Bitmap.CompressFormat.PNG,100,it))}}finally{bmp.recycle()}
        val item=Track("surface-fixture","Saved recording","Fixture artist","Fixture album",Uri.fromFile(audio).toString(),10_000,Uri.fromFile(art).toString())
        val interfacePrefs=ctx.getSharedPreferences("interface",android.content.Context.MODE_PRIVATE)
        val done=interfacePrefs.getBoolean("intro.v1",false)
        val startup=ctx.visualPrefs().getBoolean("startupMusic",false)
        val token=SessionToken(ctx,ComponentName(ctx,PlaybackService::class.java))
        try {
            interfacePrefs.edit().putBoolean("intro.v1",true).commit()
            ctx.visualPrefs().edit().putBoolean("startupMusic",false).commit()

            // Use the real session's persistence path. A fixture prefs write can race a
            // queued save from the previous test or a just-stopped PlaybackService.
            val seedHandle=ui{MediaController.Builder(ctx,token).buildAsync()}
            val oldOwner:Long
            try {
                val seed=seedHandle.get(12,TimeUnit.SECONDS)
                oldOwner=PlaybackBookmarkPersistence.serviceOwner
                assertTrue(oldOwner>0)
                ui {
                    seed.pause()
                    seed.setMediaItems(listOf(item.copy(id="wave-temp:expired").toMediaItem(),item.toMediaItem()),1,1450L)
                    seed.repeatMode=Player.REPEAT_MODE_ALL
                }
                waitFor{
                    PlaybackBookmark.load(ctx)?.let{it.items.size==1 && it.items[0].mediaId==item.id &&
                        it.position==1450L && it.repeatMode==Player.REPEAT_MODE_ALL}==true
                }
            }finally{ui{MediaController.releaseFuture(seedHandle)}}
            ctx.stopService(android.content.Intent(ctx,PlaybackService::class.java))
            // A stopService return is not our service lifecycle barrier. Wait until the
            // old owner has captured its final immutable snapshot and released its session.
            waitFor{PlaybackBookmarkPersistence.serviceOwner==0L}
            val remembered=PlaybackBookmark.load(ctx) ?: error("Real session did not persist its bookmark")
            assertEquals(1,remembered.items.size);assertEquals(item.id,remembered.items[0].mediaId)
            assertEquals(1450L,remembered.position)

            val scenario=ActivityScenario.launch(MainActivity::class.java)
            val handle=ui { MediaController.Builder(ctx,token).buildAsync() }
            var bound:MediaController?=null
            try {
                val controller=handle.get(12,TimeUnit.SECONDS).also{bound=it}
                waitFor {controller.currentMediaItem?.mediaId==item.id && controller.mediaMetadata.title==item.title}
                assertTrue("Expected a newly created service",PlaybackBookmarkPersistence.serviceOwner>oldOwner)
                ui {
                    assertFalse(controller.playWhenReady);assertTrue(controller.currentPosition in 1320..1640)
                    assertEquals(Player.REPEAT_MODE_ALL,controller.repeatMode)
                    assertEquals(item.artist,controller.mediaMetadata.artist)
                    assertEquals(item.album,controller.mediaMetadata.albumTitle)
                    assertEquals(item.artworkUri,controller.mediaMetadata.artworkUri.toString())
                }
                assertTrue(compose.onAllNodesWithTag("full-player").fetchSemanticsNodes().isEmpty())
                ui {requireNotNull(controller.sessionActivity).send()}
                compose.waitUntil(12_000){compose.onAllNodesWithTag("full-player").fetchSemanticsNodes().isNotEmpty()}
                ui {assertFalse(controller.playWhenReady);assertEquals(item.id,controller.currentMediaItem?.mediaId)}
            }finally{
                ui {
                    bound?.let{it.pause();it.clearMediaItems()}
                    MediaController.releaseFuture(handle)
                }
                scenario.close()
            }
        }finally{
            interfacePrefs.edit().putBoolean("intro.v1",done).commit()
            ctx.visualPrefs().edit().putBoolean("startupMusic",startup).commit()
            audio.delete();art.delete()
        }
    }
}
