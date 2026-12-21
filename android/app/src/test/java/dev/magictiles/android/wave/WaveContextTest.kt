package dev.magictiles.android.wave

import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

class WaveContextTest {
    private val zone=ZoneId.of("Asia/Bangkok")
    private val now=Instant.parse("2026-03-21T02:05:00Z").toEpochMilli() // 09:05 local
    private fun song(id:String,artist:String,genre:String="")=WSong(id,id,artist,180,genre=genre)
    private fun event(s:WSong,at:Long,session:String="",w:Double=3.0)=Outcome(s,at,w,session)

    @Test fun sixHourLocalWindowNeedsFourDistinctPositiveRecordings(){
        val h=(1..4).map{i->event(song("Morning $i","Artists $i","Jazz"),now-i*WaveRank.day)}
        val jazz=song("Morning discovery","New artist","Jazz")
        assertEquals(.03,WaveContext.build(h,"current",now,zone).score(jazz).daypart,1e-8)
        assertEquals(0.0,WaveContext.build(h,"current",now+6*3_600_000,zone).score(jazz).daypart,0.0)
        val repeated=List(12){event(h[0].song,now-(it+1)*WaveRank.day)}
        assertEquals(0.0,WaveContext.build(repeated+h.take(2),"current",now,zone).score(jazz).daypart,0.0)
        val future=event(h[3].song,now+1,"prior")
        assertEquals(0.0,WaveContext.build(h.take(3)+future,"current",now,zone).score(jazz).daypart,0.0)
    }

    @Test fun onlyImmediateCleanFollowingTrackFromPastSessionCanVote(){
        val prefix=song("Intro","Intro Artist","Ambient")
        val past=now-2*WaveRank.day
        val current=event(prefix.copy(id="today",title="Today Intro"),now-2*60_000,"current")
        val allowed=song("Target","Target Artist","Jazz")
        val far=song("Far","Different Artist","Punk")
        val rows=listOf(event(prefix,past,"a"),event(allowed,past+180_000,"a"),event(far,past+360_000,"a"),current)
        val value=WaveContext.build(rows,"current",now,zone)
        assertEquals(.09,value.score(allowed.copy(id="another",title="New Title")).continuation,1e-8)
        assertEquals(0.0,value.score(far).continuation,0.0)
        val retry=listOf(event(prefix,past,"a"),event(far,past+120_000,"a",-2.0),event(allowed,past+240_000,"a"),current)
        val stale=listOf(event(prefix,past,"a"),event(allowed,past+60*60_000,"a"),current)
        val currentSuffix=listOf(event(prefix,past,"current"),event(allowed,past+120_000,"other"),current)
        val legacy=listOf(event(prefix,past),event(allowed,past+120_000),current)
        val backwards=listOf(event(prefix,past,"a"),event(allowed,now+2,"a"),current)
        for (negative in listOf(retry,stale,currentSuffix,legacy,backwards)){
            assertEquals(0.0,WaveContext.build(negative,"current",now,zone).score(allowed).continuation,0.0)
        }
    }

    @Test fun recoveryDisablesContinuationsAfterThreeRecentSkips(){
        val prefix=song("Intro","Intro Artist","Ambient")
        val next=song("Target","Target Artist","Jazz")
        val h=listOf(event(prefix,now-WaveRank.day,"prior"),event(next,now-WaveRank.day+300_000,"prior"),
            event(prefix,now-300_000,"active"))+(1..3).map{event(song("Skip $it","Artist $it"),now-it*40_000,"active",-2.0)}
        assertEquals(0.0,WaveContext.build(h,"active",now,zone).score(next).continuation,0.0)
    }

    @Test fun traceRaisesEligibleCandidateButCannotOverrideDurationHistoryOrRepetition(){
        val h=(1..4).map{i->event(song("Earlier $i","Artists $i","Jazz"),now-i*WaveRank.day)}
        val ctx=WaveContext.build(h,"wave",now,zone)
        val jazz=song("Jazz","Zulu","Jazz")
        val plain=song("Plain","Alphabet","Folk")
        val repeat=jazz.copy(id="repeat",title="Repeat",artist="Same Artist")
        val blocked=jazz.copy(id="blocked",title="Blocked")
        val heard=jazz.copy(id="heard",title="Heard")
        val clipped=jazz.copy(id="clipped",title="Clipped",seconds=13)
        val catalog=listOf(plain,jazz,repeat,blocked,heard,clipped)
        val trace=WaveRank.trace(catalog,emptySet(),setOf(blocked.id),listOf(heard.identity to now),emptyList(),emptyList(),Mood.Any,now,"Same Artist",context=ctx)
        assertEquals(listOf(jazz.id,plain.id,repeat.id),trace.map{it.song.id})
        assertEquals(WaveContextReason.Daypart,trace[0].context.reason)
        assertEquals(.03,trace[0].finalScore-trace[1].finalScore,1e-8)
        assertEquals(.06,trace[2].repetition,1e-8)
        assertEquals(trace,WaveRank.trace(catalog.reversed(),emptySet(),setOf(blocked.id),listOf(heard.identity to now),emptyList(),emptyList(),Mood.Any,now,"Same Artist",context=ctx))
    }
}
