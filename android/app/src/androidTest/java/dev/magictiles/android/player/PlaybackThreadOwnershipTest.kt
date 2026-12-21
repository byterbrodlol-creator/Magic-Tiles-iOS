package dev.magictiles.android.player

import android.content.ComponentName
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Media3 lifecycle and actual queue reached through a producer thread, not a Compose test scheduler. */
@RunWith(AndroidJUnit4::class)
class PlaybackThreadOwnershipTest {
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private fun <T> ui(call:()->T):T {
        var result:Result<T>?=null
        instrumentation.runOnMainSync{result=runCatching(call)}
        return result!!.getOrThrow()
    }
    private fun until(call:()->Boolean){
        val deadline=SystemClock.elapsedRealtime()+12_000
        while(SystemClock.elapsedRealtime()<deadline){if(ui(call))return;SystemClock.sleep(45)}
        assertTrue("Actual Media3 queue did not reach expected state",ui(call))
    }
    @Test fun connectedSnapshotUpdatesFromIoKeepQueueOrderAndNoWritesAfterRelease(){
        val ctx=instrumentation.targetContext
        val inert=File.createTempFile("controller-looper-", ".wav",ctx.cacheDir)
        // Metadata-only fixture: do not prepare, start audio, or contact a provider.
        val initial=Track("looper-a","Original title","Generated",uri=Uri.fromFile(inert).toString(),durationMs=42_000)
        val removed=initial.copy(id="looper-b",title="Remove this")
        val next=initial.copy(id="looper-c",title="Queue this next")
        val ignored=initial.copy(id="looper-after-release",title="Must not write")
        val changed=initial.copy(title="Edited title")
        val token=SessionToken(ctx,ComponentName(ctx,PlaybackService::class.java))
        val handle=ui { MediaController.Builder(ctx,token).setApplicationLooper(Looper.getMainLooper()).buildAsync() }
        val probe=handle.get(12,TimeUnit.SECONDS)
        val ctl=ui{PlaybackController(ctx)}
        try{
            ui{probe.pause();probe.stop();probe.setMediaItems(listOf(initial.toMediaItem(),removed.toMediaItem()),0,250L)}
            // Confirm the wrapper is already connected before the IO call, so the prior implementation reliably fails.
            until{ctl.track?.id==initial.id&&ctl.queue.map{it.id}==listOf(initial.id,removed.id)}
            runBlocking(Dispatchers.IO){
                assertNotSame(Looper.getMainLooper(),Looper.myLooper())
                ctl.reconcile(listOf(initial,removed))
                ctl.reconcile(listOf(changed))
                ctl.enqueue(next,true)
                ctl.setVisible(false)
            }
            until{probe.mediaItemCount==2&&probe.currentMediaItem?.mediaMetadata?.title?.toString()==changed.title&&
                probe.getMediaItemAt(1).mediaId==next.id}
            assertFalse(ui{probe.playWhenReady})
            runBlocking(Dispatchers.IO){ctl.release();ctl.enqueue(ignored,true);ctl.setVisible(true)}
            // Main-looper barrier covers the posted release and following attempted command.
            ui{assertEquals(listOf(initial.id,next.id),(0 until probe.mediaItemCount).map{probe.getMediaItemAt(it).mediaId})}
        }finally{
            ui{probe.pause();probe.clearMediaItems();ctl.release();MediaController.releaseFuture(handle)}
            inert.delete()
        }
    }
}
