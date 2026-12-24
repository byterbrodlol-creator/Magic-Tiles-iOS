package dev.magictiles.android.game

import kotlin.math.*

// Spectrum GoldenHUD.swift. Sizes and drawing order are in source points; the
// renderer applies density. Inputs are presentation events, never game time.
internal interface GoldenRailInk {
    fun medal(x:Double,y:Double,index:Int,active:Boolean,sx:Double=1.0,sy:Double=1.0,
              alpha:Double=1.0,angle:Double=0.0,flash:Double=0.0)
    fun glow(x:Double,y:Double,radius:Double,alpha:Double)
    fun ray(x:Double,y:Double,angle:Double,reach:Double,halfWidth:Double,alpha:Double)
    fun sweep(x:Double,y:Double,alpha:Double)
    fun tail(x:Double,y:Double,startX:Double,startY:Double,radius:Double,alpha:Double,ink:Int)
    fun sparkle(x:Double,y:Double,radius:Double,alpha:Double,angle:Double,ink:Int)
    fun fall(x:Double,y:Double,alpha:Double)
}

internal object GoldenRailMotion {
    const val LANDING=.22
    const val SETTLED=1.15
    const val LIFETIME_NS=1_150_000_000L
    private const val BLOOM_END=.92
    private const val TAU=2*PI
    private fun unit(x:Double)=x.coerceIn(0.0,1.0)
    private fun ease(x:Double)=1-(1-unit(x)).pow(3)
    private fun random(seed:Int):Double {
        val x=sin(seed*12.9898+78.233)*43758.5453
        return x-floor(x)
    }

    private data class Particle(val large:Boolean,val angle:Double,val vx:Double,val vy:Double,val life:Double,
                                val size:Double,val tail:Double,val ink:Int)

    private fun energy(index:Int)=if(index==6)1.36 else if(index>3)1.18 else 1.0
    // Reusable deterministic launch parameters, identical at any frame rate or
    // playback rate. They are only built on the first animated award.
    private val emitters by lazy{
        Array(6){ slot ->
            val index=slot+1
            val count=if(index>3)38 else 29
            val k=energy(index)
            Array(count+7){ j ->
                val large=j>=count
                val n=if(large)j-count else j
                val seed=index*1000+j*13
                val angle=if(large)n*TAU/7+.24 else n*TAU/count+random(seed)*.24
                val speed=(if(large)85+(n%3)*24.0 else 90+random(seed+1)*180)*k
                val life=if(large).65+random(seed+2)*.23 else .45+random(seed+2)*.46
                val size=if(large)6+random(seed+3)*6 else 1+random(seed+3)*1.8
                Particle(large,angle,cos(angle)*speed,sin(angle)*speed-(if(large)30 else 25),
                    life,size,if(large)0.0 else 15+random(seed+4)*23,j%4)
            }
        }
    }

    fun bloom(ink:GoldenRailInk,x:Double,y:Double,index:Int,q:Double){
        if(q<0 || q>=BLOOM_END)return
        val k=energy(index)
        if(q<.29)ink.glow(x,y,12+ease(q/.29)*67*k,(1-q/.29).pow(2)*.7)
        if(q<.48){
            val v=q/.48
            val radius=(18+ease(v)*88)*k
            val alpha=sin(PI*min(1.0,v*3))*(1-v).pow(.8)*.8
            for(j in 0 until 10)ink.ray(x,y,j*TAU/10+.15,radius*(.62+(j%3)*.17),(2.3+(j%2)*1.1)*(1-v),alpha)
        }
        if(q<.38){
            val v=q/.38
            val r=ease(v)*120*k
            ink.sweep(x-r,y,(1-v)*.85)
            ink.sweep(x+r,y,(1-v)*.85)
        }
        val ex=exp(-2.2*q)
        val ey=exp(-2*q)
        for(p in emitters[index-1]){
            if(q>=p.life)continue
            val u=1-q/p.life
            val x1=x+p.vx*(1-ex)/2.2
            val y1=y+(p.vy-75)*(1-ey)/2+75*q
            val alpha=min(1.0,u*2.7)
            if(p.large){
                val r=p.size*sin(PI*min(1.0,q/.14)/2)*u.pow(.65)
                if(r>0)ink.sparkle(x1,y1,r,alpha,p.angle+q*.65,p.ink)
            }else{
                val dx=p.vx*ex
                val dy=(p.vy-75)*ey+75
                val v=max(1.0,hypot(dx,dy))
                val tail=p.tail*u
                ink.tail(x1,y1,x1-dx/v*tail,y1-dy/v*tail,p.size*u,alpha,p.ink)
            }
        }
    }

    fun medal(ink:GoldenRailInk,x:Double,y:Double,index:Int,active:Boolean,t:Double){
        if(!active || t>=SETTLED){
            ink.medal(x,y,index,active)
        }else if(t<LANDING){
            if(t<.09){
                val u=t/.09
                ink.medal(x,y,index,false,1-.48*u,1-.48*u,1-u)
            }
            val u=unit(t/LANDING)
            val yy=y-90*(1-u*u*u)
            for(j in -1..1)ink.fall(x+j*7,yy,u*.72)
            ink.medal(x,yy,index,true,.72+.28*u,.8+.35*u,unit(u*6),-.16*(1-u))
        }else{
            val q=t-LANDING
            val k=exp(-q*10.5)
            val osc=cos(q*29)
            val bounce=-max(0.0,sin(q*24))*17*k
            ink.medal(x,y+bounce,index,true,1+.32*k*osc,1-.28*k*osc,angle=.065*k*sin(q*29),flash=exp(-q*22)*.9)
            if(q>.09 && q<.46){
                val u=(q-.09)/.37
                ink.sparkle(x+12,y-12,13*sin(u*PI),1-u,.1,0)
            }
        }
    }

    // All six blooms go behind every medal, just as the Swift Canvas draws them.
    fun frame(ink:GoldenRailInk,left:Double,length:Double,y:Double,earned:Int,
              quiet:Boolean,age:(Int)->Double){
        if(!quiet)for(i in 1..6)bloom(ink,left+length*i/6,y,i,age(i)-LANDING)
        for(i in 1..6)medal(ink,left+length*i/6,y,i,i<=earned,if(quiet)SETTLED else age(i))
    }
}

internal class GoldenRailTimeline(initialEarned:Int) {
    private var earned=initialEarned.coerceIn(0,6)
    private val launches=LongArray(6){Long.MIN_VALUE}
    private var deadline=Long.MIN_VALUE

    fun requiresFrame(next:Int,quiet:Boolean):Boolean = !quiet && next.coerceIn(0,6)>earned
    fun update(nextEarned:Int,now:Long,quiet:Boolean) {
        val next=nextEarned.coerceIn(0,6)
        if(next<earned || quiet){
            launches.fill(Long.MIN_VALUE)
            deadline=Long.MIN_VALUE
        }else if(next>earned){
            for(i in earned until next)launches[i]=now
            deadline=now+GoldenRailMotion.LIFETIME_NS
        }
        earned=next
    }
    fun hasMotion(now:Long)=now<deadline
    fun age(index:Int,now:Long,nextEarned:Int=earned):Double{
        if(nextEarned<earned)return GoldenRailMotion.SETTLED
        if(index>earned && index<=nextEarned)return 0.0
        val start=launches[index-1]
        return if(start==Long.MIN_VALUE)GoldenRailMotion.SETTLED else ((now-start)*1e-9).coerceAtLeast(0.0)
    }
}
