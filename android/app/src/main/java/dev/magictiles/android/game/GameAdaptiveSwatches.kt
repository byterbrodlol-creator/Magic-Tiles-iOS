package dev.magictiles.android.game

import kotlin.math.*

/** Pinned Native/ThemeStyle.adaptive, CoverHueSelection and CoverHarmony. Inputs are
 * standard sRGB, unpremultiplied Bitmap ARGB pixels; no file/URI or profile access. */
internal object GameAdaptiveSwatches {
    data class Rgb(val r:Double,val g:Double,val b:Double) {
        fun mix(o:Rgb,f:Double)=Rgb(r+(o.r-r)*f,g+(o.g-g)*f,b+(o.b-b)*f)
        private fun linear(v:Double)=if(v<=.04045)v/12.92 else ((v+.055)/1.055).pow(2.4)
        fun luminance()=.2126*linear(r)+.7152*linear(g)+.0722*linear(b)
        fun bound(min:Double,max:Double):Rgb {
            val l=luminance();if(l in min..max)return this
            val low=l<min;val target=if(low)white else black
            var lo=0.0;var hi=1.0
            repeat(18){
                val m=(lo+hi)*.5;val v=mix(target,m).luminance()
                if(if(low)v<min else v>max)lo=m else hi=m
            }
            return mix(target,hi)
        }
    }
    private val white=Rgb(1.0,1.0,1.0);private val black=Rgb(0.0,0.0,0.0)
    private fun wrap(h:Double)=h-floor(h)
    fun gap(a:Double,b:Double):Double {val d=abs(wrap(a)-wrap(b));return min(d,1-d)}
    fun secondary(a:Double,b:Double?)=if(b!=null && gap(a,b) in .045.. .15) wrap(b) else wrap(a+.09)
    internal fun hsv(h:Double,s:Double,v:Double):Rgb{
        val hue=wrap(h)*6;val value=v.coerceIn(0.0,1.0);val c=value*s.coerceIn(0.0,1.0);val x=c*(1-abs(hue%2-1));val m=value-c
        return when(hue.toInt()){0->Rgb(c+m,x+m,m);1->Rgb(x+m,c+m,m);2->Rgb(m,c+m,x+m);3->Rgb(m,x+m,c+m);4->Rgb(x+m,m,c+m);else->Rgb(c+m,m,x+m)}
    }
    data class Hue(val primary:Double,val other:Double,val sat:Double,val brightness:Double,val neutral:Boolean=false)
    val fallback=Hue(.58,.67,.45,.72)
    /** Mirrors a premultiplied RGBA thumbnail rendered into Swift's byte context. */
    fun hue(pixels:IntArray):Hue{
        val bins=DoubleArray(36);val ss=DoubleArray(36);val vv=DoubleArray(36);val xx=DoubleArray(36);val yy=DoubleArray(36)
        var visible=0;var colorful=0;var neutralSum=0.0
        for(argb in pixels){
            val a=argb ushr 24;if(a<128)continue
            val alpha=a/255.0
            val rp=(((argb ushr 16)and 255)*alpha).roundToInt();val gp=(((argb ushr 8)and 255)*alpha).roundToInt();val bp=((argb and 255)*alpha).roundToInt()
            visible++;neutralSum+=(rp+gp+bp)/765.0
            val r=(rp/255.0/alpha).coerceAtMost(1.0);val g=(gp/255.0/alpha).coerceAtMost(1.0);val b=(bp/255.0/alpha).coerceAtMost(1.0)
            val hi=maxOf(r,g,b);val delta=hi-minOf(r,g,b)
            if(hi<=.045||delta<=.018)continue
            val sat=delta/hi;if(sat<=.045)continue
            colorful++
            val h=wrap((if(hi==r)(g-b)/delta else if(hi==g)2+(b-r)/delta else 4+(r-g)/delta)/6)
            val center=h*36;val base=floor(center).toInt()
            val weight=max(.06,sat)*sqrt(max(.05,hi))*alpha
            for(shift in -1..1){
                val i=(base+shift+36)%36;val w=weight*max(0.0,1.35-abs(center-(base+shift+.5)))
                bins[i]+=w;ss[i]+=sat*w;vv[i]+=hi*w;xx[i]+=cos(h*2*PI)*w;yy[i]+=sin(h*2*PI)*w
            }
        }
        fun hue(i:Int)=wrap(atan2(yy[i],xx[i])/(2*PI))
        val first=bins.indices.maxBy{bins[it]}
        if(visible>0&&colorful>=max(2,visible/100)&&bins[first]>0){
            val primary=hue(first)
            val other=bins.indices.filter{val dist=abs(it-first);min(dist,36-dist) in 2..5}.maxBy{bins[it]}
            return Hue(primary,secondary(primary,if(bins[other]>=bins[first]*.13)hue(other) else null),ss[first]/bins[first],vv[first]/bins[first])
        }
        val h=if(visible>0&&neutralSum/visible<.5).105 else .51
        return Hue(h,secondary(h,null),.68,.78,true)
    }
    fun roles(v:Hue):List<List<Rgb>> {
        val h=v.primary;val k=v.other;val sat=v.sat.coerceIn(.30,.94);val light=v.brightness.coerceIn(.60,.98)
        val surface=if(v.neutral).055 else min(.75,sat*.86)
        val bg=if(v.neutral).10 else min(.92,sat*.96+.08)
        fun c(hh:Double,s:Double,b:Double,min:Double=0.0,max:Double=1.0)=hsv(hh,s,b).bound(min,max)
        val a=c(h,sat,max(.83,light),min=.24);val second=c(k,min(.90,sat*.82+.14),max(.78,light),min=.20)
        val deep=c(k,min(.96,sat+.16),.66);val card=c(h,surface,.22,max=.055);val panel=c(h,surface,.29,max=.075);val screen=c(h,surface,.13,max=.025)
        val tile=c(h,surface,.16,max=.035)
        return listOf(listOf(a),listOf(deep),listOf(card),listOf(panel),listOf(screen),
            listOf(c(h,bg,light,.23,.64),c(k,if(v.neutral).16 else min(.85,sat*.86),light*.89,.23,.64),c(h,bg*.80,min(1.0,light+.12),.23,.64)),
            listOf(c(h,surface,.35,max=.08),panel,screen),listOf(a,second,white,a),listOf(a,second,deep),listOf(second,deep),listOf(a,second),listOf(tile,black),
            listOf(c(h,if(v.neutral).16 else sat,.27,max=.035),tile,black))
    }
}
