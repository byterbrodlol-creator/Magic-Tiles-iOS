package dev.magictiles.android.game

import kotlin.math.*

/** Procedural, non-security visual seed from Swift BackdropVariation. Classic intentionally
 * has no song seed; every other ambient emitter does. Motion Mix uses a different timeline. */
internal class AmbientSeed(val value:Int) {
    companion object {
        val presets=listOf("Classic","Mixed","Sparkles","Dust","Confetti","Orbits")
        fun fromFingerprint(key:String):Int {
            var h=2166136261u
            for(b in key.toByteArray(Charsets.UTF_8))h=(h xor b.toUByte().toUInt())*16777619u
            return (h%100003u).toInt()
        }
        fun unit(x:Double)=x-floor(x)
        private fun table(n:Int,salt:Int,seed:Int)=Array(n){i->DoubleArray(salt){j->
            unit(sin((i*137+j*271+19+seed)*12.9898)*43758.5453)
        }}
        private val classic=table(36,27,0)
    }
    private val source=table(52,79,value)
    fun s(i:Int,salt:Int)=source[i][salt]
    fun legacy(i:Int,salt:Int)=classic[i][salt]
    fun preset(requested:String)=when(requested){"Auto"->presets[abs(value%6)];"Off","Motion Mix"->requested;else->requested.takeIf{it in presets} ?: "Classic"}
    fun shape(preset:String,i:Int)=when(preset){
        "Sparkles"->if(i%3==0)1 else 0;"Dust"->0;"Confetti"->2+i%3;"Orbits"->if(i%3==0)0 else 5
        else->abs((value%97+i*17)%6)
    }
}
/** All positions/radii in Swift logical points. kind=0 disk, 1 sparkle+halo, 2/3/4 polygons,
 * 5 ring, 6 Classic sparkle+halo. Alpha already includes per-kind easing. */
internal fun interface AmbientSink {
    fun emit(kind:Int,x:Double,y:Double,r:Double,alpha:Double,angle:Double,accent:Boolean)
}
internal fun AmbientSeed.paint(preset:String,minimal:Boolean,w:Double,h:Double,time:Double,density:Double,pulse:Double,sink:AmbientSink) {
    val dn=density.coerceIn(0.0,1.0);val t=time.coerceAtLeast(0.0)
    if(dn<=0.0||w<=0||h<=0||preset=="Off"||preset=="Motion Mix")return
    if(preset=="Classic"){
        if(minimal){
            for(i in 0 until (36*dn).toInt()){
                val life=AmbientSeed.unit(legacy(i,23)+t*(.024+legacy(i,24)*.035))
                val r=.6+legacy(i,26)*2
                // Swift uses ellipseIn CGRect(x:x,y:y,...) here rather than center (x,y).
                sink.emit(0,w*legacy(i,25)+sin(t*.35+i)*w*.05+r,h*(1.12-life*1.24)+r,r,.19*sin(life*PI),0.0,false)
            }
            return
        }
        for(i in 0 until (18*dn).toInt()){
            val life=AmbientSeed.unit(legacy(i,8)+t*(.075+legacy(i,7)*.12))
            val x=w*legacy(i,9)+sin(t*(.6+legacy(i,10))+i*2.1)*w*.042
            val radius=w*(.007+legacy(i,11)*.019)*(1+pulse*.035)
            val spin=legacy(i,12)*6.28+t*(.55+legacy(i,13)*1.1)*(if(i%2==0)1 else -1)
            val alpha=(.12+legacy(i,14)*.24)*minOf(1.0,life*12,(1-life)*12)*(.6+.4*sin(t*3.1+i*1.7))
            sink.emit(if(i%5==0)2 else 3,x,h*(life*1.18-.09),radius,alpha,spin,i%4==0)
        }
        for(i in 0 until (26*dn).toInt()){
            val cycle=AmbientSeed.unit(t*(.28+legacy(i,15)*.62)+legacy(i,16))
            val a=max(0.0,sin(cycle*PI)).pow(7)*(.28+legacy(i,21)*.64)
            sink.emit(if(i%4==0)6 else 0,w*AmbientSeed.unit(legacy(i,17)+t*.005),h*AmbientSeed.unit(legacy(i,18)+t*(.012+legacy(i,19)*.023)),
                1+legacy(i,20)*2.5,a,0.0,false)
        };return
    }
    val count=((when(preset){"Dust"->52;"Confetti"->25;else->38})*dn).toInt()
    for(i in 0 until count){
        val k=shape(preset,i);val life=AmbientSeed.unit(s(i,71)+t*(.018+s(i,70)*.055))
        val margin=w*.06
        val x=w*s(i,73)+sin(t*(.15+s(i,72)*.45)+i*1.6)*w*.035
        val y=if(i%3==0)-margin+(h+2*margin)*life else h+margin-(h+2*margin)*life
        val r=(1+s(i,74)*(if(k==0)2.4 else 5.2))*(1+pulse*.10)
        val a=(.12+s(i,76)*.25)*minOf(1.0,life*8,(1-life)*8)*(.68+.32*sin(t*(.9+s(i,75)*2)+i*1.8))
        val spin=s(i,77)*2*PI+t*(.18+s(i,78)*.7)*(if(i%2==0)1 else -1)
        sink.emit(k,x,y,r,if(k==0)a*.78 else a,spin,!minimal&&i%4==0)
    }
}
