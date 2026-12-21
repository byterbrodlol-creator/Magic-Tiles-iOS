package dev.magictiles.android.game

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class PhononThreePolicyTest {
    private fun gate(asset:Boolean=true,wide:Boolean=true,abi:String="arm64-v8a",lowRam:Boolean=false,
                     lowMemory:Boolean=false,total:Long=3_800_000_000L,free:Long=1_650_000_000L,
                     disk:Long=600_000_000L,cache:Boolean=false)=
        PhononThreePolicy.readiness(asset,wide,listOf(abi),lowRam,lowMemory,total,free,disk,cache)
    @Test fun bundledAssetAbiAndResourcesAreRealRequirements(){
        assertEquals(StemReadiness.MODEL_MISSING,gate(asset=false))
        assertEquals(StemReadiness.ABI,gate(wide=false))
        assertEquals(StemReadiness.ABI,gate(abi="riscv64"))
        assertEquals(StemReadiness.READY,gate(abi="x86_64"))
        assertEquals(StemReadiness.MEMORY,gate(lowRam=true))
        assertEquals(StemReadiness.MEMORY,gate(lowMemory=true))
        assertEquals(StemReadiness.MEMORY,gate(total=3_799_999_999L))
        assertEquals(StemReadiness.MEMORY,gate(free=1_649_999_999L))
        assertEquals(StemReadiness.DISK,gate(disk=256_000_000L))
        assertEquals(StemReadiness.READY,gate(disk=256_000_000L,cache=true))
        assertEquals(PhononThreePolicy.storage(0.0,true)+600*352800L,PhononThreePolicy.storage(600.0,true))
    }
    @Test fun optionalFailureFallsBackButCancellationDoesNot()=runBlocking{
        val base=Any();val separate=Any()
        var attempted=false;val reasons=ArrayList<StemReadiness?>()
        assertSame(base,PhononThreePolicy.solo(base,StemReadiness.MODEL_MISSING,reasons::add){
            attempted=true;separate
        })
        assertFalse(attempted);assertEquals(listOf(StemReadiness.MODEL_MISSING),reasons)
        assertSame(separate,PhononThreePolicy.solo(base,StemReadiness.READY,reasons::add){separate})
        assertSame(base,PhononThreePolicy.solo(base,StemReadiness.READY,reasons::add){error("Invalid geometry")})
        assertNull(reasons.last())
        val emitted=reasons.size
        val cancelled=runCatching{
            PhononThreePolicy.solo(base,StemReadiness.READY,reasons::add){throw CancellationException("Cancelled")}
        }.exceptionOrNull()
        assertTrue(cancelled is CancellationException);assertEquals(emitted,reasons.size)
    }
}
