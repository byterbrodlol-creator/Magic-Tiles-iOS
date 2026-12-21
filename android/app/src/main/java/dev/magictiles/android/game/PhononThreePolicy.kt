package dev.magictiles.android.game

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

internal enum class StemReadiness(val reason:String) {
    READY(""),
    MODEL_MISSING("The bundled Phonon 3 model is not installed."),
    ABI("Phonon 3 needs an ARM64 or x86-64 process."),
    MEMORY("Phonon 3 needs roughly 4 GB of device RAM and 1.65 GB currently available."),
    DISK("Not enough free storage for stem analysis.")
}
internal object PhononThreePolicy {
    const val modelBytes=165612636L
    const val modelSha="d05c269d0178d2a72ad484b10b11dd370193fc923201c3b27a99f848745db70a"
    fun storage(seconds:Double,cached:Boolean):Long =
        128_000_000L + (if(cached) 0L else modelBytes) + (seconds.coerceIn(0.0,600.0)*352800).toLong()
    fun readiness(asset:Boolean,is64:Boolean,abis:List<String>,lowRam:Boolean,lowMemory:Boolean,
                  total:Long,free:Long,disk:Long,modelCached:Boolean=false):StemReadiness = when{
        !asset->StemReadiness.MODEL_MISSING
        !is64 || abis.none{it=="arm64-v8a"||it=="x86_64"}->StemReadiness.ABI
        lowRam || lowMemory || total<3_800_000_000L || free<1_650_000_000L->StemReadiness.MEMORY
        disk<storage(0.0,modelCached)->StemReadiness.DISK
        else->StemReadiness.READY
    }
    /** Optional neural work cannot reclassify the unmodified original result as Phonon 3. */
    suspend fun <T> solo(base:T, ready:StemReadiness, onFallback:(StemReadiness?)->Unit, separated:suspend ()->T):T {
        currentCoroutineContext().ensureActive()
        if(ready!=StemReadiness.READY){onFallback(ready);return base}
        return try{
            separated().also{currentCoroutineContext().ensureActive()}
        }catch(e:CancellationException){throw e}
        catch(_:Exception){currentCoroutineContext().ensureActive();onFallback(null);base}
    }
}
