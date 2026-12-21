package dev.magictiles.android.settings
import java.time.*
import org.junit.Assert.*
import org.junit.Test

class WeeklyHistoryTest {
    private val zone=ZoneId.of("Europe/Stockholm")
    private val song=SongSnapshot("a","One","Artist","Album",240.0)
    @Test fun coalescesOnlyWithinHourAndCountsNoSeekOrPause(){
        val t=ListenTimeline(song,0)
        val start=ZonedDateTime.of(2026,1,4,23,59,57,0,zone).toInstant().toEpochMilli()
        fun sample(ms:Long,p:Long=ms)=Moment(p,start+ms,ms,zone)
        t.observe("start",sample(0))
        val rows=t.observe("listen",sample(5000))
        assertEquals(2,rows.size);assertEquals(3.0,rows[0].seconds,0.001);assertEquals(2.0,rows[1].seconds,0.001)
        assertEquals(rows[0].localDay+1,rows[1].localDay)
        val row=t.observe("listen",sample(10000)).single();assertEquals(rows[1].sequence,row.sequence);assertEquals(7.0,row.seconds,0.001)
        t.observe("seek",sample(10000),180000);t.observe("pause",sample(11000,181000));t.observe("resume",sample(20000,181000))
        val end=t.observe("natural",sample(21000,182000)).last();assertEquals(12.0,end.heard,0.001)
    }
    @Test fun rejectsDiscontinuousJumpOrStall(){
        val t=ListenTimeline(song,0);fun sample(p:Long,u:Long)=Moment(p,u,u,zone)
        t.observe("start",sample(0,0));assertTrue(t.observe("listen",sample(50000,5000)).isEmpty());assertTrue(t.observe("listen",sample(50000,10000)).isEmpty())
    }
    @Test fun handlesRepeatedDstHour(){
        val start=Instant.parse("2026-10-25T00:59:58Z").toEpochMilli();val t=ListenTimeline(song,start)
        t.observe("start",Moment(0,start,0,zone));val l=t.observe("listen",Moment(5000,start+5000,5000,zone))
        assertEquals(listOf(2,2),l.map{it.hour});assertNotEquals(l[0].offset,l[1].offset);assertEquals(listOf(2.0,3.0),l.map{it.seconds})
    }
    @Test fun aggregateBeforeRoundingAndCountDistinctSessions(){
        val b=WeekBuilder(LocalDate.of(2026,1,5));b.add(song,1,0,10,20.0,10.0);b.add(song,1,1,11,20.0,30.0);b.add(song.copy(id="b",fingerprint="b",title="Two"),2,2,12,30.0,50.0)
        b.skip(song,12.0);b.skip(song,6.0);val w=b.build()
        assertEquals(1,w.minutes);assertEquals(2,w.plays);assertEquals(1,w.artists.size);assertEquals(2,w.tracks.size);assertEquals(40.0,w.completion,.001);assertEquals(2,w.peakDay);assertEquals(9.0,w.skips.single().average,.001)
    }
    @Test fun weeklyRankTracksChangeAndSkipAverageIsWeightedAcrossSongs(){
        val b=WeekBuilder(LocalDate.of(2026,1,5))
        val other=song.copy(id="b",fingerprint="b",title="Two")
        b.add(song,1,3,15,30.0,12.5);b.add(song,2,3,15,30.0,12.5);b.add(other,3,4,15,60.0,25.0)
        b.skip(song,6.0);b.skip(song,12.0);b.skip(other,18.0);b.skip(other,Double.NaN)
        val w=b.build()
        assertEquals(2,w.artists.single().uniqueTracks)
        assertEquals(2,w.albums.single().uniqueTracks)
        assertEquals(87,w.peakCell)
        assertEquals(3,w.skipCount)
        assertEquals(6.0,w.fastestSkip!!,.001)
        assertEquals(12.0,w.averageSkip!!,.001)
        assertEquals(listOf("a","b"),w.skipRows(SkipOrder.Frequent).map{it.id})
        assertEquals(listOf("a","b"),w.rankRows(0,RankOrder.Time,true).map{it.id})
        assertEquals(listOf("b","a"),w.rankRows(0,RankOrder.Time,false).map{it.id})
        assertEquals("b",w.dayLeader(4)?.id)
        assertNull(w.dayLeader(2))
    }
    @Test fun revealSettlesShortDragsAndInterruptionsWithoutFlipping(){
        assertFalse(weeklyPullTarget(false,3f,500f,400f,.4f))
        assertTrue(weeklyPullTarget(false,67f,0f,400f,.17f))
        assertTrue(weeklyPullTarget(false,17f,275f,400f,.06f))
        assertTrue(weeklyPullTarget(true,-4f,-500f,400f,.63f))
        assertFalse(weeklyPullTarget(true,-62f,0f,400f,.80f))
        assertFalse(weeklyPullTarget(true,-17f,-275f,400f,.92f))
    }
}

