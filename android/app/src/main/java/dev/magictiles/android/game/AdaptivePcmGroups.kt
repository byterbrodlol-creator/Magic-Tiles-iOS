package dev.magictiles.android.game

import kotlin.math.max
import kotlin.math.roundToInt

/** Matches ChartServiceAnalysis.swift (iOS e07a2c2) streaming Float32 decimation.
 * Accumulate the already channel-averaged frames in arrival order, including a partial final group.
 * This is not the independent Phonon resampler; do not reuse it for that backend. */
internal class AdaptivePcmGroups(val inputRate:Int,private val output:(Float)->Unit){
    init{require(inputRate in 1001..384000)}
    val divisor=max(1,(inputRate/22050.0).roundToInt())
    val analysisRate=inputRate.toDouble()/divisor
    private var accumulator=0f
    private var count=0
    var sourceFrames=0L
        private set
    fun push(mono:Float){
        accumulator+=mono;count++;sourceFrames++
        if(count==divisor)flush()
    }
    fun finish(){if(count>0)flush()}
    private fun flush(){
        output(accumulator/count.toFloat());accumulator=0f;count=0
    }
}
