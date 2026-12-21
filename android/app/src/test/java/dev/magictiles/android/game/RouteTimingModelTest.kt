package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class RouteTimingModelTest {
    private val speaker=TimingPort(2,"port",1,"Handset")
    private val buds=TimingPort(8,"device-01",50,"Same model")
    private val second=TimingPort(8,"device-02",51,"Same model")
    private fun route(vararg ports:TimingPort)=TimingRoute.from(ports.toList())!!
    @Test fun profilesUseStablePrivateKeysAndDoNotOverwriteGlobalFallback(){
        val legacy=45f
        val table=mutableMapOf<String,Float>()
        val phone=route(speaker);val wireless=route(buds);val indistinguishable=route(buds.copy(token=null))
        table[RouteOffset.key(phone)!!]=10f;table[RouteOffset.key(wireless)!!]=125f
        val reconnect=route(buds.copy(connection=301))
        assertEquals(125f,RouteOffset.offset(reconnect,legacy,table::get),0f)
        assertEquals(10f,RouteOffset.offset(phone,legacy,table::get),0f)
        assertEquals(45f,RouteOffset.offset(route(second),legacy,table::get),0f)
        assertEquals(45f,RouteOffset.offset(indistinguishable,legacy,table::get),0f)
        assertNull(RouteOffset.key(indistinguishable));assertEquals(45f,RouteOffset.offset(null,legacy,table::get),0f)
        assertTrue(reconnect.key!!.matches(Regex("[a-f0-9]{64}")))
        assertNotEquals(wireless.fingerprint,reconnect.fingerprint)
        assertEquals(route(speaker,buds).key,route(buds,speaker).key)
        assertEquals(350f,RouteOffset.normalize(999f),0f)
        assertEquals(0f,RouteOffset.normalize(Float.NaN),0f)
    }
    @Test fun routeChangeAfterAnEstimateDiscardsEveryTap(){
        val initial=route(buds).fingerprint;val replacement=route(second).fingerprint
        val trial=RouteTapTrial()
        for(i in 2..12)assertTrue(trial.tap(initial,i*.5+.115))
        assertEquals(115f,trial.result()!!,0f)
        assertFalse(trial.observe(replacement));assertTrue(trial.invalidated)
        assertEquals(0,trial.count);assertNull(trial.result())
        assertFalse(trial.tap(initial,7.2))
    }
    @Test fun medianSkipsWarmupDuplicateBackwardsAndOutlierTaps(){
        val trial=RouteTapTrial();val dev=route(speaker).fingerprint
        assertFalse(trial.tap(dev,.51))
        assertFalse(trial.tap(null,1.05))
        assertTrue(trial.tap(dev,1.04));assertFalse(trial.tap(dev,1.06))
        assertTrue(trial.tap(dev,1.74));assertFalse(trial.tap(dev,1.09))
        assertNull(trial.result())
        for(i in 4..15)assertTrue(trial.tap(dev,i*.5+.049))
        assertEquals(50f,trial.result()!!,0f)
    }
}
