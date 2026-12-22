package dev.magictiles.android

import org.junit.Assert.*
import org.junit.Test

class IntroJourneyTest {
    @Test fun normalMotionCommitsLanguageOnceAndDisallowsBackWhileConfirming(){
        val language=IntroJourney()
        val confirming=language.next(false)
        assertEquals(IntroJourney(0,true),confirming)
        assertEquals(confirming,confirming.next(false));assertEquals(confirming,confirming.back())
        assertEquals(IntroJourney(1),confirming.afterConfirmation())
        assertEquals(IntroJourney(1),confirming.afterConfirmation().afterConfirmation())
    }
    @Test fun reduceMotionDoesNotStartTimerAndFooterTraversesSevenPages(){
        var route=IntroJourney()
        for(i in 0..5){assertEquals(i,route.page);assertFalse(route.canFinish);route=route.next(true);assertFalse(route.confirming)}
        assertTrue(route.canFinish);assertEquals(route,route.next(true));assertEquals(route,route.next(false))
        for(i in 6 downTo 1){assertEquals(i,route.page);route=route.back()}
        assertEquals(IntroJourney(),route.back())
    }
    @Test fun guestAndProfileNavigationNeverSkipAnUnrelatedStep(){
        for(i in 0..6){val route=IntroJourney(i);assertEquals(if(i==2)3 else i,route.guestProfile().page)}
        assertEquals(IntroJourney(2),IntroJourney(2).guestProfile().back())
    }
    @Test fun persistedStatesRejectInvalidPageOrConfirmation(){
        listOf(-1 to false, 7 to false, 1 to true, 6 to true).forEach{(n,flag)->assertTrue(runCatching{IntroJourney(n,flag)}.isFailure)}
    }
}
