package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class AdaptivePcmGroupsTest {
    @Test fun appleGroupsUseOrderedFloat32ArithmeticAndFlushTheTail(){
        val output=mutableListOf<Float>()
        val group=AdaptivePcmGroups(44100){output+=it}
        assertEquals(2,group.divisor);assertEquals(22050.0,group.analysisRate,0.0)
        group.push(.125f);assertTrue(output.isEmpty())
        group.push(.25f);group.push(-.5f);group.push(.3f);group.push(.88f)
        assertEquals(listOf((.125f+.25f)/2f,(-.5f+.3f)/2f),output)
        group.finish();group.finish()
        assertEquals(listOf((.125f+.25f)/2f,(-.5f+.3f)/2f,.88f),output)
        assertEquals(5L,group.sourceFrames)
    }
    @Test fun roundsDivisorLikeAppleButRetainsTheActualAnalysisRate(){
        for((rate,divisor) in listOf(16000 to 1,22050 to 1,33075 to 2,44100 to 2,48000 to 2,96000 to 4,88200 to 4)){
            val group=AdaptivePcmGroups(rate){}
            assertEquals(divisor,group.divisor)
            assertEquals(rate.toDouble()/divisor,group.analysisRate,0.0)
        }
    }
}
