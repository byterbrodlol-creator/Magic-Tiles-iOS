package dev.magictiles.android.wave

import kotlin.math.*

/** Same first-channel Hann/4096, 18 short windows and feature units as the iOS probe. */
internal class WaveSpectrum(private val rate:Int){
    companion object{const val n=4096}
    private val bins=DoubleArray(n/2);private val db=ArrayList<Double>(18)
    private val win=DoubleArray(n){.5-.5*cos(2*PI*it/n)}
    fun add(samples:FloatArray){
        if(samples.size<n||db.size>=18)return
        val re=DoubleArray(n);val im=DoubleArray(n);var p=0.0
        for(i in 0 until n){val v=samples[i].toDouble();if(!v.isFinite())return;re[i]=win[i]*v;p+=v*v}
        db+=10*log10(max(1e-10,p/n))
        var j=0
        for(i in 1 until n){var bit=n shr 1;while(j and bit!=0){j=j xor bit;bit=bit shr 1};j=j xor bit
            if(i<j){val v=re[i];re[i]=re[j];re[j]=v}}
        var len=2
        while(len<=n){val step=-2*PI/len;val wr=cos(step);val wi=sin(step)
            for(start in 0 until n step len){var cr=1.0;var ci=0.0
                for(q in 0 until len/2){val a=start+q;val b=a+len/2
                    val tr=re[b]*cr-im[b]*ci;val ti=im[b]*cr+re[b]*ci
                    re[b]=re[a]-tr;im[b]=im[a]-ti;re[a]+=tr;im[a]+=ti
                    val nr=cr*wr-ci*wi;ci=ci*wr+cr*wi;cr=nr
                }}
            len=len shl 1}
        for(k in 1 until bins.size)bins[k]+=re[k]*re[k]+im[k]*im[k]
    }
    fun features():List<Double>?{
        if(rate !in 8000..384000||db.size<6)return null
        val sorted=db.sorted();val max=sorted.last()
        val silence=db.count{it< -65}.toDouble()/db.size
        val range=((sorted[sorted.size*9/10]-sorted[sorted.size/10])/60).coerceIn(0.0,1.0)
        val contour=(0 until 3).map{i->exp((db.subList(i*db.size/3,(i+1)*db.size/3).average()-max)/20).coerceIn(0.0,1.0)}
        val total=bins.sum();if(total<=1e-8||!total.isFinite())return null
        val freq=rate.toDouble()/n;val ceiling=ln1p(min(12000.0,rate/2.0)/700)
        val chroma=DoubleArray(12);val mel=DoubleArray(26);var bass=0.0;var centroid=0.0
        for(k in 1 until bins.size){val hz=k*freq;val w=bins[k]/total;if(hz<180)bass+=w;centroid+=w*hz
            if(hz in 100.0..2200.0){val pitch=(69+12*log2(hz/440)).roundToInt();chroma[pitch%12]+=sqrt(w)}
            val f=27*ln1p(hz/700)/ceiling;val a=f.toInt();val fract=f-a;if(a in 1..26)mel[a-1]+=w*(1-fract);if(a in 0..25)mel[a]+=w*fract}
        val norm=chroma.sum().coerceAtLeast(1e-10);val pitch=chroma.map{it/norm}
        val contrast=listOf(100,200,400,800,1600,3200).mapNotNull{lo->
            val l=(lo/freq).toInt().coerceIn(0,bins.size);val h=(lo*2/freq).toInt().coerceIn(0,bins.size)
            if(h-l<5)null else{val band=bins.slice(l until h).sorted();min(1.0,log10((band[band.size*9/10]+1e-10)/(band[band.size/10]+1e-10))/6)}}.average().let{if(it.isFinite())it else 0.0}
        val mfcc=(1..12).map{i->mel.indices.sumOf{j->ln(max(1e-10,mel[j]))*cos(PI*(j+.5)*i/26)}/26}
        return listOf(silence,range,bass,(centroid/5000).coerceIn(0.0,1.0),contrast)+contour+pitch+mfcc
    }
}
internal fun soundSimilarity(a:List<Double>,b:List<Double>):Double?{
    if(a.size!=32||b.size!=32||a.any{!it.isFinite()}||b.any{!it.isFinite()})return null
    val weights=listOf(.02,.09,.15,.13,.08)+List(3){.03}+List(12){.01}+List(12){.02}
    val distance=a.indices.sumOf{i->val scale=when(i){in 8..19->6.0;in 20..31->1/.75;else->1.0};weights[i]*min(1.0,abs(a[i]-b[i])*scale)}
    return (1-distance/weights.sum()).coerceIn(0.0,1.0)
}
