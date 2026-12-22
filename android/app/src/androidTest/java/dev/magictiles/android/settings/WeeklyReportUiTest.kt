package dev.magictiles.android.settings

import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import java.io.ByteArrayOutputStream
import android.graphics.BitmapFactory
import java.util.zip.CRC32
import android.os.LocaleList
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate
import java.util.Locale

/** Invented recordings only. Exercises production report composables with no accounts, playback or providers. */
@RunWith(AndroidJUnit4::class)
class WeeklyReportUiTest {
    @get:Rule val compose=createComposeRule()
    private val monday=LocalDate.of(2026,1,5)
    private val a=SongSnapshot("scene-a","Artificial Tone A","Synthetic Orchestra","Generated Album",600.0)
    private val b=a.copy(id="scene-b",title="Artificial Tone B",fingerprint="scene-b")
    private val week=WeekBuilder(monday).apply{
        add(a,1,2,14,240.0,40.0)
        add(a,1,3,14,60.0,50.0)
        add(b,2,0,9,180.0,75.0)
        skip(a,6.0);skip(a,12.0);skip(b,18.0)
    }.build()
    private val previous=WeekBuilder(monday.minusWeeks(1)).apply{
        add(b,1,2,14,180.0,30.0);add(a,2,1,14,60.0,10.0)
    }.build()

    private fun fixture(appearance:Appearance,compare:MutableState<Boolean>,hours:MutableState<Boolean> = mutableStateOf(false)){
        compose.setContent {
            val configuration=Configuration(LocalConfiguration.current).apply{setLocales(LocaleList(Locale.ENGLISH))}
            CompositionLocalProvider(LocalAppearance provides appearance,LocalConfiguration provides configuration) {
                MaterialTheme {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())){
                        WeeklyReportContent(week,previous,compare.value,hours.value,false,emptyMap(),{}, {})
                    }
                }
            }
        }
    }
    private fun tag(value:String)=compose.onNodeWithTag(value,useUnmergedTree=true)
    private fun merged(value:String)=compose.onNodeWithTag(value)
    @Test fun spectrumComparisonUpdatesTicketTableAndRankMovement(){
        val compare=mutableStateOf(true)
        fixture(Appearance.Spectrum,compare)
        tag("weekly.ticket.delta").assertTextContains("+100%",substring=true)
        merged("weekly.day.selected").assertTextContains("Wednesday")
        compose.onNodeWithContentDescription("Daily table").performScrollTo().performClick()
        tag("weekly.table.delta.2").assertTextContains("+1 min")
        tag("weekly.rank.movement.0").performScrollTo().assertTextContains("↑1")
        compose.runOnIdle{compare.value=false}
        tag("weekly.ticket.delta").assertDoesNotExist()
        tag("weekly.table.delta.header").assertDoesNotExist()
        tag("weekly.rank.movement.0").assertDoesNotExist()
        tag("weekly.ticket.trackCount").performScrollTo().assertTextContains("2 tracks",substring=true)
    }
    @Test fun classicShowsBothRankNumbersPeakAndWeightedSkipDetails(){
        fixture(Appearance.IOS18,mutableStateOf(true))
        tag("weekly.rank.0").performScrollTo().performClick()
        tag("weekly.rank.plays.0").assertTextContains("1")
        tag("weekly.rank.time.0").assertTextContains("5 min")
        tag("weekly.rank.details.days").performScrollTo().assertIsDisplayed()
        merged("weekly.heat.peak").performScrollTo().assertTextContains("14:00–15:00",substring=true)
        tag("weekly.skips.disclosure").performScrollTo().performClick()
        merged("weekly.skips.completion").performScrollTo().assertTextContains("63%")
        merged("weekly.skips.total").assertTextContains("3")
        merged("weekly.skips.fastest").assertTextContains("6.0 s")
        merged("weekly.skips.average").assertTextContains("12.0 s")
        compose.onNodeWithText("Most skipped").performScrollTo().performClick()
        tag("weekly.skips.row.0").performScrollTo().assert(hasContentDescription("Artificial Tone A, Synthetic Orchestra, Skipped 2 times",substring=true))
    }
    @Test fun liquidHourAndDaySelectionsHaveIndependentStableState(){
        fixture(Appearance.IOS26,mutableStateOf(false))
        tag("weekly.day.ring.0").performScrollTo().performClick()
        merged("weekly.day.selected").assertTextContains("Monday")
        compose.onNodeWithContentDescription("Chart").performScrollTo().performClick()
        merged("weekly.day.selected").assertTextContains("Monday")
        tag("weekly.graph.legend").assertDoesNotExist()
        val heat=tag("weekly.heatmap").performScrollTo()
        heat.assert(hasStateDescription("Wednesday · 14:00–15:00, 4 min"))
        val increment=heat.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.CustomActions].first{it.label=="+1 h"}
        compose.runOnIdle{assertTrue(increment.action())}
        heat.assert(hasStateDescription("Wednesday · 15:00–16:00, 0 min"))
    }
    @Test fun allFiveCleanPostersEncodeAtTheRequiredDimensions(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val checksums=mutableSetOf<Long>()
        repeat(5){i->
            val poster=renderPoster(context,week,i,Appearance.IOS26,null)
            try {
                assertEquals(1080,poster.width);assertEquals(1920,poster.height)
                val png=ByteArrayOutputStream().use{assertTrue(poster.compress(Bitmap.CompressFormat.PNG,100,it));it.toByteArray()}
                val options=BitmapFactory.Options().apply{inJustDecodeBounds=true}
                BitmapFactory.decodeByteArray(png,0,png.size,options)
                assertEquals(1080,options.outWidth);assertEquals(1920,options.outHeight)
                checksums+=CRC32().apply{update(png)}.value
            }finally{poster.recycle()}
        }
        assertEquals(5,checksums.size)
    }
}
