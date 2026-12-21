package dev.magictiles.android.library

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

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
