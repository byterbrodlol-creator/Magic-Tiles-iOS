package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.pow

class RhythmSettingsPolicyTest {
    @Test fun respectsWindowRefreshCeilingAndExistingModes(){
        assertEquals(0,RhythmSettingsPolicy.normalizedFps(45))
        assertEquals(59.94f,RhythmSettingsPolicy.refreshHint(60,floatArrayOf(59.94f,90f,119.88f,Float.NaN)),0f)
        assertEquals(119.88f,RhythmSettingsPolicy.refreshHint(120,floatArrayOf(60f,90f,119.88f,144f)),0f)
        assertEquals(90f,RhythmSettingsPolicy.refreshHint(0,floatArrayOf(30f,60f,90f,144f)),0f)
        assertEquals(60f,RhythmSettingsPolicy.refreshHint(120,floatArrayOf(60f)),0f)
        assertEquals(0f,RhythmSettingsPolicy.refreshHint(60,floatArrayOf(90f,Float.POSITIVE_INFINITY)),0f)
        assertEquals(0f,RhythmSettingsPolicy.refreshHint(0,floatArrayOf()),0f)
    }

    @Test fun sourceOwnedSpectrumGlyphsStaySeparateFromLegacyFallbacks(){
        val grid=RhythmSettingsMarks.mark(GameSettingsGlyph.Gameplay,true)
        val legacy=RhythmSettingsMarks.mark(GameSettingsGlyph.Gameplay,false)
        assertFalse(grid.filled)
        assertEquals(4,grid.path.count{it=='Z'})
        assertTrue(grid.path.endsWith("M12 4L12 20 M4 12L20 12"))
        assertTrue(legacy.filled)
        assertEquals(9,legacy.path.count{it=='Z'})
        assertEquals("M12 3L12 21 M3 12L21 12",RhythmSettingsMarks.mark(GameSettingsGlyph.Plus,true).path)
        assertNotEquals(RhythmSettingsMarks.mark(GameSettingsGlyph.Audio,true),RhythmSettingsMarks.mark(GameSettingsGlyph.Headphones,true))
        assertEquals("M6 9L12 3L18 9 M6 15L12 21L18 15",RhythmSettingsMarks.mark(GameSettingsGlyph.Picker,true).path)
        assertNull(GameSettingsGlyph.Help.spectrumSymbol)
    }

    @Test fun independentLayersFollowTheNativePlaylistSweep(){
        var sampled=0
        repeat(4){layer->
            assertEquals(0f,RhythmSettingsPolicy.playlistLayer(0f,layer),0f)
            assertEquals(1f,RhythmSettingsPolicy.playlistLayer(1f,layer),0f)
            var previous=0f
            for(ms in 0..580){
                val elapsed=ms/580f
                val expected=1-(1-((ms-layer*50)/430.0).coerceIn(0.0,1.0)).pow(2.4)
                val actual=RhythmSettingsPolicy.playlistLayer(elapsed,layer)
                assertEquals("Swift sweep at $layer/$ms",expected,actual.toDouble(),2e-7)
                assertTrue(actual>=previous)
                if(layer>0)assertTrue(actual<=RhythmSettingsPolicy.playlistLayer(elapsed,layer-1))
                previous=actual
                sampled++
            }
        }
        assertEquals(2324,sampled)
    }
}
