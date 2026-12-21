package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class GameProgressRulesTest{
    @Test fun bestUsesTheSelectedAccountBeforeStartAndTheCapturedOwnerDuringPlay(){
        fun run(owner:String?)=GameAttempt("Song","id",Difficulty.EASY,"Adaptive","key",false,owner){0L}
        assertNull(ProgressRules.displayedBestOwner(null,null))
        assertEquals("alice",ProgressRules.displayedBestOwner(null,"alice"))
        assertNull(ProgressRules.displayedBestOwner(run(null),"alice"))
        assertEquals("alice",ProgressRules.displayedBestOwner(run("alice"),"bob"))
        assertEquals("alice",ProgressRules.displayedBestOwner(run("alice"),null))
    }
    @Test fun exactLevelMilestonesAndTransitions(){
        assertEquals(0,ProgressRules.threshold(1));assertEquals(100,ProgressRules.threshold(2))
        assertEquals(700,ProgressRules.threshold(5));assertEquals(11200,ProgressRules.threshold(20))
        assertEquals(73500,ProgressRules.threshold(50));assertEquals(297000,ProgressRules.threshold(100))
        for(level in 2..100){assertEquals(level-1,ProgressRules.level(ProgressRules.threshold(level)-1));assertEquals(level,ProgressRules.level(ProgressRules.threshold(level)))}
    }
    @Test fun idlePauseAndCountdownNeverEarnXp(){
        val clock=AttemptClock()
        clock.advance(10.0,1.0,false,true,false);assertEquals(0.0,clock.wall,.001)
        clock.advance(10.1,.1,true,true,false);assertEquals(0.0,clock.active,.001)
        clock.touch(10.2);clock.advance(10.3,1.0,true,true,false);assertEquals(.2,clock.active,.001)
        clock.advance(14.3,.1,true,true,false);assertEquals(.2,clock.active,.001)
        clock.advance(14.4,.1,true,true,true);assertEquals(.3,clock.active,.001)
        clock.interrupt();clock.advance(15.0,.1,true,false,true);assertEquals(.3,clock.active,.001)
    }
    @Test fun medalsAndCustomAttemptsDoNotAffectBest(){
        assertEquals(0 to 0,ProgressRules.medals(0,.01));assertEquals(2 to 0,ProgressRules.medals(0,.36))
        assertEquals(3 to 2,ProgressRules.medals(1,.85));assertEquals(3 to 3,ProgressRules.medals(2,1.0))
    }
    @Test fun dailyCapAndPartialUnitsAreNotRoundedPerAttempt(){
        fun played(id:String,at:Long,secs:Double)=AttemptRow(id,null,"Song","id","Easy","key","Adaptive",at,10,2,1,1,0,0,4,secs,secs,true,3,3,1.0,0.0,1,false,at+10000000)
        assertEquals(1 to 1,ProgressRules.xp(listOf(played("a",0,3.0),played("b",1,3.0)),0L))
        assertEquals(610 to 10,ProgressRules.xp(listOf(played("a",0,10000.0),played("b",86400001,60.0),played("c",86400002,100.0).copy(perfect=0,cool=0,great=0)),1L))
    }
}
