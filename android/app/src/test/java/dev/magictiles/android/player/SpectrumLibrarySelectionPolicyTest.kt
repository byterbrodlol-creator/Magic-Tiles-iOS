package dev.magictiles.android.player

import dev.magictiles.android.model.Track
import org.junit.Assert.assertEquals
import org.junit.Test

class SpectrumLibrarySelectionPolicyTest {
    private val track=Track("selected","Test track","Local fixture",uri="file:///fixture.wav")

    @Test fun selectedSpectrumTrackIsANoOpWhetherPlayingOrPaused(){
        for(playing in listOf(false,true)){
            assertEquals(QueueActivation.Ignore,queueActivation(track,track.id,preservePlayback=true,playIntent=playing))
        }
    }

    @Test fun anotherSpectrumTrackPreservesPlayIntent(){
        assertEquals(QueueActivation.Cue,queueActivation(track,"other",preservePlayback=true,playIntent=false))
        assertEquals(QueueActivation.Play,queueActivation(track,"other",preservePlayback=true,playIntent=true))
    }

    @Test fun explicitPlayAlwaysStartsRegardlessOfSelectionOrPreviousIntent(){
        for(current in listOf(track.id,"other"))for(playing in listOf(false,true)){
            assertEquals(QueueActivation.Play,queueActivation(track,current,preservePlayback=false,playIntent=playing))
        }
    }

    @Test fun selectedIdentityWinsBeforeMissingLocatorRejection(){
        for(locator in listOf(""," \t"))for(playing in listOf(false,true)){
            val missing=track.copy(uri=locator)
            assertEquals(QueueActivation.Ignore,queueActivation(missing,track.id,preservePlayback=true,playIntent=playing))
            assertEquals(QueueActivation.Unavailable,queueActivation(missing,"other",preservePlayback=true,playIntent=playing))
            assertEquals(QueueActivation.Unavailable,queueActivation(missing,null,preservePlayback=true,playIntent=playing))
            assertEquals(QueueActivation.Unavailable,queueActivation(missing,track.id,preservePlayback=false,playIntent=playing))
        }
    }
}
