package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class GameAdaptiveSwatchesTest {
    @Test fun sameColorInputsAsSwiftTileRulesTests(){
        val pastel=GameAdaptiveSwatches.hue(IntArray(100){0xFFE4D8DE.toInt()})
        val dark=GameAdaptiveSwatches.hue(IntArray(100){0xFF182D11.toInt()})
        val grey=GameAdaptiveSwatches.hue(IntArray(100){0xFF787878.toInt()})
        assertFalse(pastel.neutral);assertFalse(dark.neutral);assertTrue(grey.neutral)
        assertEquals(.105,grey.primary,0.0)
        assertEquals(.51,GameAdaptiveSwatches.hue(IntArray(2){0xFFEEEEEE.toInt()}).primary,0.0)
        assertTrue(GameAdaptiveSwatches.gap(.99,.01)<.03)
        assertEquals(.19,GameAdaptiveSwatches.secondary(.1,.12),.0001)
    }
    @Test fun fallbackMatchesSourceRolesNotSingleTint(){
        val roles=GameAdaptiveSwatches.roles(GameAdaptiveSwatches.fallback)
        assertEquals(listOf(1,1,1,1,1,3,3,4,3,2,2,2,3),roles.map{it.size})
        val a=roles[0][0];assertEquals(.4565,a.r,1e-10);assertEquals(.65072,a.g,1e-10);assertEquals(.83,a.b,1e-10)
        val screen=roles[4][0];assertEquals(.07969,screen.r,1e-10);assertEquals(.1058512,screen.g,1e-10);assertEquals(.13,screen.b,1e-10)
        val tile=roles[11][0];assertEquals(.09808,tile.r,1e-10);assertEquals(.1302784,tile.g,1e-10);assertEquals(.16,tile.b,1e-10)
        assertTrue(roles[5].all{it.luminance() in .23.. .64});assertTrue(roles[4][0].luminance()<=.025)
    }
    @Test fun alphaAndDarknessAreNotClassifiedAsTranslucentRed(){
        val v=GameAdaptiveSwatches.hue(IntArray(102){if(it<2)0xFF182D11.toInt() else 0x11FF0000})
        assertFalse(v.neutral);assertTrue(v.primary in .25.. .40)
        val rgb=GameAdaptiveSwatches.hsv(.50,1.0,1.0).bound(0.0,.03)
        assertTrue(rgb.luminance()<=.03 && rgb.luminance()>=.029995)
    }
}
