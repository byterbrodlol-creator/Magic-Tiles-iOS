package dev.magictiles.android.settings

import android.content.Context
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** Production private profile and Weekly report; all account replies and listening dates are invented. */
@RunWith(AndroidJUnit4::class)
class ProfileWeeklyDoorwayUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val prefName="profile-weekly-${UUID.randomUUID()}"
    private val look=mutableStateOf(Appearance.Spectrum)
    private val rootBacks=AtomicInteger(0)
    private val dockHidden=AtomicBoolean(false)
    private val pageReads=AtomicInteger(0)
    private val monday=LocalDate.of(2026,1,19)
    private val reader=object:WeeklyReportReader {
        override val version=MutableStateFlow(0)
        override val referenceMonday=monday
        override suspend fun page(requested:LocalDate,today:LocalDate):WeekPage {
            pageReads.incrementAndGet()
            return WeekPage(monday.minusWeeks(3),report(requested),report(requested.minusWeeks(1)))
        }
        override suspend fun report(date:LocalDate)=WeekBuilder(date).apply{
            add(SongSnapshot("synthetic-one","Fictional Track","Example Artist","Fixture Record",240.0),
                100,0,9,180.0,75.0)
        }.build()
    }
    private val visitor=obj("id" to "00000000-0000-4000-8000-000000000022",
        "nickname" to "Fictional Friend","username" to "fixturefriend","relationship" to "friend","presence" to "Offline")
    private fun account(signed:Boolean):AccountClient {
        val owner=obj("id" to UUID.randomUUID().toString(),"nickname" to "Fictional Owner","username" to "fixtureowner",
            "avatar" to "star.fill","revision" to 1)
        val session=obj("id" to UUID.randomUUID().toString(),"access" to "a".repeat(64),"refresh" to "b".repeat(64),
            "accessExpiresMs" to 9_000_000L,"refreshExpiresMs" to 10_000_000L)
        val vault=object:AccountVault{
            var payload=if(signed)obj("profile" to owner,"session" to session)else JSONObject()
            override fun read()=JSONObject(payload.toString())
            override fun write(data:JSONObject){payload=JSONObject(data.toString())}
        }
        val transport=AccountTransport{route,body,_->
            when(route){
                "sync"->obj("profile" to owner)
                "social-snapshot"->obj("people" to JSONArray().put(visitor))
                "public-profile"->{
                    assertEquals(visitor.getString("id"),body.getString("id"))
                    obj("profile" to visitor)
                }
                else->throw AssertionError("Unexpected fixture route: $route")
            }
        }
        return AccountClient.fixture(vault,transport,Dispatchers.Default,{1_000L}).also{runBlocking{it.restoreLocal()}}
    }
    private fun mount(signed:Boolean,reduced:Boolean=true,standalone:Boolean=false){
        val prefs=compose.activity.getSharedPreferences(prefName,Context.MODE_PRIVATE)
        val client=account(signed)
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides look.value) {
                MaterialTheme {
                    BackHandler { rootBacks.incrementAndGet() }
                    if(standalone)ProfileAccountContent({rootBacks.incrementAndGet()},null,prefs,reduced,reader,client)
                    else SettingsContent(client.profile.collectAsState().value,prefs,reduced,{look.value=it},{},
                        onRecapVisibility={dockHidden.set(it)},weeklyReader=reader,profileAccount=client)
                }
            }
        }
    }
    private fun settingsHandle()=compose.onNodeWithTag("weekly.reveal.handle")
    private fun profileHandle()=compose.onNodeWithTag("profile.weekly.handle")
    private fun overlay()=compose.onNodeWithTag("settings.profile.portal")
    private fun label(key:String)=MagicStrings.translate(compose.activity,key)
    private fun labelled(key:String)=compose.onNodeWithText(label(key))
    private fun reportDate(date:LocalDate)=interval(date,compose.activity.resources.configuration.locales[0])
    private fun dateIs(date:LocalDate){compose.onNodeWithContentDescription(label("Choose week")).assert(hasText(reportDate(date)))}
    private fun back(){compose.runOnIdle{compose.activity.onBackPressedDispatcher.onBackPressed()}}
    private fun tick(ms:Long){compose.mainClock.advanceTimeBy(ms);compose.waitForIdle()}
    private fun backFromSettingsRecap(){
        compose.runOnIdle { assertEquals("Unexpected root Back before recap dismissal",0,rootBacks.get()) }
        back()
        compose.runOnIdle { assertEquals("The visible recap, not the root, owns Back",0,rootBacks.get()) }
        settingsHandle().assertContentDescriptionEquals("Open recap").assertIsDisplayed()
        compose.onNodeWithContentDescription("Close recap").assertDoesNotExist()
        compose.runOnIdle { assertFalse("Settings dock must return after recap closes",dockHidden.get()) }
    }
    @After fun deleteFixture(){compose.activity.deleteSharedPreferences(prefName)}

    /** The actual Settings -> Profile route, not a component preview; no real person/login/session. */
    @Test fun guestPortalShowsTheFormBeforeStatsAndReturnsToSettings(){
        mount(signed=false)
        labelled("My profile").performClick()
        labelled("ACCOUNT").assertIsDisplayed()
        // The Settings masthead remains mounted underneath the portal by design.
        val inPortal=hasAnyAncestor(hasTestTag("settings.profile.portal"))
        compose.onNode(hasText("MAGIC TILES / SPECTRUM") and inPortal).assertDoesNotExist()
        compose.onNode(hasText(label("On this device")) and inPortal).assertDoesNotExist()
        profileHandle().assertIsDisplayed()
        compose.onNodeWithTag("profile.guest.tab.login").assertIsSelected()
        compose.onNodeWithTag("profile.guest.username").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("profile.guest.tab.register").performScrollTo().performClick()
        compose.onNodeWithTag("profile.guest.optIn").performScrollTo().assertIsOff()
        compose.onNodeWithTag("profile.guest.submit").assertIsNotEnabled()
        compose.onNodeWithTag("profile.guest.tab.recover").performScrollTo().performClick()
        compose.onNodeWithTag("profile.guest.recovery").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("profile.guest.nickname").assertDoesNotExist()
        back()
        overlay().assertDoesNotExist()
        settingsHandle().assertIsDisplayed()
    }

    @Test fun guestAndSettingsUseOneProductionReportButKeepIndependentSelectedWeeks(){
        mount(signed=false)
        settingsHandle().performClick()
        dateIs(monday)
        compose.onNodeWithContentDescription(label("Previous week")).performClick()
        dateIs(monday.minusWeeks(1))
        backFromSettingsRecap()
        labelled("My profile").performClick()
        labelled("Weekly music statistics").assertIsDisplayed()
        for(theme in Appearance.entries){
            compose.runOnIdle{look.value=theme}
            profileHandle().assertWidthIsEqualTo(148.dp).assertHeightIsEqualTo(48.dp).performClick()
            compose.onNodeWithTag("weekly.reveal.header").assertHeightIsEqualTo(64.dp)
            dateIs(monday)
            compose.onNodeWithContentDescription("Close recap").performClick()
            profileHandle().assertIsDisplayed()
            assertTrue(dockHidden.get()) // Recap closes onto Profile, not Settings.
        }
        back()
        overlay().assertDoesNotExist()
        settingsHandle().performClick()
        dateIs(monday.minusWeeks(1))
        backFromSettingsRecap()
        assertTrue(pageReads.get()>=6)
    }

    @Test fun ios26SettingsBackClosesAfterTheDoorwayIsReenabledWithoutAProfilePortal(){
        mount(signed=false)
        compose.runOnIdle{look.value=Appearance.IOS26}
        settingsHandle().performClick()
        dateIs(monday)
        backFromSettingsRecap()
        labelled("Appearance").performClick()
        settingsHandle().assertDoesNotExist()
        back()
        compose.runOnIdle { assertEquals("Appearance Back belongs to Settings",0,rootBacks.get()) }
        settingsHandle().assertIsDisplayed().performClick()
        dateIs(monday)
        compose.onNodeWithContentDescription("Close recap").performClick()
        settingsHandle().assertContentDescriptionEquals("Open recap").assertIsDisplayed().performClick()
        dateIs(monday)
        backFromSettingsRecap()
    }

    @Test fun signedProfileGestureBackAndPickerEachOwnTheirDismissal(){
        mount(signed=true,reduced=false)
        labelled("My profile").performClick()
        profileHandle().performTouchInput{swipe(center,center+Offset(0f,120.dp.toPx()),durationMillis=400)}
        dateIs(monday)
        compose.onNodeWithContentDescription(label("Choose week")).performClick()
        compose.onNodeWithTag("weekly.picker.title").assertIsDisplayed()
        // Press inside the real Dialog window so the Android dialog handles hardware Back.
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.onNodeWithTag("weekly.picker.title").assertDoesNotExist()
        compose.onNodeWithContentDescription("Close recap").assertIsDisplayed()
        compose.mainClock.autoAdvance=false
        back()
        tick(60)
        back()
        assertEquals(0,rootBacks.get())
        tick(850)
        overlay().assertIsDisplayed()
        profileHandle().assertContentDescriptionEquals("Open recap").assertIsDisplayed()
        compose.onNodeWithContentDescription("Close recap").assertDoesNotExist()
        compose.mainClock.autoAdvance=true
        back()
        overlay().assertDoesNotExist()
        settingsHandle().assertIsDisplayed()
    }

    @Test fun standaloneOwnProfileNeverShowsRecapInEditorOrOnSomeoneElsesPage(){
        mount(signed=true,standalone=true)
        profileHandle().assertIsDisplayed()
        labelled("Edit profile").performScrollTo().performClick()
        profileHandle().assertDoesNotExist()
        assertEquals(0,pageReads.get())
        back()
        labelled("Friends").performScrollTo().performClick()
        compose.waitUntil(5_000){compose.onAllNodesWithText(label("Fictional Friend")).fetchSemanticsNodes(atLeastOneRootRequired=false).isNotEmpty()}
        labelled("Fictional Friend").performScrollTo().performClick()
        compose.waitUntil(5_000){compose.onAllNodesWithText(label("Player profile")).fetchSemanticsNodes(atLeastOneRootRequired=false).isNotEmpty()}
        labelled("Fictional Friend").assertIsDisplayed()
        profileHandle().assertDoesNotExist()
        assertEquals(0,pageReads.get())
        back()
        profileHandle().assertDoesNotExist()
        back()
        labelled("Profile").assertExists()
        // Recover the own-profile doorway by scrolling back to the top, like on iOS.
        labelled("Profile").performScrollTo()
        profileHandle().assertIsDisplayed().performClick()
        dateIs(monday)
        back()
        assertEquals(0,rootBacks.get())
    }
}
