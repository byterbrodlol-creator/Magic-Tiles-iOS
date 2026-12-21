package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test

class VinylAndFadeEligibilityTest {
    @Test fun labelKeepsStartingPhaseDuringBrakingAndResumption(){
        val spin=VinylPhase()
        repeat(24){spin.advance(1.0/60,true)}
        val beforeBrake=spin.advance(0.0,false)
        assertEquals(55f,beforeBrake,.01f)
        repeat(40){spin.advance(1.0/120,false)}
        val stopped=spin.advance(0.0,false)
        assertEquals(beforeBrake+32f,stopped,.01f)
        assertFalse(spin.isMoving)
        assertEquals(stopped,spin.advance(.06,false),0f)
        assertEquals(stopped,spin.advance(0.0,true),0f)
        assertTrue(spin.advance(1.0/60,true)>stopped)
    }
    @Test fun hidingFreezesAndLongGapsDoNotProduceRotationJumps(){
        val spin=VinylPhase();repeat(20){spin.advance(.016,true)}
        val before=spin.advance(0.0,true)
        spin.hold()
        assertFalse(spin.isMoving)
        assertEquals(before,spin.advance(240.0,false),0f)
        assertTrue(spin.advance(240.0,true)<before+2f)
    }
    @Test fun onlyLocalMaterialHasCrossfadeActions(){
        val pkg="dev.magictiles.android"
        fun can(uri:String,id:String="track")=supportsLocalCrossfade(uri,id,pkg)
        assertTrue(can("file:///data/music/My%20Track.mp3"))
        assertTrue(can("content://com.android.externalstorage.documents/document/content"))
        assertTrue(can("android.resource://dev.magictiles.android/raw/fixture"))
        assertFalse(can("content://dev.magictiles.android.cloud/track/cloud-A"))
        assertFalse(can("content://DEV.MAGICTILES.ANDROID.CLOUD/track/cloud-A"))
        assertFalse(can("https://archive.org/download/example/sample.mp3"))
        assertFalse(can("https://audius.co/track.mp3"))
        assertFalse(can("file:///temp/track.mp3","wave-temp:A"))
        assertFalse(can("file://foreign/plate/path.mp3"))
        assertFalse(can("file:bad"))
    }
}
