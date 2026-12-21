package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class RhythmVisualTokensTest {
    @Test fun sweepRetainsAllFourReleaseIntervals(){
        assertEquals(360,RhythmSpectrum.sweepMs)
        for(i in 0..3){
            assertEquals(0f,RhythmSpectrum.layer(i*30f,i,270,30),1e-5f)
            assertEquals(.5f,RhythmSpectrum.layer(i*30+135f,i,270,30),1e-5f)
            assertEquals(1f,RhythmSpectrum.layer(i*30+270f,i,270,30),1e-5f)
        }
    }
    @Test fun artworkStripesCompleteIn350MsWithoutNegativeProgress(){
        assertEquals(350,RhythmSpectrum.stripeTotalMs)
        assertEquals(0f,RhythmSpectrum.layer(-40f,5,220,26),0f)
        assertEquals(1f,RhythmSpectrum.layer(350f,5,220,26),0f)
    }
    @Test fun diagonalCutIsCappedForNarrowSurfaces(){
        assertEquals(15.08f,RhythmSpectrum.cut(340f,52f,.29f),1e-4f)
        assertEquals(2f,RhythmSpectrum.cut(8f,52f,.29f),1e-4f)
        assertEquals(0f,RhythmSpectrum.cut(340f,52f,0f),0f)
    }
    @Test fun lanePaintIsPixelAlignedAndNotTheInputHitLine(){
        assertEquals(101f,RhythmBoardVisual.edge(402f,1),0f)
        assertEquals(201f,RhythmBoardVisual.edge(402f,2),0f)
        assertEquals(302f,RhythmBoardVisual.edge(402f,3),0f)
        assertEquals(.52f,RhythmBoardVisual.bandCenter,0f)
        assertEquals(.72,(Tile(1,4.0,0,0.0,.55).bottom(4.0)+Tile(1,4.0,0,0.0,.55).top(4.0))/2,1e-10)
        assertEquals(178f,RhythmBoardVisual.holdRing(200f,200f,1f),0f)
        assertEquals(193f,RhythmBoardVisual.holdRing(200f,50f,1f),0f)
    }
}
