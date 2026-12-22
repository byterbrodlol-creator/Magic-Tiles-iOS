package dev.magictiles.android.player

import android.content.ComponentName
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Actual production Apple host/interactive mini + a controlled, real scrolling LazyColumn. */
@RunWith(AndroidJUnit4::class)
@OptIn(ExperimentalTestApi::class)
class AppleCompactDockUiTest {
    @get:Rule val compose=createComposeRule()
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private fun <T> ui(call:()->T):T {
        var result:Result<T>?=null
        instrumentation.runOnMainSync{result=runCatching(call)}
        return result!!.getOrThrow()
    }
    @Test fun liquidScrollRestoresWithOppositeTravelAndWithLibraryButtonWithoutTouchingPlayback(){exercise(Appearance.IOS26)}
    @Test fun classicScrollKeepsItsFullDockAndMini(){exercise(Appearance.IOS18)}

    private fun exercise(appearance:Appearance){
        val ctx=instrumentation.targetContext
        check(InstrumentationRegistry.getArguments().getString("isolatedCompactDockQa")=="true"&&
            Build.PRODUCT.contains("sdk_gphone")&&Settings.Global.getInt(ctx.contentResolver,Settings.Global.AIRPLANE_MODE_ON,0)==1&&
            ctx.getSystemService(ConnectivityManager::class.java).activeNetwork==null){"Use an explicitly offline, disposable API-35 emulator"}
        val audio=File.createTempFile("compact-dock-QA", ".wav",ctx.cacheDir)
        writeTone(audio)
        val store=LibraryStore.get(ctx)
        val imported=runBlocking{store.importFile(Uri.fromFile(audio),"Synthetic Compact Dock.wav")}
        val future=ui{MediaController.Builder(ctx,SessionToken(ctx,ComponentName(ctx,PlaybackService::class.java))).buildAsync()}
        var media:MediaController?=null
        var ownsQueue=false
        val list=compose.onNodeWithTag("compact-test-library",useUnmergedTree=true)
        val full=compose.onNodeWithTag("apple-dock",useUnmergedTree=true)
        val chip=compose.onNodeWithTag("apple-compact-library",useUnmergedTree=true)
        val mini=compose.onNodeWithTag("mini-player",useUnmergedTree=true)
        try{
            val controller=future.get(12,TimeUnit.SECONDS).also{media=it}
            ui {
                check(controller.mediaItemCount==0&&!controller.playWhenReady){"Expected a fresh install and empty queue"}
                ownsQueue=true
                controller.setMediaItems(listOf(imported.toMediaItem()),0,2500)
                controller.prepare()
            }
            compose.waitUntil(12_000){ui{controller.playbackState==Player.STATE_READY&&controller.currentPosition==2500L}}
            compose.setContent{
                MaterialTheme{
                    CompositionLocalProvider(LocalAppearance provides appearance){
                        AppleMusicHost(rememberPlayback(),appearance,0,false,{},{},{}){_,inset->
                            val state=rememberLazyListState()
                            LazyColumn(Modifier.fillMaxSize().testTag("compact-test-library").observeAppleDockScroll(state,"Home",true),
                                state=state,contentPadding=PaddingValues(bottom=inset+20.dp)) {
                                items(80){i->Text("private item $i",Modifier.fillMaxWidth().height(64.dp))}
                            }
                        }
                    }
                }
            }
            compose.waitUntil(12_000){compose.onAllNodesWithTag("mini-player",useUnmergedTree=true).fetchSemanticsNodes().isNotEmpty()}
            fun travel(dp:Float)=list.performTouchInput {
                // Stay above the dock, release without fling; gesture injection is not frame timing evidence.
                down(Offset(centerX,centerY))
                moveTo(Offset(centerX,centerY+dp.dp.toPx()),delayMillis=192)
                advanceEventTime(370)
                up()
            }
            fun transportStillPaused(){ui{
                assertEquals(imported.id,controller.currentMediaItem?.mediaId)
                assertFalse(controller.playWhenReady);assertFalse(controller.isPlaying)
                assertEquals(2500L,controller.currentPosition)
            }}
            full.assertExists();chip.assertDoesNotExist()
            val expanded=mini.fetchSemanticsNode().boundsInRoot
            travel(-168f)
            if(appearance==Appearance.IOS18){
                full.assertExists();chip.assertDoesNotExist()
                assertEquals(expanded,mini.fetchSemanticsNode().boundsInRoot)
                transportStillPaused();return
            }
            full.assertDoesNotExist();chip.assertIsEnabled().assertHeightIsEqualTo(56.dp).assertWidthIsEqualTo(56.dp)
            mini.assertHeightIsEqualTo(56.dp)
            val circular=chip.fetchSemanticsNode().boundsInRoot
            val small=mini.fetchSemanticsNode().boundsInRoot
            val density=circular.height/56f
            assertEquals(8f,(small.left-circular.right)/density,1.25f)
            assertEquals(circular.center.y,small.center.y,1f)
            assertEquals(expanded.right,small.right,1f)
            transportStillPaused()
            compose.onNodeWithTag("apple-player-open").performTouchInput{longClick(center)}
            compose.waitUntil(12_000){compose.onAllNodesWithTag("apple-action-edit").fetchSemanticsNodes().isNotEmpty()}
            // Android's menu root owns its ordinary Back action; use the actual key, not a bypass.
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            compose.waitUntil(12_000){compose.onAllNodesWithTag("apple-action-edit").fetchSemanticsNodes().isEmpty()}
            compose.onNodeWithContentDescription("Play",substring=false).performTouchInput{click(center)}
            compose.waitUntil(12_000){ui{controller.isPlaying}}
            chip.assertExists()
            compose.onNodeWithContentDescription("Pause",substring=false).performTouchInput{click(center)}
            compose.waitUntil(12_000){ui{!controller.playWhenReady&&!controller.isPlaying}}
            ui{controller.seekTo(2500)}
            compose.waitUntil(12_000){ui{controller.currentPosition==2500L}}
            travel(152f)
            full.assertExists();chip.assertDoesNotExist()
            travel(-168f)
            chip.performTouchInput{click(center)}
            full.assertExists();chip.assertDoesNotExist()
            travel(-126f) // Manual reveal does not re-arm before reversing, as on iOS.
            full.assertExists();chip.assertDoesNotExist()
            travel(138f)
            travel(-152f)
            chip.assertExists();full.assertDoesNotExist()
            transportStillPaused()
        }finally{
            try{ui{
                if(ownsQueue)media?.let{it.pause();it.clearMediaItems()}
                MediaController.releaseFuture(future)
            }}finally{runBlocking{store.deleteTrack(imported.id)};audio.delete()}
        }
    }
    private fun writeTone(file:File){
        val rate=8000;val n=rate*10
        val b=ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36+n*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n*2).putShort(file.name.hashCode().toShort())
        repeat(n-1){i->b.putShort(if((i/11)%2==0)1300 else -1300)}
        file.writeBytes(b.array())
    }
}
