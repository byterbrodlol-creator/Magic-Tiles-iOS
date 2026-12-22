package dev.magictiles.android.player

import kotlin.math.min

/** Static Spectrum seek silhouette in pixels. Playhead and ink do not enter the outline. */
internal inline fun spectrumRailRects(
    pad:Float,width:Float,height:Float,unit:Float,m:Float,vinyl:Boolean,bins:FloatArray?,
    rect:(left:Float,top:Float,right:Float,bottom:Float)->Unit
){
    if(m<=0 || bins==null || bins.isEmpty()){
        rect(pad,(height-3*unit)/2,pad+width,(height+3*unit)/2)
    }else{
        val step=width/bins.size
        val gap=min(1.4f*unit,step*.55f)*m
        bins.forEachIndexed{i,v->
            val bar=PlayerVisualGeometry.spectrumBar(v,height/unit,m,vinyl)
            rect(pad+i*step,bar.first*unit,pad+(i+1)*step-gap,(bar.first+bar.second)*unit)
        }
    }
}
