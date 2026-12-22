package dev.magictiles.android.settings
import org.junit.Assert.*
import org.junit.Test

class MusicAppearanceThemeModelTest {
    @Test fun stableChoiceIdentityAndThreeColumns(){
        val keys=listOf("Classic","Neon","Glass","Minimal","Adaptive","Profile Adaptive")
        val opts=musicThemeChoices(keys,listOf("CAFED" to "Классика","DECAF" to "Классика"))
        assertEquals(keys,opts.take(6).map{it.key})
        assertEquals(listOf(3,3,2),opts.chunked(MUSIC_SWATCH_COLUMNS).map{it.size})
        assertEquals(listOf("Custom:CAFED","Custom:DECAF"),opts.drop(6).map{it.key})
        assertEquals(setOf("Классика"),opts.drop(6).map{it.label}.toSet())
        assertFalse(opts.first().matches("classic"))
        assertTrue(opts[6].matches("custom:cafed"))
        assertFalse(opts[7].matches("Custom:CAFED"))
        assertEquals("spectrumTheme",MUSIC_THEME_KEY)
        assertEquals("Classic",MUSIC_THEME_DEFAULT)
    }
    @Test fun duplicateLocalLooksDoNotDuplicateSemanticsAndCapStaysForty(){
        val saved=listOf("FADE" to "Retained label","fade" to "Duplicate")+(1..42).map{it.toString() to "Name #"+it}
        val opts=musicThemeChoices(listOf("Neon"),saved)
        assertEquals(41,opts.size)
        assertEquals("Retained label",opts[1].label)
        assertEquals(1,opts.count{it.matches("Custom:fade")})
        assertEquals("Custom:39",opts.last().key)
    }
}
