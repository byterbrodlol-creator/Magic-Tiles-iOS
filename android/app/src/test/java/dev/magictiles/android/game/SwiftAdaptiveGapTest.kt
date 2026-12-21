package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class SwiftAdaptiveGapTest {
    @Test fun exactSwingEasyHoldMatchesPinnedSwiftOperationOrder(){
        val next = 9.805714285714286
        val onset = 8.488707482993197
        assertEquals(0x3fe881cb4d2f4bbdL,(next-onset-Difficulty.EASY.gap).toBits())
        assertEquals(0x3fe881cb4d2f4bbeL,(next-onset-.237/.43).toBits())
    }
}
