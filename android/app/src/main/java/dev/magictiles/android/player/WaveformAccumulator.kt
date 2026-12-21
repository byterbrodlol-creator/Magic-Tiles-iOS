package dev.magictiles.android.player

import kotlin.math.sqrt

/** Bounded PCM energy buckets; timestamps preserve the audio layout across MediaCodec buffers. */
internal class WaveformAccumulator(private val durationUs:Long,size:Int) {
    init { require(durationUs in 1..3_600_000_000L && size in 1..8192) }
    private val bins=DoubleArray(size)
    private val counts=IntArray(size)
    private var any=false
    fun sample(atUs:Long,value:Double){
        if(!value.isFinite())return
        val bin=(atUs.coerceIn(0,durationUs)*bins.size/durationUs).toInt().coerceAtMost(bins.lastIndex)
        val amplitude=value.coerceIn(-1.0,1.0)
        bins[bin]+=amplitude*amplitude;counts[bin]++;any=true
    }
    fun finish():FloatArray?{
        if(!any)return null
        val rms=FloatArray(bins.size){i->sqrt(bins[i]/counts[i].coerceAtLeast(1)).toFloat()}
        val peak=(rms.maxOrNull()?:0f).coerceAtLeast(.001f)
        for(i in rms.indices)rms[i]/=peak
        return rms
    }
}
