package dev.magictiles.android.settings
import org.junit.Assert.*
import org.junit.Test

class SettingsHomeModelTest {
    @Test fun categoriesMatchSectionOrderWithApplePerformanceOmittedAndAndroidLanguagePreserved(){
        for(apple in listOf(false,true)){
            val sections=settingsSections(apple)
            assertEquals(listOf("Personalize","Playback","System"),sections.map{it.title})
            assertEquals(listOf("lyrics"),sections[0].rows.map{it.key})
            assertEquals(listOf("crossfade","timer","audio"),sections[1].rows.map{it.key})
            assertEquals(listOf("launch","lockScreen")+(if(apple)emptyList()else listOf("performance"))+
                listOf("cloud","telegram","language","help"),sections[2].rows.map{it.key})
            val rows=sections.flatMap{it.rows}
            assertEquals(rows.size,rows.map{it.key}.distinct().size)
            assertEquals(listOf("cloud","telegram"),rows.filter{it.opensSources}.map{it.key})
        }
    }
    @Test fun selectedPresetIsStableAcrossExpiryAndDifferentPlaybackEntry(){
        val now=25_000L; val expires=now+15*60_000L
        assertEquals(15,settingsTimerMinutes(expires,now,expires,15))
        assertEquals(15,settingsTimerMinutes(expires,expires-1,expires,15))
        assertEquals(0,settingsTimerMinutes(expires,expires,expires,15))
        assertEquals(0,settingsTimerMinutes(0,now,expires,15))
        assertEquals(5,settingsTimerMinutes(now+241_000L,now,expires,15))
        assertEquals(1,settingsTimerMinutes(now+60_000L,now,0,15))
        assertEquals(60,settingsTimerMinutes(now+61*60_000L,now,0,0))
        assertEquals(5,settingsTimerMinutes(now+241_000L,now,now+241_000L,8))
    }
}
