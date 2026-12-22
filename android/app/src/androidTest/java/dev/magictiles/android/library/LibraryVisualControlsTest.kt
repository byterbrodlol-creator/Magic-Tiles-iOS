package dev.magictiles.android.library

import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import java.util.UUID

@RunWith(AndroidJUnit4::class) class LibraryVisualControlsTest {
    @get:Rule val compose=createComposeRule()
    @Test fun spectrumSourceRemainsInteractiveWithStableHeightAndSelection() {
        var activated=-1
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum) {
                var active by remember { mutableIntStateOf(0) }
                SpectrumLibrarySources(active,{index->active=index;activated=index})
            }
        }
        compose.onNodeWithText("Music library").assertIsSelected().assertHeightIsEqualTo(44.dp)
        compose.onNodeWithText("Wave").performClick().assertIsSelected().assertHeightIsEqualTo(46.dp)
        compose.onNodeWithText("Music library").assertIsNotSelected().performClick()
        compose.onNodeWithText("Music library").assertIsSelected().assertHeightIsEqualTo(44.dp)
        compose.runOnIdle{assertEquals(0,activated)}
    }
    @Test fun spectrumSelectionAndArtistPlayExposeTheirOwnClickSemantics() {
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val store=LibraryStore.get(context)
        val seed=UUID.randomUUID().toString().take(6)
        val song=Track(seed,"Local test song $seed","Local test artist $seed",uri="file:///not-opened-$seed.wav")
        val calls=mutableListOf<Pair<String,String>>()
        var selectionEnabled by mutableStateOf(true)
        try {
            runBlocking{store.upsert(listOf(song))}
            compose.setContent{
                val english=remember{Configuration(context.resources.configuration).apply{setLocales(LocaleList(Locale.US))}}
                CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum,LocalConfiguration provides english){
                    MaterialTheme{
                        LibraryScreen(onPlay={rows,i->calls+="Play" to rows[i].id},
                            onSources={error("Must not open a provider")},onEnqueue={_,_->},currentTrackId=null,
                            onSelectSpectrumTrack=if(selectionEnabled){{rows,i->calls+="Select" to rows[i].id}}else null)
                    }
                }
            }
            compose.onNode(hasSetTextAction()).performTextReplacement(song.title)
            compose.waitUntil(5_000){compose.onAllNodesWithText(song.title).fetchSemanticsNodes().isNotEmpty()}
            val trackNode=hasText(song.title) and hasClickAction()
            val selector=compose.onNode(trackNode).assertIsDisplayed()
            assertNull(selector.fetchSemanticsNode().config[SemanticsActions.OnClick].label)
            selector.performClick()
            compose.runOnIdle{selectionEnabled=false}
            assertEquals("Play",selector.fetchSemanticsNode().config[SemanticsActions.OnClick].label)
            selector.performClick()
            compose.runOnIdle{selectionEnabled=true}
            compose.onNodeWithContentDescription("Filter by source").performClick()
            compose.onNodeWithText("Artists").performClick()
            compose.onNode(hasScrollAction()).performScrollToNode(hasText(song.artist))
            compose.onNodeWithText(song.artist).performClick()
            compose.onNode(hasScrollAction()).performScrollToNode(hasText(song.title))
            val explicit=compose.onNode(trackNode).assertIsDisplayed()
            assertEquals("Play",explicit.fetchSemanticsNode().config[SemanticsActions.OnClick].label)
            explicit.performClick()
            compose.runOnIdle{assertEquals(listOf("Select" to song.id,"Play" to song.id,"Play" to song.id),calls)}
        }finally{runBlocking{store.forgetMetadata(song.id)}}
    }
    @Test fun emptyArtistAlbumKeepsReal52PointActionWithoutCallingProviders() {
        var pressed=0
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum) {
                Column(Modifier.fillMaxWidth().height(220.dp)) {
                    ArtistAlbumVisualTitle("Unlisted fixture album","Spectrum QA")
                    ArtistGetAll(enabled=true,onClick={pressed++},label="Get All")
                }
            }
        }
        compose.onNodeWithText("Unlisted fixture album").assertIsDisplayed()
        compose.onNodeWithText("GET ALL").assertHeightIsEqualTo(52.dp).performClick()
        compose.runOnIdle{assertEquals(1,pressed)}
    }
    @Test fun waveCloseDisablesTheRetainedLayerBeforeTheNative180msExitCompletes() {
        var open by mutableStateOf(false)
        val activity=mutableListOf<Boolean>()
        var disposed=0
        compose.mainClock.autoAdvance=false
        compose.setContent {
            SpectrumWaveTransition(open,reduced=false,standard={androidx.compose.material3.Text("Local collection")}){active->
                SideEffect{activity.add(active)}
                DisposableEffect(Unit){onDispose{disposed++}}
                androidx.compose.material3.Text("Prepared Wave")
            }
        }
        compose.runOnIdle{open=true}
        compose.mainClock.advanceTimeBy(450)
        compose.runOnIdle{assertEquals(true,activity.last());assertEquals(0,disposed);open=false}
        compose.mainClock.advanceTimeBy(32)
        compose.runOnIdle{assertEquals(false,activity.last());assertEquals(0,disposed)}
        compose.mainClock.advanceTimeBy(220)
        compose.runOnIdle{assertEquals(1,disposed)}
    }
}
