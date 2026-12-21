package dev.magictiles.android

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Appearance
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class SpectrumModeShellUiTest {
    @get:Rule val rule=createComposeRule()

    @Test fun swiftMarkerAndTabFramesStayFixed(){
        rule.setContent {
            MaterialTheme {SpectrumModeDock(false,1,Color.Cyan,true,true,{},{})}
        }
        rule.onNodeWithTag("spectrum.mode.marker",useUnmergedTree=true).assertHeightIsEqualTo(50.dp)
        repeat(3){rule.onNodeWithTag("spectrum.mode.tab.$it",useUnmergedTree=true).assertHeightIsEqualTo(62.dp)}
    }

    @Test fun leavingAndReturningKeepsSceneIdentityButHidesTheInactiveView() {
        val games=AtomicInteger()
        val music=AtomicInteger()
        rule.setContent {
            var active by remember{mutableStateOf(false)}
            MaterialTheme {
                SpectrumModeHost(active,1,1,Color.Cyan,Appearance.Spectrum,true,true,true,0f,true,
                    onMode={active=it},onGameTab={},onMusicTab={},game={open->
                        DisposableEffect(Unit){games.incrementAndGet();onDispose{}}
                        Box(Modifier.fillMaxSize().testTag("fixture.game.opens.music").clickable(onClick=open))
                    },player={close->
                        DisposableEffect(Unit){music.incrementAndGet();onDispose{}}
                        Box(Modifier.fillMaxSize().testTag("fixture.music.closes").clickable(onClick=close))
                    })
            }
        }
        rule.onNodeWithTag("fixture.game.opens.music").assertExists().performClick()
        rule.onNodeWithTag("fixture.music.closes").assertExists().performClick()
        rule.onNodeWithTag("fixture.music.closes").assertDoesNotExist()
        rule.onNodeWithTag("fixture.game.opens.music").assertExists().performClick()
        rule.onNodeWithTag("fixture.music.closes").assertExists()
        assertEquals(1,games.get())
        assertEquals(1,music.get())
    }
}
