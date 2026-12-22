package dev.magictiles.android.game

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.settings.MagicStrings
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Local synthetic fixture only; no track, audio, preference, network or platform action. */
@RunWith(AndroidJUnit4::class)
class GameSettingsNavigationTest {
    @get:Rule val compose=createComposeRule()
    @Test fun gameplayRouteKeepsLocalEngineSelectionAndDockBounds(){
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        fun l(value:String)=MagicStrings.translate(ctx,value)
        var page by mutableStateOf(GameSettingsPage.Home)
        var engine by mutableStateOf("Adaptive")
        var enabled by mutableStateOf(true)
        val choices=mutableListOf<String>()
        compose.setContent {
            Column(Modifier.fillMaxSize()){
                Box(Modifier.weight(1f).fillMaxWidth().testTag("game settings viewport")){
                    GameSettingsNavigation(page,true,Color.Black,Color.Cyan,engine,{page=it}){dest->
                        if(dest==GameSettingsPage.Gameplay)GameSettingsSection("Chart engine",true){
                            GameEngineArtCards(listOf("Adaptive","Phonon"),engine,enabled,true,Color.Cyan,reduced=true){engine=it;choices+=it}
                        }
                    }
                }
                Spacer(Modifier.fillMaxWidth().height(62.dp).testTag("local fixture dock"))
            }
        }
        compose.onNodeWithContentDescription(l("Gameplay")).performClick()
        compose.onNodeWithContentDescription(l("Adaptive")).assertIsSelected()
        compose.onNodeWithContentDescription(l("Phonon")).performClick()
        compose.onNodeWithContentDescription(l("Phonon")).assertIsSelected()
        compose.onNodeWithContentDescription(l("Adaptive")).assertIsNotSelected()
        compose.runOnIdle{assertEquals(listOf("Phonon"),choices);enabled=false}
        compose.onNodeWithContentDescription(l("Adaptive")).assertIsNotEnabled()
        assertTrue(compose.onNodeWithTag("game settings viewport").fetchSemanticsNode().boundsInRoot.bottom<=
            compose.onNodeWithTag("local fixture dock").fetchSemanticsNode().boundsInRoot.top)
        compose.onNodeWithContentDescription(l("Back")).performClick()
        compose.onNodeWithContentDescription(l("Appearance")).assertIsDisplayed()
    }
    @Test fun reduceMotionDisablesSweep(){
        assertNull(GameSettingsVisualSpec.shine(.5f,true))
        assertEquals(0f,GameSettingsVisualSpec.shine(.5f,false)!!,0f)
        assertEquals(112,GameSettingsVisualSpec.artworkMax)
    }
}
