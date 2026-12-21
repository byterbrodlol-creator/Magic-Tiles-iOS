package dev.magictiles.android.game

import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class MatchStandingsTest {
    private fun player(id:String,score:Int,rank:Int=0,perfect:Int=0,great:Int=0,cool:Int=0,miss:Int=0,progress:Double=0.0)=
        MatchLine(id,id,score,perfect,great,cool,miss,progress,rank,"playing",true)
    @Test fun accuracyCountsEveryMapNoteAndNeverRewardsSkips() {
        val p=player("a",10,perfect=3,great=2,cool=1,miss=2)
        assertEquals(14.0/30,p.accuracy(10),1e-8)
        assertEquals(14.0/24,p.accuracy(3),1e-8)
        assertEquals("46.7%",MatchStandings.text(p,MatchMode.ACCURACY,10,Locale.US))
        assertEquals(0.0,player("blank",0).accuracy(0),0.0)
    }
    @Test fun liveModesUseTheirMetricsAndResultsKeepAuthoritativeRanks() {
        val a=player("a",80,rank=2,perfect=3,progress=.54)
        val b=player("b",63,rank=1,perfect=8,progress=.80)
        val c=player("c",210,rank=3,perfect=2,progress=.20)
        val input=listOf(c,a,b)
        assertEquals(listOf(c,a,b),MatchStandings.order(input,MatchMode.SCORE,{10},finished=false))
        assertEquals(listOf(b,a,c),MatchStandings.order(input,MatchMode.ACCURACY,{10},finished=false))
        assertEquals(listOf(b,a,c),MatchStandings.order(input,MatchMode.SURVIVAL,{10},finished=false))
        assertEquals(listOf(b,a,c),MatchStandings.order(input,MatchMode.SCORE,{10},finished=true))
    }
}
