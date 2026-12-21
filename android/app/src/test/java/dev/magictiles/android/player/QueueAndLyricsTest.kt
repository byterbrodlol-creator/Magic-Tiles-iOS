package dev.magictiles.android.player

import kotlin.random.Random
import org.junit.Assert.*
import org.junit.Test

class QueueAndLyricsTest {
    @Test fun selectedListWrapsWithoutDuplicates(){
        assertEquals(listOf("c","d","a","b"), QueuePlan.startingAt(listOf("a","b","b","c","d"),"c"))
    }
    @Test fun smartPicksAreUniqueSpacedAndRestorable(){
        for(seed in 0..100){
            val ordinary=(1..30).toList();val preferred=listOf(1,2,31,32,3,33,0,31)
            val (mix,picks)=QueuePlan.mix(ordinary,preferred,setOf(0),Random(seed))
            assertEquals(mix.toSet().size,mix.size);assertFalse(0 in mix);assertTrue(mix.containsAll(ordinary))
            val positions=mix.mapIndexedNotNull{i,v->if(v in picks)i else null}
            assertTrue(positions.isNotEmpty());assertTrue(positions[0] in 1..2)
            assertTrue(positions.zipWithNext().all { (a,b)->b-a in 3..4 })
            assertEquals(ordinary,QueuePlan.restore(mix,ordinary,picks-ordinary.toSet()))
        }
    }
    @Test fun randomizeAdvertisesADifferentOrderAndQueueRestoresManualPlayNext(){
        for(i in 0..50){val a=listOf("b","c","d")
            val shuffled=QueuePlan.shuffled(a,Random(i));assertNotEquals(a,shuffled);assertEquals(a.toSet(),shuffled.toSet())
            assertEquals(listOf("d","b","c"),QueuePlan.restore(listOf("d")+shuffled.filterNot{it=="d"},listOf("d","b","c"),emptySet()))
        }
        assertEquals(listOf(1),QueuePlan.shuffled(listOf(1)))
    }
    @Test fun wordCuesKeepTextRangesAndFollowRepeatedLineTags(){
        val s=LyricTimeline.parse("[00:05][01:05]<00:05.1>Sing, <00:05.4>now!")
        assertEquals("Sing, now!",s.first().text)
        assertEquals(listOf(5100L,5400L),s.first().cues.map{it.at});assertEquals(listOf(65100L,65400L),s.last().cues.map{it.at})
        assertEquals("now!",s.first().let{it.text.substring(it.cues[1].start,it.cues[1].end)})
    }
    @Test fun lyricTagsAndBoundaries(){
        val l=LyricTimeline.parse("[ar:a]\n[offset:100]\n[00:02.03][00:03.5]<00:02.03>Hello\n[00:01.00]Intro\n[00:04.000]")
        assertEquals(listOf(1100L,2130L,3600L,4100L),l.map{it.at});assertEquals("Hello",l[1].text)
        assertEquals(-1,LyricTimeline.active(l,0));assertEquals(1,LyricTimeline.active(l,2130))
        assertEquals("",l.last().text);assertEquals(listOf("First","Last"),LyricTimeline.parse("[ar:artist]\nFirst\nLast").map{it.text})
    }
}
