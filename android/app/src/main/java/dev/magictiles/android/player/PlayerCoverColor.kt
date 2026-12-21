package dev.magictiles.android.player

import kotlin.math.*

/** The now-playing tint follows iOS CoverHueSelection/CoverHarmony and the adaptive accent. */
internal object PlayerCoverColor {
    data class Rgb(val r:Double,val g:Double,val b:Double) {
        fun mix(other:Rgb,t:Double)=Rgb(r+(other.r-r)*t,g+(other.g-g)*t,b+(other.b-b)*t)
        fun luminance():Double{
            fun component(v:Double)=if(v<=.04045)v/12.92 else ((v+.055)/1.055).pow(2.4)
            return .2126*component(r)+.7152*component(g)+.0722*component(b)
        }
    }
    fun accent(pixels:IntArray):Rgb {
        val n=36
        val bins=DoubleArray(n);val sat=DoubleArray(n);val bright=DoubleArray(n)
        val hx=DoubleArray(n);val hy=DoubleArray(n)
        var visible=0;var colorful=0;var neutral=0.0
        for(pixel in pixels){
            val a=(pixel ushr 24)/255.0
            if(a<.50)continue
            val r=(pixel ushr 16 and 255)/255.0;val g=(pixel ushr 8 and 255)/255.0;val b=(pixel and 255)/255.0
            visible++;neutral+=(r+g+b)/3*a
            val high=maxOf(r,g,b);val delta=high-minOf(r,g,b)
            if(high<=.045 || delta<=.018 || delta/high<=.045)continue
            colorful++
            val saturation=delta/high
            val h=when(high){r->(g-b)/delta;g->2+(b-r)/delta;else->4+(r-g)/delta}/6
            val hue=h-floor(h)
            val weight=max(.06,saturation)*sqrt(max(.05,high))*a
            val centre=hue*n;val base=floor(centre).toInt()
            for(shift in -1..1){
                val i=(n+base+shift)%n
                val w=weight*max(0.0,1.35-abs(centre-(base+shift+.5)))
                bins[i]+=w;sat[i]+=saturation*w;bright[i]+=high*w
                hx[i]+=cos(hue*2*PI)*w;hy[i]+=sin(hue*2*PI)*w
            }
        }
        val index=bins.indices.maxBy{bins[it]}
        if(visible==0)return tuned(.58,.45,.72)
        if(colorful<max(2,visible/100) || bins[index]<=0)return tuned(if(neutral/visible<.5).105 else .51,.68,.78)
        val h=atan2(hy[index],hx[index])/(2*PI)
        return tuned(h-floor(h),sat[index]/bins[index],bright[index]/bins[index])
    }
    private fun tuned(hue:Double,saturation:Double,brightness:Double):Rgb{
        val s=saturation.coerceIn(.30,.94);val v=max(.83,brightness.coerceIn(.60,.98))
        val h=hue*6;val c=s*v;val x=c*(1-abs(h%2-1));val m=v-c
        val rgb=when(h.toInt()){
            0->Rgb(c+m,x+m,m);1->Rgb(x+m,c+m,m);2->Rgb(m,c+m,x+m)
            3->Rgb(m,x+m,c+m);4->Rgb(x+m,m,c+m);else->Rgb(c+m,m,x+m)
        }
        val target=Rgb(1.0,1.0,1.0)
        if(rgb.luminance()>=.24)return rgb
        var a=0.0;var b=1.0
        repeat(18){val mid=(a+b)/2;if(rgb.mix(target,mid).luminance()<.24)a=mid else b=mid}
        return rgb.mix(target,b)
    }
}
