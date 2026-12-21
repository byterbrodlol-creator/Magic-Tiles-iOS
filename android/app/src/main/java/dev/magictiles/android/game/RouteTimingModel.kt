package dev.magictiles.android.game

import java.security.MessageDigest
import kotlin.math.roundToInt

internal data class TimingPort(val type:Int,val token:String?,val connection:Int,val label:String)
internal data class TimingRoute(val key:String?,val fingerprint:String,val label:String){
    companion object{
        fun from(ports:List<TimingPort>):TimingRoute?{
            if(ports.isEmpty())return null
            val stable=ports.map{it.token?.takeIf(String::isNotBlank)?.let{token->"${it.type}:$token"}}
            val key=if(stable.any{it==null})null else{
                val identity=stable.filterNotNull().distinct().sorted().joinToString("|")
                MessageDigest.getInstance("SHA-256").digest(identity.toByteArray(Charsets.UTF_8))
                    .joinToString(""){b->(b.toInt() and 255).toString(16).padStart(2,'0')}
            }
            val live=ports.map{"${it.type}:${it.connection}"}.distinct().sorted().joinToString("|")
            return TimingRoute(key,live,ports.map{it.label}.filter{it.isNotBlank()}.distinct().joinToString(", "))
        }
    }
}

internal object RouteOffset {
    const val LEGACY="latency"
    fun key(route:TimingRoute?)=route?.key?.let{"timing.route.$it"}
    fun normalize(ms:Float):Float=if(ms.isFinite())ms.coerceIn(-250f,350f) else 0f
    fun offset(route:TimingRoute?,legacy:Float,read:(String)->Float?):Float=
        normalize(key(route)?.let(read)?.takeIf{it.isFinite()} ?: legacy)
}

/** A local tap-to-click measurement. Values contain no raw audio or device addresses. */
internal class RouteTapTrial{
    private var route:String?=null
    private var lastBeat=-1
    private val samples=ArrayList<Double>(16)
    var invalidated=false;private set
    val count get()=samples.size
    fun observe(routeFingerprint:String?):Boolean{
        if(invalidated)return false
        if(routeFingerprint==null)return route==null
        if(route==null){route=routeFingerprint;return true}
        if(route!=routeFingerprint){invalidated=true;samples.clear();lastBeat=-1;return false}
        return true
    }
    fun tap(routeFingerprint:String?,elapsedSeconds:Double):Boolean{
        if(!observe(routeFingerprint) || route==null || routeFingerprint==null || count>=16 ||
            !elapsedSeconds.isFinite() || elapsedSeconds !in 0.0..11.8)return false
        val beat=(elapsedSeconds*2).roundToInt()
        if(beat<2 || beat<=lastBeat)return false
        lastBeat=beat;samples+=(elapsedSeconds-beat*.5)*1000.0
        return true
    }
    fun result():Float?{
        if(invalidated || count<8)return null
        val sorted=samples.sorted()
        val median=(sorted[(count-1)/2]+sorted[count/2])*.5
        return RouteOffset.normalize((median/5).roundToInt()*5f)
    }
}
