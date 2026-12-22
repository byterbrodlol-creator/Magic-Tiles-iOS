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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.util.Locale
import java.util.UUID

/** Rendered from app-owned components. All settings are in a fresh local synthetic preference file. */
class SettingsHomeNativeUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val name="settings-home-"+UUID.randomUUID()
    private val prefs get()=compose.activity.getSharedPreferences(name,Context.MODE_PRIVATE)
    private fun tag(s:String)=compose.onNodeWithTag("settings."+s)
    private val accent=Color(0xffcceda9)
    @After fun cleanup(){compose.activity.deleteSharedPreferences(name)}
    @Test fun appleGroupsAndSpectrumMenuUseLocalizedSummariesAndKnownRoutes(){
        val p=prefs
        val apple=mutableStateOf(true)
        var picked:SettingsCategory?=null
        compose.setContent {
            val ru=Configuration(compose.activity.resources.configuration).apply{setLocale(Locale.forLanguageTag("ru"))}
            CompositionLocalProvider(LocalConfiguration provides ru){
                Column(Modifier.verticalScroll(rememberScrollState())){
                    SettingsHomeMenu(p,apple.value,accent,true){picked=it}
                }
            }
        }
        tag("section.Playback").assertExists()
        tag("category.crossfade").performScrollTo().assertTextContains("Выкл.")
        tag("category.performance").assertDoesNotExist()
        compose.runOnIdle{p.edit().putBoolean("crossfade",true).putFloat("crossfadeSeconds",5.5f).apply();apple.value=false}
        tag("category.crossfade").performScrollTo().assertTextContains("5,5 с")
        tag("category.performance").performScrollTo().performClick()
        compose.runOnIdle{assertEquals(SettingsCategory.Performance,picked)}
        tag("category.cloud").performScrollTo().performClick()
        compose.runOnIdle{assertTrue(picked!!.opensSources)}
    }
    @Test fun customToggleSliderAndTimerSupportSemanticsAndRealLocalValues(){
        val p=prefs
        compose.setContent {
            Column(Modifier.verticalScroll(rememberScrollState())){
                SettingsDetailToggle(p,false,accent,true,"startupMusic","Open music player at launch",false)
                SettingsDetailLevel(p,false,accent,true,"volume","Volume",1f)
                val (minutes,set)=rememberSettingsTimer(p)
                SettingsTimerOptions(minutes,false,accent,set)
            }
        }
        tag("toggle.startupMusic").assertHeightIsEqualTo(52.dp).assertIsOff().performClick().assertIsOn()
        tag("slider.volume").performSemanticsAction(SemanticsActions.SetProgress){it(.25f)}
        tag("timer.15").performScrollTo().assertHeightIsEqualTo(44.dp).performClick().assertIsSelected()
        compose.runOnIdle {
            assertTrue(p.getBoolean("startupMusic",false))
            assertEquals(.25f,p.getFloat("volume",0f),.001f)
            assertEquals(15,p.getInt("settingsSleepDisplayPreset",0))
            assertTrue(p.getLong("sleepUntil",0)>System.currentTimeMillis())
        }
        tag("timer.0").performScrollTo().performClick().assertIsSelected()
        compose.runOnIdle{assertEquals(0L,p.getLong("sleepUntil",1))}
    }
}

class SettingsHomeNavigationUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val name="settings-nav-"+UUID.randomUUID()
    @After fun cleanup(){compose.activity.deleteSharedPreferences(name)}
    @Test fun actualSettingsDetailBackRestoresRootAndRoutesCloudToExistingCallback(){
        val p=compose.activity.getSharedPreferences(name,Context.MODE_PRIVATE)
        var sourceOpens=0
        compose.setContent{
            CompositionLocalProvider(LocalAppearance provides Appearance.IOS26){
                SettingsContent(null,p,true,{},onSources={sourceOpens++})
            }
        }
        fun node(tag:String)=compose.onNodeWithTag("settings."+tag)
        node("category.launch").performScrollTo().performClick()
        node("destination.body").assertIsDisplayed()
        node("toggle.startupMusic").assertIsOff().performClick().assertIsOn()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        node("home.sections").assertExists()
        node("category.launch").performScrollTo().assertTextContains(MagicStrings.translate(compose.activity,"Open music player"))
        node("category.cloud").performScrollTo().performClick()
        compose.runOnIdle{assertEquals(1,sourceOpens)}
        node("home.sections").assertExists()
    }
}
