package dev.magictiles.android.game

import android.content.Context
import android.content.res.Configuration
import android.os.LocaleList
import java.util.Locale
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class RhythmLyricSettingsUiTest {
    @get:Rule val compose=createComposeRule()
    @Test fun reducedMotionKeepsSelectionsAndPersistsOnlyTheRelevantLyricsControls(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val name="rhythm-lyrics-ui-fixture-${UUID.randomUUID()}"
        val prefs=context.getSharedPreferences(name,Context.MODE_PRIVATE)
        try {
            compose.setContent {
                var enabled by remember{mutableStateOf(false)}
                val config=Configuration(LocalConfiguration.current).apply{setLocales(LocaleList(Locale.US))}
                CompositionLocalProvider(LocalConfiguration provides config){
                    Column(Modifier.verticalScroll(rememberScrollState())){
                        RhythmBackgroundLyricsSettings(prefs,enabled,{enabled=it},Color(0xffdcf8a5),true,"Classic",reduced=true)
                    }
                }
            }
            val wave=compose.onNodeWithTag("rhythm.lyrics.style.Wave")
            wave.assertDoesNotExist()
            compose.onNodeWithText("Background lyrics").performClick()
            wave.assertIsSelected()
            compose.onNodeWithTag("rhythm.lyrics.choice.kinetic").assertDoesNotExist()
            val k=compose.onNodeWithTag("rhythm.lyrics.style.Kinetic")
            k.performScrollTo().performTouchInput{click(center)}
            k.assertIsSelected()
            compose.onNodeWithTag("rhythm.lyrics.choice.cinematic").assertDoesNotExist()
            compose.onNodeWithTag("rhythm.lyrics.choice.letters").performScrollTo().performClick()
            compose.onNodeWithTag("rhythm.lyrics.option.letters.0").performClick()
            assertEquals(0,prefs.getInt(RhythmLyricSettingsModel.letterKey,-1))
            val c=compose.onNodeWithTag("rhythm.lyrics.style.Cinematic")
            c.performScrollTo().performClick()
            c.assertIsSelected();k.assertIsNotSelected()
            compose.onNodeWithTag("rhythm.lyrics.choice.letters").assertDoesNotExist()
            compose.onNodeWithTag("rhythm.lyrics.choice.cinematic").performScrollTo().assertIsDisplayed()
            assertEquals("Cinematic",prefs.getString("lyricStyle",null))
            compose.onNodeWithTag("rhythm.lyrics.opacity").performScrollTo().performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress){it(.197f)}
            assertEquals(.20f,prefs.getFloat("lyricOpacity",0f),.0001f)
        } finally { context.deleteSharedPreferences(name) }
    }
}
