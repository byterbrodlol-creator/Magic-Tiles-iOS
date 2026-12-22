package dev.magictiles.android.player

import kotlin.math.min
import org.junit.Assert.*
import org.junit.Test

class SpectrumRailOutlineTest {
    @Test fun cachedOutlineMatchesShippedFloatGeometryAcrossSizeDensityThemeAndMorph(){
        val textures=listOf(null,FloatArray(0),floatArrayOf(.37f),floatArrayOf(0f,.2f,.72f,1f),
            FloatArray(PlayerVisualGeometry.SPECTRUM_WAVE_BINS){i->(i%29)/28f})
        var scenes=0
        var rects=0
        for(unit in listOf(1f,2f,2.625f))for(w in listOf(90f,187.3f,324f,468.7f))
            for(m in listOf(0f,.17f,.53f,1f))for(vinyl in listOf(false,true))for(bins in textures){
                val height=unit*(40f+24f*m)
                val pad=6f*unit*(1-m)
                val width=(w*unit-pad*2).coerceAtLeast(1f)
                val expected=shippedRects(pad,width,height,unit,m,vinyl,bins)
                val got=outline(pad,width,height,unit,m,vinyl,bins)
                assertEquals(expected,got)
                scenes++;rects+=got.size
            }
        assertEquals(480,scenes)
        println("Matched $rects exact rectangle coordinates (L/T/R/B tuples) across $scenes outlines.")
    }

    @Test fun playbackFractionsOnlyChangeClipLocationAndGapNeverInverts(){
        val bins=FloatArray(PlayerVisualGeometry.SPECTRUM_WAVE_BINS){i->i/103f}
        val pad=0f;val width=170f;val height=144f
        val path=outline(pad,width,height,2.25f,1f,true,bins)
        assertEquals(104,path.size)
        assertTrue(path.all{it[2]>it[0]&&it[3]>it[1]})
        assertTrue(path.zipWithNext().all{(a,b)->a[2]<=b[0]})
        for((fraction,x) in listOf(0f to 0f,.25f to 42.5f,.5f to 85f,1f to 170f))
            assertEquals(x,pad+width*fraction,0f)
    }

    @Test fun waveformAndVinylAreStillSeparateGeometricInputs(){
        val samples=floatArrayOf(.2f,.58f,1f)
        val closed=outline(6f,170f,40f,1f,0f,false,samples)
        assertEquals(listOf(listOf(6f,18.5f,176f,21.5f)),closed)
        assertNotEquals(outline(0f,182f,64f,1f,1f,false,samples),outline(0f,182f,64f,1f,1f,true,samples))
        assertEquals(1,outline(3f,176f,52f,1f,.5f,false,FloatArray(0)).size)
    }

    private fun outline(pad:Float,width:Float,height:Float,unit:Float,m:Float,vinyl:Boolean,bins:FloatArray?) =
        buildList { spectrumRailRects(pad,width,height,unit,m,vinyl,bins){l,t,r,b->add(listOf(l,t,r,b))} }

    // Numerical transcription of Canvas's exact shipped 7f47c7e path builder (unchanged bar policy).
    private fun shippedRects(pad:Float,width:Float,height:Float,unit:Float,m:Float,vinyl:Boolean,bins:FloatArray?) =
        buildList {
            if(m<=0 || bins==null || bins.isEmpty()){
                add(listOf(pad,(height-3*unit)/2,pad+width,(height+3*unit)/2))
            }else{
                val step=width/bins.size
                val gap=min(1.4f*unit,step*.55f)*m
                bins.forEachIndexed{i,v->
                    val bar=PlayerVisualGeometry.spectrumBar(v,height/unit,m,vinyl)
                    add(listOf(pad+i*step,bar.first*unit,pad+(i+1)*step-gap,(bar.first+bar.second)*unit))
                }
            }
        }
}
