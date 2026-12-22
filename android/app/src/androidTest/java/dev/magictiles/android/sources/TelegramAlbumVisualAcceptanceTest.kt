package dev.magictiles.android.sources

import android.content.res.Configuration
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import java.util.Locale

/**
 * No TelegramSource, credentials, files, injected provider responses, network or fake visual widgets.
 * This is the app-owned pre-transport presentation slice, not a paired whole-window screenshot.
 */
@OptIn(ExperimentalTestApi::class)
class TelegramAlbumVisualAcceptanceTest {
    @get:Rule val rule=createComposeRule()
    private val artist="Spectrum QA"
    private val sourceOwner="synthetic-owner"
    private val tracks=(1..10).map{i->
        TgAudio(100L+i,200+i,if(i==10)"Through the rain and the city lights" else "Night train $i",
            artist,"fixture-$i",4096,"fixture-$i.wav",60,4L)
    }
    private val card=TgCard("Night Drive",artist,tracks.size,"album",55)
    private val sourceState=TgState(phase="Ready",audios=tracks,connectedBot="FixtureBot",
        collection="https://open.spotify.com/album/0000000000000000000000",card=card)
    private val accent=Color(.835f,.98f,.275f)
    private val plan=requireNotNull(TelegramBatchPlan.create(sourceState,sourceOwner,tracks,false))
    private fun saved(audio:TgAudio)=Track("${audio.message}",audio.title,audio.artist,uri="file:///not-opened/fixture.wav")
    private fun catalogProgress(value:Float)=rule.onNodeWithTag("telegram.batch.progress",useUnmergedTree=true)
        .assert(SemanticsMatcher.expectValue(SemanticsProperties.ProgressBarRangeInfo,ProgressBarRangeInfo(value,0f..1f)))

    private inner class Harness(val initial:TgState=sourceState) {
        var source by mutableStateOf(initial)
        lateinit var worker:TelegramBatch
        lateinit var list:LazyListState
        fun mount(download:suspend(TgAudio)->Track,persist:suspend(List<String>)->Unit={}){
            rule.setContent{
                val scope=rememberCoroutineScope()
                val runner=remember{TelegramBatch(plan,scope,{true},download,persist)}
                val scroll=rememberLazyListState()
                SideEffect{worker=runner;list=scroll}
                val snapshot by runner.state.collectAsState()
                val display=snapshot.takeIf{it.attempt>0L}
                val fraction=telegramFileProgress(runner,display,source,sourceOwner)
                val deviceConfiguration=LocalConfiguration.current
                val fixtureConfiguration=remember(deviceConfiguration){
                    Configuration(deviceConfiguration).apply{setLocale(Locale.US)}
                }
                MaterialTheme{
                    CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum,
                        LocalConfiguration provides fixtureConfiguration){
                        LazyColumn(Modifier.width(360.dp).height(260.dp),state=scroll,
                            verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=30.dp)){
                            telegramCatalogNotice(source.notice)
                            source.card?.let{album->item{TelegramCollectionHeader(album,display?.saved)}}
                            telegramTransferRows(source,display,runner,fraction,accent){_,_->}
                        }
                    }
                }
            }
        }
        fun anchor()=rule.runOnIdle{list.firstVisibleItemIndex to list.firstVisibleItemScrollOffset}
        fun scrollToLast(){
            rule.runOnIdle{list.requestScrollToItem(list.layoutInfo.totalItemsCount-1)}
            frame(340)
        }
    }

    private fun frame(milliseconds:Long){
        rule.mainClock.advanceTimeBy(milliseconds)
        rule.waitForIdle()
    }

    private fun pixels(node:SemanticsNodeInteraction):IntArray{
        val image=node.captureToImage()
        return IntArray(image.width*image.height).also {image.readPixels(it)}
    }

    @Test fun scrolledLastRowHoldsGeometryAndPaintAcrossMissingSampleThenFinishes() {
        val ui=Harness()
        val finishingFile=CompletableDeferred<Unit>()
        val membershipStarted=CompletableDeferred<Unit>()
        val membershipCommitted=CompletableDeferred<Unit>()
        ui.mount(download={audio->
            if(audio==tracks.last())finishingFile.await()
            saved(audio)
        },persist={ids->
            if(ids.size==tracks.size){
                membershipStarted.complete(Unit)
                membershipCommitted.await()
            }
        })
        rule.mainClock.autoAdvance=false
        rule.runOnIdle{assertTrue(ui.worker.start())}
        frame(340)
        rule.runOnIdle{assertEquals(9,ui.worker.state.value.saved);assertTrue(ui.worker.state.value.running)}
        rule.runOnIdle{ui.source=ui.source.copy(fraction=.125f)}
        frame(340)
        catalogProgress((9f+.125f)/10f)
        ui.scrollToLast()
        val row=rule.onNodeWithTag("telegram.batch.row.${tracks.last().message}",useUnmergedTree=true)
        row.assertIsDisplayed()
        val frameBefore=row.getUnclippedBoundsInRoot()
        val scrolledAt=ui.anchor()
        val initialPaint=pixels(row)
        assertTrue("fixture must actually be scrolled",scrolledAt.first>0)
        for(step in 2..7){
            rule.runOnIdle{ui.source=ui.source.copy(fraction=step/8f)}
            frame(100)
            assertEquals(frameBefore,row.getUnclippedBoundsInRoot())
            assertEquals(scrolledAt,ui.anchor())
        }
        frame(340)
        val lastKnown=pixels(row)
        assertFalse("the actual row border must advance during the known samples",initialPaint.contentEquals(lastKnown))
        rule.runOnIdle{
            ui.source=ui.source.copy(fraction=null)
            finishingFile.complete(Unit)
        }
        frame(340)
        rule.runOnIdle{
            assertTrue(membershipStarted.isCompleted)
            assertEquals(9,ui.worker.state.value.saved)
            assertTrue(ui.worker.state.value.running)
        }
        assertEquals(frameBefore,row.getUnclippedBoundsInRoot())
        assertEquals(scrolledAt,ui.anchor())
        assertArrayEquals("the row must not visually rewind while its collection membership is pending",lastKnown,pixels(row))
        rule.runOnIdle{membershipCommitted.complete(Unit)}
        frame(340)
        rule.runOnIdle{assertEquals(TelegramBatchPhase.Saved,ui.worker.state.value.phase)}
        assertEquals(frameBefore,row.getUnclippedBoundsInRoot())
        assertEquals(scrolledAt,ui.anchor())
        rule.runOnIdle{ui.list.requestScrollToItem(0)}
        frame(340)
        catalogProgress(1f)
        rule.onNodeWithTag("telegram.batch.cancel").assertDoesNotExist()
        rule.onNodeWithTag("telegram.batch.retry").assertDoesNotExist()
    }

    @Test fun realCancelAndRetryControlsRetainNineCommitsAndExposeRealTransferFailure() {
        val ui=Harness()
        val lastCalls=AtomicInteger()
        ui.mount(download={audio->
            if(audio==tracks.last())when(lastCalls.incrementAndGet()){
                1->awaitCancellation()
                2->throw IOException("synthetic transfer failure")
            }
            saved(audio)
        })
        rule.runOnIdle{assertTrue(ui.worker.start())}
        rule.waitUntil(5000){lastCalls.get()==1}
        rule.onNodeWithTag("telegram.batch.cancel").assertIsEnabled().performClick()
        rule.waitUntil(5000){ui.worker.state.value.phase==TelegramBatchPhase.Cancelled}
        rule.runOnIdle{
            assertEquals(TelegramBatchPhase.Cancelled,ui.worker.state.value.phase)
            assertEquals(9,ui.worker.state.value.saved)
        }
        catalogProgress(.9f)
        rule.onNodeWithTag("telegram.batch.retry").assertIsEnabled().performClick()
        rule.waitUntil(5000){ui.worker.state.value.phase==TelegramBatchPhase.Partial}
        rule.runOnIdle{
            assertEquals(TelegramBatchPhase.Partial,ui.worker.state.value.phase)
            assertEquals(1,ui.worker.state.value.failed)
        }
        catalogProgress(.9f)
        ui.scrollToLast()
        rule.onNodeWithTag("telegram.batch.retry.${tracks.last().message}").assertIsEnabled().performClick()
        rule.waitUntil(5000){ui.worker.state.value.phase==TelegramBatchPhase.Saved}
        rule.runOnIdle{
            assertEquals(TelegramBatchPhase.Saved,ui.worker.state.value.phase)
            assertEquals(3,lastCalls.get())
        }
    }

    @Test fun emptyAndServiceErrorUseTheActualNoticeWithoutTransportOrFakeBatchActions() {
        val ui=Harness(sourceState.copy(audios=emptyList(),card=null,notice="No inline results"))
        ui.mount(download={error("The notice test must never start a transfer")})
        rule.onNodeWithTag("telegram.catalog.notice").assertTextEquals("No inline results")
        rule.onNodeWithTag("telegram.batch.controls").assertDoesNotExist()
        rule.runOnIdle{ui.source=ui.source.copy(notice="Unable to complete operation")}
        rule.onNodeWithTag("telegram.catalog.notice").assertTextEquals("Unable to complete operation")
        rule.onNodeWithTag("telegram.batch.cancel").assertDoesNotExist()
        rule.onNodeWithTag("telegram.batch.retry").assertDoesNotExist()
        rule.runOnIdle{assertEquals(0L,ui.worker.state.value.attempt)}
    }
}
