package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class LibraryGeometryTest {
    @Test fun captured402PointLibraryHasMatchingFrames(){
        val width=402f
        val inset=20f
        val grid=width-inset*2
        val columns=LibraryGeometry.appleColumns(grid)
        assertEquals(2,columns)
        assertEquals(173f,LibraryGeometry.appleColumnWidth(grid,columns),.001f)
        assertEquals(49,LibraryGeometry.appleCategory)
        assertEquals(68,LibraryGeometry.spectrumRow)
        assertEquals(60,LibraryGeometry.appleRow)
        assertEquals(345.72f,LibraryGeometry.artistHeroWidth(width,false),.001f)
        assertEquals(402f,LibraryGeometry.artistHeroWidth(width,true),.001f)
        assertEquals(290f,LibraryGeometry.artistHeroWidth(250f,false),.001f)
        assertEquals(450f,LibraryGeometry.artistHeroWidth(800f,true),.001f)
    }
    @Test fun oneSpectrumPlateHasRealPartWidthsAndClampedSlantEndpoints(){
        assertEquals(44,LibraryGeometry.sourceHeight)
        assertEquals(32,LibraryGeometry.sourcePlateHeight)
        assertEquals(4f,LibraryGeometry.sourceInset,0f)
        val library=LibraryGeometry.source(0,false)
        assertEquals(0f,library.start,0f)
        assertEquals(1f/3f,library.width,.0001f)
        assertEquals(0f,library.left,0f)
        assertEquals(.20f,library.right,0f)
        val wave=LibraryGeometry.source(1,true)
        assertEquals(.39f,wave.start,.0001f)
        assertEquals(.27f,wave.width,.0001f)
        assertEquals(.20f,wave.left,0f)
        assertEquals(.20f,wave.right,0f)
        val online=LibraryGeometry.source(2,true)
        assertEquals(.66f,online.start,.0001f)
        assertEquals(0f,online.right,0f)
    }
    @Test fun diagonalRevealMatchesNativeApertureWithoutOvershoot(){
        fun sample(t:Float)=LibraryGeometry.aperture(402f,600f,32f,t)
        assertEquals(sample(0f),sample(-.5f))
        assertEquals(sample(1f),sample(5f))
        assertEquals(156.78f,sample(0f).left,.001f)
        assertEquals(265.32f,sample(0f).right,.001f)
        assertEquals(0f,sample(0f).nearY,0f)
        assertEquals(78.39f,sample(.5f).left,.001f)
        assertEquals(333.66f,sample(.5f).right,.001f)
        assertEquals(300f,sample(.5f).nearY,.001f)
        assertEquals(268f,sample(.5f).farY,.001f)
        assertEquals(LibraryGeometry.Aperture(0f,402f,600f,600f),sample(1f))
        assertEquals(380,LibraryGeometry.openMs)
        assertEquals(180,LibraryGeometry.closeMs)
    }
}
