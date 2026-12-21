package dev.magictiles.android.sources

import org.junit.Assert.*
import org.junit.Test

class CloudActivityCodecTest {
    @Test fun mostRecentEventsRoundTripAndOlderEventsAreOmitted(){
        val recent=(1000L downTo 900L).map{
            CloudEvent(it,CloudOperation.Scan,if(it%2==0L)CloudOutcome.Done else CloudOutcome.Failed)
        }
        val text=CloudActivityCodec.save(recent)
        assertEquals(recent.take(60),CloudActivityCodec.load(text))
        assertEquals(60,text.lineSequence().count())
    }

    @Test fun unexpectedDataCannotTurnIntoAVisibleActivityEntry(){
        assertEquals(listOf(CloudEvent(12L,CloudOperation.Merge,CloudOutcome.Done)),
            CloudActivityCodec.load("12|Merge|Done\n0|Merge|Done\n13|TOKEN|Done\n15|Scan|url\n16|Pin|Done|anything"))
        assertTrue(CloudActivityCodec.load("x".repeat(4097)).isEmpty())
    }
}
