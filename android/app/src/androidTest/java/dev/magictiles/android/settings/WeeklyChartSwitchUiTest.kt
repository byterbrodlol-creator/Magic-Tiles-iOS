package dev.magictiles.android.settings

import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import kotlin.math.abs

/** Synthetic control: no account, player or history store. Check the real painted marker's bounds too. */
@RunWith(AndroidJUnit4::class)
class WeeklyChartSwitchUiTest {
    @get:Rule val compose=createComposeRule()
    private fun exercise(appearance:Appearance,lang:String,small:Boolean) {
        val locale=Locale.forLanguageTag(lang)
        compose.setContent {
            val cfg=Configuration(LocalConfiguration.current).apply {setLocales(LocaleList(locale))}
            CompositionLocalProvider(LocalConfiguration provides cfg,LocalAppearance provides appearance){
                var mode by remember{mutableIntStateOf(1)}
                WeeklyChartSwitch(mode,small=small,motion=false){mode=it}
            }
        }
        val nodes=(0..2).map{compose.onNodeWithTag("weekly.chart.mode.$it",true)}
        val marker=compose.onNodeWithTag("weekly.chart.marker",true)
        val frame=compose.onNodeWithTag("weekly.chart.mode").fetchSemanticsNode().boundsInRoot
        nodes[1].assertIsSelected()
        assertTrue(abs(marker.fetchSemanticsNode().boundsInRoot.center.x-frame.center.x)<=1f)
        val labels=nodes.map{it.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.ContentDescription].single()}
        assertEquals(3,labels.distinct().size)
        if(lang=="ru")assertTrue(labels.all{it.any{ch->ch in 'А'..'я'}})
        for(i in listOf(2,0,1)){
            val before=nodes[i].fetchSemanticsNode().boundsInRoot
            nodes[i].performTouchInput{click(center)}
            nodes[i].assertIsSelected();nodes[(i+1)%3].assertIsNotSelected()
            val after=nodes[i].fetchSemanticsNode().boundsInRoot;val track=marker.fetchSemanticsNode().boundsInRoot
            assertEquals(before,after)
            assertTrue(abs(track.center.x-after.center.x)<=1.5f)
        }
    }
    @Test fun spectrumRussianCompact()=exercise(Appearance.Spectrum,"ru",true)
    @Test fun classicEnglishRegular()=exercise(Appearance.IOS18,"en",false)
    @Test fun liquidRussianRegular()=exercise(Appearance.IOS26,"ru",false)
}
