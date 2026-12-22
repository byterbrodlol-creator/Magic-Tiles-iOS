package dev.magictiles.android.player

import android.content.ComponentName
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.library.LibraryScreen
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.abs

@RunWith(AndroidJUnit4::class) class SpectrumLibrarySelectionTest {
    @get:Rule val compose=createComposeRule()

    @Test fun physicalRowTapsKeepTheQueueOrSelectWhilePreservingPlaybackIntent(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val store=LibraryStore.get(context)
        val prefix="Row ${UUID.randomUUID().toString().take(6)}"
        val directory=java.nio.file.Files.createTempDirectory(context.cacheDir.toPath(),"spectrum-selection-").toFile()
        val a=tone(directory,prefix,"First",37)
        val b=tone(directory,prefix,"Second",43)
        val outside=tone(directory,"Outside",prefix,49)
        val tracks=listOf(a,b)
        val prefs=context.playerPrefs()
        val keys=listOf("shuffle","picks","extras","original")
        val previousMix=prefs.all.filterKeys{it in keys}
        val (playback,future)=compose.runOnIdle {
            // Avoid invoking even the locally stored account profile via Smart Shuffle.
            prefs.edit().putInt("shuffle",0).apply()
            PlaybackController(context) to MediaController.Builder(context,
                SessionToken(context,ComponentName(context,PlaybackService::class.java)))
                .setApplicationLooper(Looper.getMainLooper()).buildAsync()
        }
        val session=future.get(15,TimeUnit.SECONDS)
        val previous=compose.runOnIdle {
            val items=(0 until session.mediaItemCount).map(session::getMediaItemAt)
            Triple(items,session.currentMediaItemIndex,session.currentPosition)
        }
        // Tests never restart audio left by an earlier scenario.
        try {
            runBlocking{store.upsert(tracks)}
            compose.setContent {
                CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum){
                    MaterialTheme{
                        LibraryScreen(onPlay=playback::play,onSources={error("Must not open a provider")},
                            onEnqueue=playback::enqueue,currentTrackId=playback.track?.id,
                            onSelectSpectrumTrack=playback::selectSpectrumLibraryTrack)
                    }
                }
            }
            compose.onNode(hasSetTextAction()).performTextReplacement(prefix)
            compose.waitUntil(5_000){compose.onAllNodesWithText(a.title).fetchSemanticsNodes().isNotEmpty()}
            fun waitSession(condition:()->Boolean){compose.waitUntil(12_000){compose.runOnIdle(condition)}}
            fun ids()=(0 until session.mediaItemCount).map{session.getMediaItemAt(it).mediaId}
            fun tap(track:Track){compose.onNodeWithText(track.title).assertIsDisplayed().performTouchInput{click()}}

            // Explicit Play must still start the actual media session.
            compose.runOnIdle{playback.play(listOf(a,outside),0)}
            waitSession{session.currentMediaItem?.mediaId==a.id&&session.isPlaying&&ids()==listOf(a.id,outside.id)}
            compose.runOnIdle{playback.pause();playback.seek(4_200)}
            waitSession{!session.playWhenReady&&abs(session.currentPosition-4_200)<200}
            // A filtered source omits the second queue item. Tapping the current row must not
            // clear/replace the queue or jump the playhead, even while the app is paused.
            fun assertOriginalPausedQueue(){
                assertFalse(session.playWhenReady)
                assertEquals(a.id,session.currentMediaItem?.mediaId)
                assertEquals(listOf(a.id,outside.id),ids())
                assertTrue(abs(session.currentPosition-4_200)<200)
            }
            tap(a)
            assertStable(::assertOriginalPausedQueue)
            compose.runOnIdle{
                // A stale row may have lost its locator while the current MediaItem still works.
                // A different unavailable row must not start another same-id alias either.
                playback.selectSpectrumLibraryTrack(listOf(a.copy(uri=""),b),0)
                playback.selectSpectrumLibraryTrack(listOf(b.copy(uri=" "),b,a),0)
            }
            assertStable(::assertOriginalPausedQueue)

            tap(b)
            waitSession{session.currentMediaItem?.mediaId==b.id&&session.playbackState==Player.STATE_READY}
            assertStable {
                assertFalse(session.playWhenReady)
                assertFalse(session.isPlaying)
                assertEquals(listOf(b.id,a.id),ids())
                assertTrue(session.currentPosition<200)
            }
            compose.runOnIdle{playback.toggle()}
            waitSession{session.currentMediaItem?.mediaId==b.id&&session.isPlaying&&session.currentPosition>125}
            tap(a)
            waitSession{session.currentMediaItem?.mediaId==a.id&&session.isPlaying&&session.currentPosition>125}
            compose.runOnIdle{assertEquals(listOf(a.id,b.id),ids())}
        }finally{
            compose.runOnIdle{
                session.pause()
                if(previous.first.isEmpty())session.clearMediaItems()
                else session.setMediaItems(previous.first,previous.second.coerceIn(previous.first.indices),previous.third)
                MediaController.releaseFuture(future)
                playback.release()
                prefs.edit().apply{
                    keys.forEach{key->when(val value=previousMix[key]){
                        is Int->putInt(key,value)
                        is String->putString(key,value)
                        is Set<*>->putStringSet(key,value.filterIsInstance<String>().toSet())
                        else->remove(key)
                    }}
                }.apply()
            }
            runBlocking{tracks.forEach{store.forgetMetadata(it.id)}}
            directory.deleteRecursively()
        }
    }

    private fun assertStable(check:()->Unit){
        // A no-op is a negative assertion. Let MediaSession commands cross the binder and
        // check throughout the interval, rather than passing on a single pre-event snapshot.
        repeat(5){compose.runOnIdle(check);SystemClock.sleep(80)}
    }

    private fun tone(directory:File,prefix:String,name:String,period:Int):Track {
        val rate=8_000;val count=rate*10
        val data=ByteBuffer.allocate(44+count*2).order(ByteOrder.LITTLE_ENDIAN)
        data.put("RIFF".toByteArray()).putInt(36+count*2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate*2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(count*2)
        repeat(count){data.putShort(if(it%period<period/2)1200 else -1200)}
        val file=File(directory,"$prefix-$name.wav").apply{writeBytes(data.array())}
        return Track(id=file.name,title="$prefix $name",artist="Offline instrumentation",
            uri=Uri.fromFile(file).toString(),durationMs=10_000)
    }
}
