package dev.magictiles.android

import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.game.SavedGameLook
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.Assume.assumeTrue
import java.io.File
import java.util.Locale

/** Renders the production onboarding scene with offline, deterministic data, never a provider or a personal profile. */
class IntroductionParityTest {
    @get:Rule val rule=createComposeRule()
    private val saved=mutableMapOf<String,String>()
    private var done:Boolean?=null
    private var opened=0
    private fun fixture(motionOff:Boolean=true,userTheme:Boolean=false){
        val candidates=if(userTheme) listOf(SavedGameLook("123","Свой цвет",GameLooks.resolve("Glass",emptyList()))) else emptyList()
        rule.setContent{
            var language by remember{mutableStateOf("ru")}
            val cfg=LocalConfiguration.current
            val localized=remember(cfg,language){Configuration(cfg).apply{setLocale(Locale.forLanguageTag(language))}}
            CompositionLocalProvider(LocalConfiguration provides localized){
                MaterialTheme{
                    IntroScene(language,{language=it},{opened++},{done=it},null,true,"Adaptive","Spectrum","Classic",
                        candidates,motionOff){key,value->saved[key]=value}
                }
            }
        }
    }
    private fun tag(id:String)=rule.onNodeWithTag("intro."+id,useUnmergedTree=true)
    private fun next(){tag("next").performClick();rule.waitForIdle()}
    private fun onPage(name:String){tag("page."+name).assertIsDisplayed()}
    @Test fun allSevenRoutesControlsCustomThemeAndFinish(){
        fixture(userTheme=true)
        onPage("language");tag("lang.ru").assertIsSelected()
        tag("lang.en").performClick(); tag("lang.en").assertIsSelected()
        tag("lang.ru").performClick(); next()
        onPage("welcome");tag("emblem").assertHeightIsEqualTo(148.dp)
        tag("back").assertWidthIsEqualTo(52.dp).assertHeightIsEqualTo(52.dp)
        next();onPage("account")
        next();onPage("profile")
        next();onPage("engine")
        tag("engine.Phonon").performScrollTo().performClick().assertIsSelected()
        rule.runOnIdle{assertEquals("Phonon",saved["engine"])}
        next();onPage("appearance")
        tag("styles").assertHeightIsEqualTo(52.dp)
        rule.onNodeWithText("Legacy").performScrollTo().performClick()
        tag("theme.Custom:123").performScrollTo().performClick().assertIsSelected()
        tag("theme.Minimal").assertIsNotSelected()
        tag("preview").performScrollTo().assertIsDisplayed()
        rule.runOnIdle{assertEquals("Custom:123",saved["theme"]);assertEquals("Legacy",saved["style"])}
        next();onPage("ready")
        tag("tips").performScrollTo().assertIsOn().performClick().assertIsOff()
        tag("back").performClick();onPage("appearance");tag("theme.Custom:123").assertIsSelected()
        next();next()
        rule.runOnIdle{assertEquals(false,done);assertEquals(0,opened)}
    }
    @Test fun skipHasNoImplicitTipsOrAccountOptIn(){
        fixture();tag("skip").performClick()
        rule.runOnIdle{assertEquals(false,done);assertEquals(0,opened);assertTrue(saved.isEmpty())}
    }
    @Test fun languageConfirmationLocksDuplicateActionsThenNavigates(){
        rule.mainClock.autoAdvance=false
        fixture(motionOff=false)
        rule.mainClock.advanceTimeByFrame()
        tag("next").performClick()
        rule.mainClock.advanceTimeBy(150)
        onPage("language");tag("skip").assertIsNotEnabled();tag("next").assertIsNotEnabled();tag("lang.en").assertIsNotEnabled()
        rule.mainClock.advanceTimeBy(1100);rule.waitForIdle()
        onPage("welcome");tag("skip").assertIsEnabled();tag("back").performClick()
        rule.mainClock.advanceTimeBy(500);rule.waitForIdle();onPage("language")
    }
    /** Optional real Android compositor output. Never manufacture screenshots on a desktop. */
    @Test fun captureAllSevenRussianPages(){
        assumeTrue(InstrumentationRegistry.getArguments().getString("introCapture")=="1")
        fixture()
        val out=File(InstrumentationRegistry.getInstrumentation().targetContext.filesDir,"intro-parity-ru")
        check(out.mkdirs() || out.isDirectory)
        introSteps.forEachIndexed{i,name->
            onPage(name)
            val root=rule.onRoot(useUnmergedTree=true)
            fun capture(file:String){
                val bitmap=root.captureToImage().asAndroidBitmap()
                File(out,file).outputStream().use{assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG,100,it))}
            }
            capture("${i+1}-$name.png")
            if(name=="appearance"){
                tag("preview").performScrollTo().assertIsDisplayed()
                capture("6-appearance-preview.png")
            }
            if(i<introSteps.lastIndex)next()
        }
        assertEquals(0,opened);assertNull(done)
    }
}
