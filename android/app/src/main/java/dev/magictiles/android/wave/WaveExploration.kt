package dev.magictiles.android.wave

import kotlin.math.ln
import kotlin.random.Random

internal enum class Arm(val priorYes:Int,val priorNo:Int){ Familiar(5,2),Adjacent(3,3),Discovery(1,4) }
internal data class Counts(val yes:Int=0,val no:Int=0){
    fun observe(weight:Double):Counts {
        require(weight.isFinite())
        val step=if(kotlin.math.abs(weight)>=5)2 else 1
        val halve=yes+no+step>64
        return Counts((if(halve)yes/2 else yes)+(if(weight>0)step else 0),(if(halve)no/2 else no)+(if(weight<0)step else 0))
    }
}
internal object WaveExplore{
    fun arm(song:WSong,artists:Set<String>,genres:Set<String>)=when{
        WaveRank.artist(song.artist) in artists->Arm.Familiar
        song.genre.isNotBlank()&&WaveRank.norm(song.genre) in genres->Arm.Adjacent
        else->Arm.Discovery
    }
    fun choose(available:List<Arm>,recent:List<Arm>,counts:(Arm)->Counts,random:Random=Random.Default):Int{
        val options=available.withIndex().distinctBy{it.value}
        require(options.isNotEmpty())
        val capped=recent.lastOrNull()==Arm.Discovery||recent.takeLast(4).count{it==Arm.Discovery}>=2
        val choices=if(capped&&options.any{it.value!=Arm.Discovery})options.filter{it.value!=Arm.Discovery}else options
        if(choices.size==1)return choices.first().index
        fun gamma(n:Int):Double{var total=.0;repeat(n.coerceIn(1,69)){total-=ln(random.nextDouble().coerceIn(1e-14,1-1e-14))};return total}
        return choices.maxBy{(_,arm)->val c=counts(arm);val x=gamma(arm.priorYes+c.yes);x/(x+gamma(arm.priorNo+c.no))}.index
    }
}
