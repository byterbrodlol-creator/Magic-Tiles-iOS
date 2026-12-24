package dev.magictiles.android.game

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.settings.MagicStrings
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Real Compose screenshots only in memory. Uses synthetic palettes and deterministic offline cues. */
@RunWith(AndroidJUnit4::class)
class GameAppearancePreviewsTest {
    @get:Rule val compose=createComposeRule()

    @Test fun tilesCanSelectWithoutChangingRowBoundsAndStudioCallbackRemainsDistinct(){
        var look by mutableStateOf("Classic")
        var studio=false
        compose.setContent {
            Column(Modifier.width(360.dp).verticalScroll(rememberScrollState())){
                GameTileThemeSettings(look,emptyList(),Color.Cyan,true,{look=it},{studio=true})
            }
        }
        val classic=compose.onNodeWithTag("rhythm.tile-theme.Classic",useUnmergedTree=true)
        val glass=compose.onNodeWithTag("rhythm.tile-theme.Glass",useUnmergedTree=true)
        classic.assertIsSelected()
        val before=glass.fetchSemanticsNode().boundsInRoot
        glass.performClick().assertIsSelected()
        classic.assertIsNotSelected()
        val after=glass.fetchSemanticsNode().boundsInRoot
        assertEquals(before.width,after.width,1f);assertEquals(before.height,after.height,1f)
        compose.onNodeWithTag("rhythm.theme-studio").performScrollTo().performClick()
        compose.runOnIdle{assertEquals("Glass",look);assertTrue(studio)}
    }

    @Test fun previewRendersRealThreeNotesAndRestingBoard(){
        val p=GameLooks.settingsPalette("Classic",emptyList())
        val palette=GamePalette(p.stops.mapIndexed{index,list->when(index){
            5->listOf(Color.Black,Color.Black)
            8->listOf(Color.Green,Color.Green)
            9->listOf(Color.Blue,Color.Blue)
            11->listOf(Color.Red,Color.Red)
            else->list
        }})
        compose.setContent {
            Box(Modifier.size(184.dp,160.dp).testTag("studio canvas")){
                GameThemePalettePreview(palette,true,Modifier.fillMaxSize())
            }
        }
        val image=compose.onNodeWithTag("studio canvas").captureToImage().toPixelMap()
        fun sample(x:Float,y:Float)=image[(image.width*x).toInt(),(image.height*y).toInt()].toArgb()
        assertEquals(Color.Red.toArgb(),sample(.12f,.55f));assertEquals(Color.Green.toArgb(),sample(.37f,.55f))
        assertEquals(Color.Blue.toArgb(),sample(.62f,.55f));assertEquals(Color.Black.toArgb(),sample(.87f,.55f))
    }

    @Test fun motionMixLeavesNoLegacyLayerInReducedModeAndAllStillPresetsRender(){
        val p=GameLooks.settingsPalette("Glass",emptyList())
        var kind by mutableStateOf("Motion Mix")
        var reduced by mutableStateOf(true)
        compose.setContent {
            Box(Modifier.size(133.dp,78.dp).background(Color.Black).testTag("settings backdrop")){
                GameBackdropPreview("Glass",p,kind,{9.4},reduced=reduced,modifier=Modifier.fillMaxSize())
            }
        }
        fun hash():Int{
            val m=compose.onNodeWithTag("settings backdrop").captureToImage().toPixelMap()
            var h=0
            for(y in 0 until m.height step 2)for(x in 0 until m.width step 2)h=31*h+m[x,y].toArgb()
            return h
        }
        val onlyGradient=hash()
        compose.runOnIdle{reduced=false}
        assertNotEquals(onlyGradient,hash())
        val observed=mutableSetOf<Int>()
        for(name in GameAppearancePreviewRules.presets){
            compose.runOnIdle{kind=name}
            observed+=hash()
        }
        assertEquals(8,observed.size)
    }

    @Test fun clipFollowsRealScrollViewportWithoutChangingPreviewGeometry(){
        val observed=mutableListOf<Boolean>()
        compose.setContent {
            Column(Modifier.width(180.dp).height(110.dp).verticalScroll(rememberScrollState())){
                Spacer(Modifier.size(180.dp,220.dp).testTag("above preview"))
                Box(Modifier.size(100.dp,78.dp).testTag("preview visibility")
                    .observeAppearanceViewport{if(observed.lastOrNull()!=it)observed+=it})
                Spacer(Modifier.size(180.dp,220.dp))
                Box(Modifier.size(100.dp,20.dp).testTag("below preview"))
            }
        }
        compose.runOnIdle{assertEquals(false,observed.last())}
        compose.onNodeWithTag("preview visibility").performScrollTo().assertIsDisplayed()
        compose.runOnIdle{assertEquals(true,observed.last())}
        compose.onNodeWithTag("below preview").performScrollTo()
        compose.runOnIdle{assertEquals(false,observed.last())}
    }

    @Test fun draftAllThirteenGroupsAndSaveOnlyWithoutApply(){
        val p=GameLooks.settingsPalette("Neon",emptyList())
        val original=GameLooks.studioRecord("Fixture",p)
        var saved:Pair<SavedGameLook,Boolean>?=null
        compose.setContent { ThemeDraftSheet(original,true,true,{}){record,apply->saved=record to apply} }
        repeat(13){i->compose.onNodeWithTag("rhythm.theme.group."+i,useUnmergedTree=true).assertExists()}
        compose.onNodeWithTag("rhythm.theme.group.11").performScrollTo().performClick()
        compose.onNodeWithTag("rhythm.theme.stop.11.0").performScrollTo().performClick()
        val close=MagicStrings.translate(InstrumentationRegistry.getInstrumentation().targetContext,"Close")
        compose.onNodeWithContentDescription(close,useUnmergedTree=true).performClick()
        compose.onNodeWithTag("rhythm.theme.save-only").performScrollTo().performClick()
        compose.runOnIdle{assertEquals(original to false,saved)}
    }
}
