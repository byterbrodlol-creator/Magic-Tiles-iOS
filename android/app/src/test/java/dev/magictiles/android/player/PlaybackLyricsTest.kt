package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test

class PlaybackLyricsTest{
    @Test fun nearestLineDoesNotStaySelectedDuringInstrumentalGaps(){
        val d=PlaybackLyrics.parse("[00:01]First word\n[00:04]Second\n[00:20]Returns\n[00:22]\n[00:24]Last")
        assertEquals(-1,d.visibleAt(999))
        assertEquals(0,d.visibleAt(3999));assertEquals(1,d.visibleAt(4000))
        assertEquals(-1,d.visibleAt(7000))
        assertEquals(-1,d.visibleAt(11_000))
        assertEquals(2,d.visibleAt(20_000));assertEquals(-1,d.visibleAt(22_000))
        assertEquals(4,d.visibleAt(26_999));assertEquals(-1,d.visibleAt(27_000))
        assertEquals(1,d.visibleAt(5350)) // scrubbing backwards does not depend on prior selections
    }
    @Test fun enhancedCuesPreserveExplicitGroupsAndOtherScripts(){
        val d=PlaybackLyrics.parse("[offset:+100]\n[00:01]<00:01>你好<~00:01.3>呀<00:01.5>朋友\n[00:03]Again")
        assertEquals(1100L,d.lines[0].at)
        assertEquals(listOf(1100L,1100L,1600L),d.words[0].map{it.at})
        assertEquals(listOf(true,false,true),d.words[0].map{it.linked})
        assertEquals(3,d.highlightedEnd(0,1500));assertEquals(5,d.highlightedEnd(0,1600))
    }
    @Test fun untimedTextHasNoSeekTargetAndFallbackIsLabelledVisualOnly(){
        val untimed=PlaybackLyrics.parse("Ordinary text\nHere is a second line")
        assertEquals(-1,untimed.visibleAt(15_000));assertFalse(untimed.hasVisualWords)
        assertTrue(untimed.lines.all{it.at==null});assertTrue(untimed.words.all{it.isEmpty()})
        val plain=PlaybackLyrics.parse("[00:01]Short longer tokens\n[00:02]End")
        assertTrue(plain.hasVisualWords);assertTrue(plain.words[0].all{!it.linked && it.at in 1000 until 2000})
        assertEquals(3,plain.words[0].size)
    }
    @Test fun malformedCuesCannotInventTimestampsOrExtendPlainWords(){
        val d=PlaybackLyrics.parse("[offset:9223372036854775807]\n[00:01]Missing <00:01.5>linked <00:01.2>bad <00:04>outside\n[00:03]Next")
        assertEquals(1000L,d.lines.first().at)
        assertEquals(listOf(1000L,1500L,1500L,1500L),d.words[0].map{it.at})
        assertEquals(listOf(false,true,false,false),d.words[0].map{it.linked})
        assertEquals(1,d.visibleAt(3100))
    }
    @Test fun improbableCueDoesNotHoldLastLineButValidLongWordDoes(){
        val malformed=PlaybackLyrics.parse("[00:01]<00:01>First <99:59>broken")
        assertEquals(-1,malformed.visibleAt(6000))
        assertEquals(listOf(true,false),malformed.words[0].map{it.linked})
        val patient=PlaybackLyrics.parse("[00:15]<00:15>First <00:26.3>holding")
        assertEquals(0,patient.visibleAt(26_400));assertEquals(-1,patient.visibleAt(26_650))
    }
}
