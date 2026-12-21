package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test

class PlayerVisualGeometryTest {
    @Test fun applePortraitAndCompactSlotsUseNativeInsets() {
        val portrait=PlayerVisualGeometry.appleStage(402f,464f,false)
        assertEquals(392f,portrait.headerTop,.001f)
        assertEquals(366f,portrait.artworkHeight,.001f)
        assertEquals(338f,portrait.coverSide,.001f)
        val compact=PlayerVisualGeometry.appleStage(340f,220f,true)
        assertEquals(158f,compact.headerTop,.001f)
        assertEquals(144f,compact.artworkHeight,.001f)
        assertEquals(144f,compact.coverSide,.001f)
    }

    @Test fun bothAppleRailsRejectVerticalArtworkDisclosureAndSeek() {
        val g=PlayerRailGesture(97f,22f,300f,0f,.3f,apple=true,horizontalOnly=true)
        assertEquals(RailAxis.Pending,g.update(98f,24f))
        assertEquals(RailAxis.Vertical,g.update(100f,35f))
        assertNull(g.preview(110f))
        assertNull(g.commit(140f))
        assertEquals(44f,PlayerVisualGeometry.APPLE_RAIL_HIT,0f)
        assertEquals(7f,PlayerVisualGeometry.APPLE_RAIL_IDLE,0f)
        assertEquals(12f,PlayerVisualGeometry.APPLE_RAIL_DRAG,0f)
    }

    @Test fun appleProjectsDragFromGrabOffsetButTapAndEndpointsStayExact() {
        val g=PlayerRailGesture(105f,22f,400f,0f,.25f,apple=true,horizontalOnly=true)
        assertEquals(.25f,g.preview(105f)!!,.001f)
        assertEquals(RailAxis.Horizontal,g.update(145f,24f))
        assertEquals(.35f,g.commit(145f)!!,.001f)
        assertEquals(0f,g.commit(-5f)!!,.001f)
        assertEquals(1f,g.commit(400f)!!,.001f)
        val tap=PlayerRailGesture(199f,22f,400f,0f,.5f,apple=true,horizontalOnly=true)
        assertEquals(199f/400,tap.commit(199f)!!,.001f)
    }

    @Test fun onlySpectrumMorphsOneRailIntoMeasuredBars() {
        assertNull(PlayerVisualGeometry.disclosure(8f))
        assertEquals(true,PlayerVisualGeometry.disclosure(-19f))
        assertEquals(false,PlayerVisualGeometry.disclosure(19f))
        assertEquals(18.5f to 3f,PlayerVisualGeometry.spectrumBar(.56f,40f,0f,false))
        assertEquals(4f to 60f,PlayerVisualGeometry.spectrumBar(1f,64f,1f,false))
        assertEquals(2f to 60f,PlayerVisualGeometry.spectrumBar(1f,64f,1f,true))
        assertEquals(249.24f,PlayerVisualGeometry.spectrumCover(402f,true),.001f)
        assertEquals(260f,PlayerVisualGeometry.spectrumCover(402f,false),.001f)
    }

    @Test fun coverPaletteUsesMajorityHueWithoutLettingBlackPixelsWin() {
        val sample=IntArray(200){when{it<150->0xff050505.toInt();it<185->0xffaf2c53.toInt();else->0xff23772b.toInt()}}
        val color=PlayerCoverColor.accent(sample)
        assertTrue(color.r>color.g && color.b>color.g)
        assertTrue(color.luminance()>=.24)
        val neutral=PlayerCoverColor.accent(IntArray(100){0xff212121.toInt()})
        assertTrue(neutral.r>neutral.b)
    }
}
