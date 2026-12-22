package dev.magictiles.android.settings

import android.content.Context
import android.content.res.Configuration
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.game.SavedGameLook
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.util.Locale
import java.util.UUID

class MusicAppearanceThemeGridUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val prefName="music-theme-"+UUID.randomUUID()
    private val prefs get()=compose.activity.getSharedPreferences(prefName,Context.MODE_PRIVATE)
    private fun tag(type:String,id:String)=compose.onNodeWithTag("settings.appearance."+type+"."+id,useUnmergedTree=true)
    @After fun cleanup(){compose.activity.deleteSharedPreferences(prefName)}

    @Test fun realAppearanceRoutePresentsThreeColumnsAndKeepsThemeAfterBack(){
        val p=prefs
        compose.setContent {
            val ru=Configuration(compose.activity.resources.configuration).apply{setLocale(Locale.forLanguageTag("ru"))}
            CompositionLocalProvider(LocalConfiguration provides ru,LocalAppearance provides Appearance.Spectrum){
                SettingsContent(null,p,true,{},onSources={fail("no external source")})
            }
        }
        fun open(){compose.onNodeWithText("ОФОРМЛЕНИЕ",ignoreCase=true).performScrollTo().performClick()}
        open()
        val classic=tag("theme","Classic")
        val neon=tag("theme","Neon")
        val glass=tag("theme","Glass")
        val minimal=tag("theme","Minimal")
        classic.performScrollTo().assertIsSelected().assertHeightIsEqualTo(111.dp)
        tag("art","Classic").assertHeightIsEqualTo(70.dp)
        val a=classic.getUnclippedBoundsInRoot()
        val b=neon.getUnclippedBoundsInRoot()
        val c=glass.getUnclippedBoundsInRoot()
        val d=minimal.getUnclippedBoundsInRoot()
        assertEquals(a.top,b.top);assertEquals(a.top,c.top);assertEquals(a.left,d.left);assertTrue(a.bottom<d.top)
        classic.assert(hasAnyDescendant(hasText("Классика")))
        val label=tag("caption","Minimal").getUnclippedBoundsInRoot()
        minimal.performClick().assertIsSelected()
        assertEquals(label,tag("caption","Minimal").getUnclippedBoundsInRoot())
        classic.assertIsNotSelected()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.onNodeWithTag("settings.appearance.themes").assertDoesNotExist()
        open()
        tag("theme","Minimal").performScrollTo().assertIsSelected()
        compose.runOnIdle{assertEquals("Minimal",p.getString(MUSIC_THEME_KEY,null))}
    }
    @Test fun appleHidesSwatchesWhilePreservingChoiceAndMiniProgress(){
        val p=prefs
        val look=mutableStateOf(Appearance.IOS18)
        p.edit().putString(MUSIC_THEME_KEY,"Glass").apply()
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides look.value){
                Column { MusicSettingsAppearance(p,look.value!=Appearance.Spectrum,Color.Cyan,true) }
            }
        }
        compose.onNodeWithTag("settings.appearance.themes").assertDoesNotExist()
        compose.onNodeWithTag("settings.toggle.miniProgress").assertIsOff().performClick().assertIsOn()
        compose.runOnIdle{look.value=Appearance.IOS26}
        compose.onNodeWithTag("settings.appearance.themes").assertDoesNotExist()
        compose.onNodeWithTag("settings.toggle.miniProgress").assertIsOn()
        compose.runOnIdle{look.value=Appearance.Spectrum}
        tag("theme","Glass").assertIsSelected()
        compose.onNodeWithTag("settings.toggle.miniProgress").assertDoesNotExist()
    }
    @Test fun paintOnlyFeedbackAndLongSavedThemeSelectionUseSameBounds(){
        val p=prefs
        val key="Custom:CAFE"
        val custom=SavedGameLook("CAFE","Фиолетовый рассвет с очень длинным именем",GameLooks.resolve("Neon",emptyList()))
        compose.setContent{
            Column(Modifier.verticalScroll(rememberScrollState())){
                MusicAppearanceThemeCards(p,Color.White,false,listOf(custom))
            }
        }
        val tile=tag("theme",key)
        tile.performScrollTo().assertIsNotSelected()
        val before=tile.getUnclippedBoundsInRoot()
        val art=tag("art",key)
        val unpressed=art.captureToImage().toPixelMap()
        val rgb=unpressed[unpressed.width/2,unpressed.height/2].toArgb()
        assertEquals(custom.palette.accent.toArgb(),rgb)
        compose.mainClock.autoAdvance=false
        tile.performTouchInput{down(center)}
        compose.mainClock.advanceTimeBy(180L)
        val pressed=art.captureToImage().toPixelMap()
        assertNotEquals(rgb,pressed[pressed.width/2,pressed.height/2].toArgb())
        assertEquals(before,tile.getUnclippedBoundsInRoot())
        tile.assertIsNotSelected()
        tile.performTouchInput{up()}
        compose.mainClock.autoAdvance=true
        tile.assertIsSelected()
        assertEquals(before,tile.getUnclippedBoundsInRoot())
        assertEquals(key,p.getString(MUSIC_THEME_KEY,null))
    }
}
