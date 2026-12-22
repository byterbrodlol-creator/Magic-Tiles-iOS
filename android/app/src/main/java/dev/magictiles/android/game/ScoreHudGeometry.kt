package dev.magictiles.android.game

import kotlin.math.*

/** Native/GameplayHUD.swift ScoreHUD: separate from tile-contact sparkles and chart scoring. */
internal object ScoreHudGeometry {
    const val lifetime=.75
    const val centerY=88.0
    data class Effect(val age:Double,val fade:Double,val radius:Double,val count:Int)
    fun frame(time:Double,rate:Double,density:Double,large:Boolean,reduced:Boolean):Effect?{
        if(reduced||density<=0||!density.isFinite()||!time.isFinite()||!rate.isFinite())return null
        val age=max(0.0,time/max(.01,rate))
        if(age>=lifetime)return null
        return Effect(age,1-age/lifetime,52+age*95,((if(large)14 else 8)*density.coerceIn(0.0,1.0)).toInt())
    }
    data class Bloom(val radiusRatio:Double,val fade:Double)
    fun bloom(age:Double):Bloom?{
        if(!age.isFinite()||age<0||age>=.55)return null
        return Bloom(.12+.56*age,(1-age/.55).pow(2))
    }
    inline fun shapes(frame:Effect,emit:(kind:Int,x:Double,y:Double,r:Double)->Unit) {
        for(i in 0 until frame.count){
            val angle=i*PI/6+.24;val distance=28+frame.age*110
            emit(i%5,cos(angle)*distance,sin(angle)*distance*.55,(3+i%3*1.8)*frame.fade)
        }
    }
}
