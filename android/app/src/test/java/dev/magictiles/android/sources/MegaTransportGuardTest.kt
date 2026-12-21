package dev.magictiles.android.sources

import org.junit.Assert.*
import org.junit.Test

class MegaTransportGuardTest {
    @Test fun anUnreviewedNativeBuildNeverMakesAccountTransportAvailable(){
        assertFalse(MegaCloud.available)
        val blocked=runCatching{MegaCloud.requireAvailable()}.exceptionOrNull()
        assertTrue(blocked is IllegalStateException)
        assertEquals(MegaCloud.unavailableReason,blocked?.message)
    }
}
