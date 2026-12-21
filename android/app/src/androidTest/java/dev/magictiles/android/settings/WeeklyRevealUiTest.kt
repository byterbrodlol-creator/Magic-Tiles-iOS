package dev.magictiles.android.settings

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.json.JSONObject
import kotlinx.coroutines.flow.MutableStateFlow
import java.time.LocalDate
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** Directly mounts production SettingsContent; no Music Library data or account access is needed. */
@RunWith(AndroidJUnit4::class)
class WeeklyRevealUiTest {
    @get:Rule val compose=createAndroidComposeRule<ComponentActivity>()
    private val prefName="recap-ui-fixture-${UUID.randomUUID()}"
    private val theme=mutableStateOf(Appearance.Spectrum)
    private val behindRecap=AtomicInteger(0)
    private val dockHidden=AtomicBoolean(false)

    private fun content(systemReduceMotion:Boolean=false){
        val preferences=compose.activity.getSharedPreferences(prefName,Context.MODE_PRIVATE)
        assertTrue(preferences.edit().putBoolean("weeklyMotion",true).commit())
        val invented=JSONObject().put("nickname","Synthetic avatar").put("avatar","star.fill")
        val fictionalHistory=object:WeeklyReportReader{
            override val version=MutableStateFlow(0)
            override suspend fun page(requested:LocalDate,today:LocalDate)=WeekPage(today,report(today),report(today.minusWeeks(1)))
            override suspend fun report(date:LocalDate)=WeekBuilder(date).build()
        }
        compose.setContent {
            CompositionLocalProvider(LocalAppearance provides theme.value) {
                MaterialTheme {
                    BackHandler { behindRecap.incrementAndGet() }
                    SettingsContent(invented,preferences,systemReduceMotion,{theme.value=it},{},
                        onRecapVisibility={dockHidden.set(it)},weeklyReader=fictionalHistory)
                }
            }
        }
        compose.onNodeWithTag("weekly.reveal.handle").assertIsDisplayed()
    }
    private fun handle()=compose.onNodeWithTag("weekly.reveal.handle",useUnmergedTree=true)
    private fun bannerAvatar()=compose.onNodeWithTag("weekly.reveal.avatar.banner",useUnmergedTree=true)
    private fun movingAvatar()=compose.onNodeWithTag("weekly.reveal.avatar.moving",useUnmergedTree=true)
    private fun back(){compose.runOnIdle{compose.activity.onBackPressedDispatcher.onBackPressed()}}
    private fun tick(ms:Long){compose.mainClock.advanceTimeBy(ms);compose.waitForIdle()}

    @After fun removeFixture(){compose.activity.deleteSharedPreferences(prefName)}

    @Test fun backRemainsOwnedThroughOpeningAndClosingInEveryTheme(){
        content()
        for((i,look) in Appearance.entries.withIndex()){
            compose.runOnIdle{theme.value=look}
            compose.waitForIdle()
            val avatarBounds=bannerAvatar().getUnclippedBoundsInRoot()
            compose.mainClock.autoAdvance=false
            handle().assertContentDescriptionEquals("Open recap").performClick()
            tick(135)
            assertTrue(dockHidden.get())
            movingAvatar().assertExists()
            back()
            tick(48)
            back()
            assertEquals(i,behindRecap.get())
            assertTrue(dockHidden.get())
            tick(1100)
            handle().assertContentDescriptionEquals("Open recap").assertIsDisplayed()
            movingAvatar().assertDoesNotExist()
            assertEquals(avatarBounds,bannerAvatar().getUnclippedBoundsInRoot())
            assertFalse(dockHidden.get())
            back()
            assertEquals(i+1,behindRecap.get())
            compose.mainClock.autoAdvance=true
        }
    }

    @Test fun aDragCanOpenAndAnInterruptedCloseCanReturnToTheSameReport(){
        content()
        compose.runOnIdle{theme.value=Appearance.IOS26}
        compose.waitForIdle()
        handle().performTouchInput{
            val travel=115.dp.toPx()
            swipe(start=center,end=center+Offset(0f,travel),durationMillis=400)
        }
        compose.onNodeWithContentDescription("Close recap").assertIsDisplayed()
        assertTrue(dockHidden.get())
        compose.mainClock.autoAdvance=false
        handle().performClick()
        tick(85)
        handle().assertContentDescriptionEquals("Open recap").performClick()
        tick(1100)
        compose.onNodeWithContentDescription("Close recap").assertIsDisplayed()
        assertTrue(dockHidden.get())
        // The header control and hardware Back share the same close intent.
        compose.onNodeWithContentDescription("Close recap").performClick()
        tick(1100)
        handle().assertContentDescriptionEquals("Open recap")
        movingAvatar().assertDoesNotExist()
        assertFalse(dockHidden.get())
        assertEquals(0,behindRecap.get())
    }

    @Test fun systemReducedMotionStillHasUsableOpenAndBackActions(){
        content(systemReduceMotion=true)
        handle().performClick()
        compose.onNodeWithContentDescription("Close recap").assertIsDisplayed()
        back()
        handle().assertContentDescriptionEquals("Open recap").assertIsDisplayed()
        assertFalse(dockHidden.get())
        assertEquals(0,behindRecap.get())
    }
    @Test fun appearanceLabelsKeepTheSameFramesAsTheMarkerChangesLook(){
        content(systemReduceMotion=true)
        fun slot(i:Int)=compose.onNodeWithTag("music.appearance.$i",useUnmergedTree=true)
        val frame=(0..2).map{slot(it).getUnclippedBoundsInRoot()}
        repeat(3){i->
            slot(i).performClick().assertIsSelected()
            repeat(3){j->
                slot(j).assertHeightIsEqualTo(44.dp)
                assertEquals(frame[j],slot(j).getUnclippedBoundsInRoot())
            }
            handle().assertWidthIsEqualTo(148.dp).assertHeightIsEqualTo(48.dp)
        }
        handle().performClick()
        compose.onNodeWithTag("weekly.reveal.header").assertHeightIsEqualTo(64.dp)
    }
}
