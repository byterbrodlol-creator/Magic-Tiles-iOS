package dev.magictiles.android.settings

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** Mounts the production measured portal/toolbar/identity but no live account service or data. */
@RunWith(AndroidJUnit4::class)
class SettingsProfilePortalUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val prefName="native-profile-fixture-${UUID.randomUUID()}"
    private val hidden=AtomicBoolean(false)
    private val parentBack=AtomicInteger(0)
    private fun fixture(appearance:Appearance,reduced:Boolean=false) {
        val prefs=compose.activity.getSharedPreferences(prefName,Context.MODE_PRIVATE)
        val invented=JSONObject().put("id","00000000-0000-4000-8000-000000000022")
            .put("nickname","Generated Profile").put("username","generated").put("createdMs",1706400000000L)
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides appearance) {
                MaterialTheme {
                    BackHandler { parentBack.incrementAndGet() }
                    SettingsContent(invented,prefs,reduced,{},{},onRecapVisibility={hidden.set(it)},
                        profileFixture={binding,close->
                            Column(Modifier.fillMaxSize().background(Color(0xff111310))){
                                EmbeddedProfileToolbar("Profile",binding.editorial,binding.entrance,close)
                                Column(Modifier.fillMaxWidth().padding(20.dp)){
                                    EmbeddedProfileIdentity(invented,binding)
                                }
                            }
                        })
                }
            }
        }
        compose.onNodeWithTag("weekly.reveal.handle").assertExists()
    }
    private fun bannerAvatar()=compose.onNodeWithTag("weekly.reveal.avatar.banner",useUnmergedTree=true)
    private fun hero()=compose.onNodeWithTag("settings.profile.avatar.flight",useUnmergedTree=true)
    private fun destination()=compose.onNodeWithTag("settings.profile.avatar.destination",useUnmergedTree=true)
    private fun portal()=compose.onNodeWithTag("settings.profile.portal",useUnmergedTree=true)
    private fun open(){compose.onNodeWithText(trForTest("My profile")).performClick()}
    private fun trForTest(key:String)=MagicStrings.translate(compose.activity,key)
    private fun back(){compose.runOnIdle{compose.activity.onBackPressedDispatcher.onBackPressed()}}
    private fun tick(ms:Long){compose.mainClock.advanceTimeBy(ms);compose.waitForIdle()}
    @After fun cleanup(){compose.activity.deleteSharedPreferences(prefName)}

    @Test fun flightInterruptsWithoutLeavingSettingsOrMovingTheOriginalBanner(){
        fixture(Appearance.IOS26)
        val source=bannerAvatar().getUnclippedBoundsInRoot()
        compose.mainClock.autoAdvance=false
        open()
        tick(132)
        hero().assertExists()
        assertTrue(hidden.get())
        back()
        tick(74)
        hero().assertExists()
        back()
        assertEquals(0,parentBack.get())
        tick(450)
        portal().assertDoesNotExist()
        hero().assertDoesNotExist()
        assertEquals(source,bannerAvatar().getUnclippedBoundsInRoot())
        assertFalse(hidden.get())
    }

    @Test fun realDestinationOwnsTheAvatarAtRestAndReturnsItOnBack(){
        fixture(Appearance.Spectrum)
        open()
        portal().assertIsDisplayed()
        destination().assertHeightIsEqualTo(112.dp).assertWidthIsEqualTo(112.dp)
        hero().assertDoesNotExist()
        back()
        portal().assertDoesNotExist()
        bannerAvatar().assertIsDisplayed()
        assertEquals(0,parentBack.get())
    }

    @Test fun reduceMotionShowsTheFinalProfileWithoutAnIntermediateAvatar(){
        fixture(Appearance.IOS18,reduced=true)
        open()
        destination().assertIsDisplayed()
        hero().assertDoesNotExist()
        back()
        portal().assertDoesNotExist()
        compose.onNodeWithContentDescription("Open recap").assertIsDisplayed()
        assertFalse(hidden.get())
    }
}
