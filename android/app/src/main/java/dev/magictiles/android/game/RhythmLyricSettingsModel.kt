package dev.magictiles.android.game

import kotlin.math.*

internal object RhythmLyricSettingsModel {
    val styles=listOf("Wave","Slide Up","Kinetic","Cinematic")
    val transitions=listOf("Auto","Split Reveal","Spring Type-In","Cube Horizontal","Cube Vertical")
    val effects=listOf("Auto","Chromatic Burst","Morph Focus","3D Camera")
    val letterChoices=listOf("Off","1 accent word","Up to 2 accent words")
    const val letterKey="kineticAccentLimit"
    const val settleMs=526f
    const val opacityMin=.05f
    const val opacityMax=.22f
    const val opacityStep=.01f
    const val opacitySteps=17
    fun style(raw:String?)=raw?.takeIf(styles::contains) ?: styles.first()
    fun transition(raw:String?)=when(raw){
        "Rise In","Scatter Assemble","Scramble Resolve" -> "Spring Type-In"
        else -> raw?.takeIf(transitions::contains) ?: transitions.first()
    }
    fun effect(raw:String?)=raw?.takeIf(effects::contains) ?: effects.first()
    fun opacityIndex(value:Float)=if(!value.isFinite())7 else (value*100-5).roundToInt().coerceIn(0,opacitySteps)
    fun opacityAt(index:Int)=(index.coerceIn(0,opacitySteps)+5)/100f
    fun opacityFromKnob(x:Float,width:Float,knob:Float)=opacityAt(
        (((x-knob*.5f)/(width-knob).coerceAtLeast(1f)).coerceIn(0f,1f)*opacitySteps).roundToInt())
    // Use integers to avoid floating point truncation at multiples of 22%.
    fun opacityPercent(value:Float)=(opacityIndex(value)+5)*100/22
    fun timedWords(style:String)=style=="Kinetic" || style=="Cinematic"
    fun letterIndices(words:List<String>,limit:Int):Set<Int> {
        val n=min(limit.coerceIn(0,2),if(words.size>=5)2 else 1)
        return words.indices.filter{i->words[i].length in 3..14 && words[i].all{it.code in 0x20..0x052f}}
            .sortedWith(compareByDescending<Int>{words[it].length}.thenBy{it})
            .take(n).toSet()
    }
    fun kineticRows(words:List<String>):List<List<Int>> {
        if(words.isEmpty())return emptyList()
        val lengths=words.map{it.length.coerceAtLeast(1)}
        val desired=min(words.size,(ceil((lengths.sum()+words.size-1)/19.0).toInt()).coerceIn(1,5))
        val groups=ArrayList<List<Int>>();var current=ArrayList<Int>();var length=0
        for(i in words.indices){
            val remaining=desired-groups.size
            val target=(lengths.drop(i).sum()+length+(words.lastIndex-i))/remaining.coerceAtLeast(1).toDouble()
            if(current.isNotEmpty()&&remaining>1&&words.size-i>=remaining-1 &&
                (length+lengths[i]+1>target*1.22 || words.size-i==remaining-1)){
                groups.add(current);current=ArrayList();length=0
            }
            current.add(i);length+=lengths[i]+1
        }
        if(current.isNotEmpty())groups.add(current)
        return groups
    }
    fun automaticKinetic(count:Int,seed:Int):List<String>{
        val n=count.coerceAtLeast(0)
        val effects=transitions.drop(1)
        val random=kotlin.random.Random(seed)
        val result=ArrayList<String>(n)
        while(result.size<n){
            val bag=effects.shuffled(random).toMutableList()
            if(bag.first()==result.lastOrNull()){
                val first=bag[0];bag[0]=bag[1];bag[1]=first
            }
            result.addAll(bag.take(n-result.size))
        }
        return result
    }
    fun cueBudget(start:Double,next:Double,rate:Double):Double{
        val gap=(next-start).coerceAtLeast(0.0)
        return (gap-min(18*rate.coerceAtLeast(.01),gap*.08)).coerceAtLeast(0.0)
    }
    fun springDuration(count:Int,budget:Double,rate:Double):Double{
        val factor=1+(count-1).coerceAtLeast(0)*(155.0/460.0)
        val r=rate.coerceAtLeast(.01)
        return if(count<3 || budget<85*r*factor)0.0 else min(budget,260*r*factor)
    }
    fun letterPhase(progress:Double,index:Int,count:Int):Double=((progress.coerceIn(0.0,1.0)*(460+(count-1).coerceAtLeast(0)*155)
        -index.coerceAtLeast(0)*155)/460).coerceIn(0.0,1.0)
    fun letterMotion(p:Double):Double=if(p>=1)1.0 else 1-exp(-7*p.coerceAtLeast(0.0))*cos(10*p.coerceAtLeast(0.0))
    data class PickFrame(val scale:Float,val shine:Float,val active:Boolean)
    fun selection(ms:Float,reduced:Boolean):PickFrame {
        if(reduced||ms>=settleMs)return PickFrame(1f,1f,false)
        val t=ms.coerceAtLeast(0f)
        if(t<=16f)return PickFrame(.96f,0f,true)
        val x=(t-16f)/100f
        val scale=if(x<=1f) .96f+.095f*(1-(1-x).pow(2))
            else 1f+.055f*exp(-(t-116f)/58f)*cos((t-116f)/35f)
        val shine=1f-(1f-((t-16f)/500f).coerceIn(0f,1f)).pow(2)
        return PickFrame(scale,shine,true)
    }
}
