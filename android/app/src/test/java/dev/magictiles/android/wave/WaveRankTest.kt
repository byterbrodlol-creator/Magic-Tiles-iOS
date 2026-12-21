package dev.magictiles.android.wave

import org.junit.Assert.*
import org.junit.Test

class WaveRankTest {
    private val now=1740000000000L
    private fun song(t:String,a:String="One",duration:Int=180,k:String=t,mood:Mood?=null)=WSong("$a:$t",t,a,duration,k,mood)
    private fun plan(items:List<WSong>,known:Set<String> = emptySet(),blocked:Set<String> = emptySet(),heard:List<Pair<String,Long>> = emptyList(),m:Mood=Mood.Any)=
        WaveRank.plan(items,known,blocked,heard,emptyList(),emptyList(),m,now)
    @Test fun libraryIsOnlyASeedNeverANewRecommendation(){
        val recent=song("Last night");val known=song("Café (feat. B)"); val dis=song("Never");val other=song("Other","Two")
        assertEquals(listOf(other),plan(listOf(known,recent,dis,other),setOf(WaveRank.identity("Cafe","One")),setOf("file:"+dis.fileKey),listOf(recent.identity to now)))
    }
    @Test fun strictDurationAndNoMoodGuesses(){
        val ok=song("Sun",duration=30,mood=Mood.Joy);val unlabeled=song("Happy Salsa");val hot=song("Over",duration=481,mood=Mood.Joy)
        assertEquals(listOf(ok),plan(listOf(hot,unlabeled,ok),m=Mood.Joy))
        assertTrue(plan(listOf(song("Unmeasured",duration=0))).isEmpty())
    }
    @Test fun editionIdentityPreservedAndFilesDeduplicated(){
        val a=song("Title");val live=song("Title (Live)");val copy=song("Alias","Two",k=a.fileKey)
        assertNotEquals(a.identity,live.identity); assertEquals(2,plan(listOf(a,live,copy)).size)
    }
    @Test fun readyQueueHasThreeIndependentArtistsNotArbitraryFill(){
        val list=listOf(song("a"),song("b"),song("c","Two"),song("d","Three"),song("e","Four"),song("f","Five"))
        assertEquals(listOf("Two","Three","Four"),WaveRank.ready(list,"One").map{it.artist})
        assertTrue(WaveRank.ready(list.take(2),"One").isEmpty())
    }
    @Test fun seedQueriesBoundedAndNeverUrlsOrHandles(){
        assertFalse(WaveRank.validQuery("https://example.test/"));assertFalse(WaveRank.validQuery("/command"));assertFalse(WaveRank.validQuery("@other"))
        assertFalse(WaveRank.validQuery("test\nnext"));assertTrue(WaveRank.validQuery("Земфира"))
    }
    @Test fun heardIntervalsIgnoreStallsSeeksAndRepeats(){
        val x=HeardEvidence();x.sample(0.0,0.0);x.sample(1.0,1.0);x.sample(80.0,2.0)
        x.seek();x.sample(0.0,3.0);x.sample(1.0,4.0);x.sample(2.0,5.0);x.sample(60.0,65.0)
        assertEquals(2.0,x.heard,.001);assertNull(x.outcome(100.0,true))
        x.reset();x.sample(0.0,0.0);x.sample(1.0,1.0);assertEquals(-2.0,x.outcome(100.0,true)!!,.01);assertNull(x.outcome(100.0,false))
    }
    @Test fun cutoffAllowsOldCandidateButNotExplicitBlock(){
        val s=song("Long ago");val heard=listOf(s.identity to now-31*WaveRank.day)
        assertEquals(listOf(s),plan(listOf(s),heard=heard));assertTrue(plan(listOf(s),blocked=setOf(s.identity),heard=heard).isEmpty())
    }
    @Test fun editorialIdentifiersAreExactAndPreserveFourMoods(){
        assertEquals(48,editorial.size);assertEquals(48,editorial.map{it.identity}.toSet().size)
        assertEquals(setOf(Mood.Joy,Mood.Calm,Mood.Energy,Mood.Sad),editorial.mapNotNull{it.mood}.toSet())
    }
    @Test fun explorationUsesEvidenceAndCapsDiscoveryOnlyWhenAlternativesExist(){
        val recent=listOf(Arm.Discovery)
        val options=listOf(Arm.Discovery,Arm.Familiar,Arm.Adjacent)
        val i=WaveExplore.choose(options,recent,{Counts()},kotlin.random.Random(1))
        assertTrue(i in 1..2);assertEquals(0,WaveExplore.choose(listOf(Arm.Discovery),recent,{Counts()}))
        var counts=Counts();repeat(5000){counts=counts.observe(if(it%3==0)-5.0 else 3.0)}
        assertTrue(counts.yes+counts.no<=64);assertTrue(counts.yes>0&&counts.no>0)
    }
}
