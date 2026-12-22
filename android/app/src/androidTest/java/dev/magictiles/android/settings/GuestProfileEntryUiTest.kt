package dev.magictiles.android.settings

import android.content.res.Configuration
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.junit.Rule
import org.junit.Test
import org.junit.Assert.*
import java.util.Locale

/** Anonymous component only; no credential leaves test memory, no AccountClient, store or provider. */
class GuestProfileEntryUiTest {
    @get:Rule val compose=createComposeRule()
    private fun node(s:String)=compose.onNodeWithTag("profile.guest."+s)
    private fun fixture(editorial:Boolean,reduced:Boolean=true,submit:(GuestFlow,String,String,String,String,Boolean)->Unit={_,_,_,_,_,_->}){
        compose.setContent {
            val ru=Configuration(LocalContext.current.resources.configuration).apply{setLocale(Locale.forLanguageTag("ru"))}
            CompositionLocalProvider(LocalConfiguration provides ru){
                GuestProfileEntry(editorial,Color(0xffcceda9),Color.DarkGray,false,reduced,submit=submit)
            }
        }
    }
    @Test fun russianGuestHasSourceKeysAndThreeNativeModes(){
        fixture(true)
        node("tab.login").assertTextContains("Войти").assertIsSelected().assertHeightIsEqualTo(52.dp)
        node("tab.register").assertTextContains("Создать аккаунт")
        node("tab.recover").assertTextContains("Восстановить доступ")
        node("submit").assertIsNotEnabled().assertHeightIsEqualTo(52.dp)
        node("username").performTextInput("fixture");node("password").performTextInput("sample")
        node("submit").assertIsEnabled()
        node("tab.register").performClick();node("submit").assertIsNotEnabled()
        node("nickname").assertExists();node("optIn").assertIsOff();node("recovery").assertDoesNotExist()
        node("tab.recover").performClick();node("nickname").assertDoesNotExist();node("optIn").assertDoesNotExist()
        node("recovery").assertExists();node("username").assertTextContains("fixture")
    }
    @Test fun legacyEntryHasTheSameNonNetworkBehavior(){
        var called=false
        fixture(false){f,u,_,_,_,transfer->called=true;assertEquals(GuestFlow.Register,f);assertEquals("synthetic",u);assertFalse(transfer)}
        node("tab.register").performClick();node("username").performTextInput("synthetic")
        node("password").performTextInput("onlyatest");node("submit").performClick();node("submit").assertIsNotEnabled()
        compose.runOnIdle{assertTrue(called)}
    }
}
