package dev.magictiles.android.game

import dev.magictiles.android.player.LyricLine
import dev.magictiles.android.player.LyricTimeline
import kotlin.math.*
import kotlin.random.Random

/** Downstream of decode only: never changes note detection or gameplay scoring. */
internal class FxRms(sampleRate:Int) {
    private val window=max(1,(sampleRate*.05).roundToInt())
    private var power=0.0;private var count=0;private val levels=ArrayList<Float>()
    fun sample(v:Float){addPower(v.toDouble()*v)}
    fun addPower(v:Double){if(v.isFinite()&&v>0.0)power+=v;count++;if(count==window)flush()}
    private fun flush(){if(count>0){levels+=sqrt(power/count).toFloat();power=0.0;count=0}}
    fun finish():FloatArray{flush();return levels.toFloatArray()}
}
internal data class ColorFrame(val prior:Int,val next:Int,val fraction:Double)
internal data class FxCue(val t:Double,val style:Int,val duration:Double,val event:Attack)
internal class GameFxTimeline(events:List<Attack>,levels:FloatArray,bpm:Double?,sensitivity:Double){
    val attacks=events.filter{it.time.isFinite()&&it.time>=0}.sortedBy{it.time}
    val changes:DoubleArray
    val composition:List<FxCue>
    val seed:Int
    init {
        var hash=2166136261u
        attacks.take(256).forEach{ hash=(hash xor it.time.toBits().toUInt())*16777619u;hash=(hash xor (it.strength*65535).toUInt())*16777619u }
        seed=(hash%100003u).toInt()
        val sensitivityUnit=sensitivity.takeIf{it.isFinite()}?.coerceIn(0.0,1.0) ?: .3
        val resistance=1-sensitivityUnit;val gap=1.35+6.65*resistance
        val cue=ArrayList<Double>()
        val valid=levels.filter{it>=.008f && it.isFinite()}.sorted()
        if(valid.isNotEmpty()){
            val ref=valid[((valid.size-1)*.9).toInt()]
            val floor=max(.025+.018*resistance,ref*(.70+.24*resistance))
            val prefix=DoubleArray(levels.size+1)
            for(i in levels.indices)prefix[i+1]=prefix[i]+(levels[i].takeIf{it.isFinite()&&it>0} ?: 0f)
            fun mean(a:Int,b:Int):Double{val l=a.coerceIn(0,levels.size);val h=b.coerceIn(l,levels.size);return if(h==l)0.0 else (prefix[h]-prefix[l])/(h-l)}
            var armed=true
            for(i in 2 until levels.size){
                val now=mean(i-1,i+2);val prev=mean(i-15,i-3)
                if(now<floor*.76 || now<prev*.92)armed=true
                if(armed && now>=floor && now>=max(prev*(1.13+.25*resistance),prev+.005) && (cue.isEmpty()||i*.05-cue.last()>=gap)){
                    cue+=i*.05;armed=false
                }
            }
        }
        changes=cue.toDoubleArray()
        val beat=if(bpm!=null&&bpm in 45.0..240.0)60/bpm else .5
        val score=mutableListOf<FxCue>();val bag=mutableListOf<Int>();val random=Random(seed);var lastEvent= -10.0;var sinceCarousel=0
        for(i in attacks.indices){
            val a=attacks[i];val entry=a.time-lastEvent>3.2;lastEvent=a.time
            val previous=score.lastOrNull();val elapsed=if(previous==null)10.0 else a.time-previous.t
            val strong=a.strength>=.68 && (a.bass>=.48 || a.layered>=.62)
            val quiet=a.strength<.35 && a.bass<.4
            val melodic=a.pitch>0 && a.sustain>.38 && a.bass<.60
            val dur=when{strong->.58;quiet->1.35;melodic->1.10;else->.95}
            val minGap=if(quiet)max(2.1,beat*4)else if(melodic)max(1.65,beat*3) else max(1.15,beat*2)
            if(!entry && (elapsed<max(minGap,(previous?.duration ?: 0.0)+.08) || elapsed<2.4 && a.strength<.38 && a.beatWeight<.48))continue
            if(bag.isEmpty())bag.addAll(0..6)
            val pool=bag.filter{it!=previous?.style}.ifEmpty{bag}
            val w=listOf(1+4*a.bass,1+2*a.strength,1+3*(if(a.pitch>0)1 else 0).toDouble(),1+4*a.layered,1+4*a.high,1+4*a.sustain,1+2*(if(melodic)1 else 0).toDouble())
            var x=random.nextDouble()*pool.sumOf{w[it].coerceAtLeast(.1)}
            val style=if(sinceCarousel>=3 && 6 in pool)6 else pool.firstOrNull{x-=w[it].coerceAtLeast(.1);x<=0} ?: pool.last()
            bag.remove(style);sinceCarousel=if(style==6)0 else sinceCarousel+1
            score+=FxCue(a.time,style,dur,a)
        }
        composition=score
    }
    fun color(t:Double,rate:Double):ColorFrame{
        if(!t.isFinite()||t<0 || changes.isEmpty())return ColorFrame(0,0,1.0)
        val i=changes.binarySearch(t).let{if(it<0)-it-2 else it};if(i<0)return ColorFrame(0,0,1.0)
        val normal=.875*rate.coerceAtLeast(.01);val d=min(normal,changes.getOrNull(i+1)?.minus(changes[i]) ?: normal)
        return ColorFrame(i,i+1,((t-changes[i])/d.coerceAtLeast(.001)).coerceIn(0.0,1.0))
    }
    fun pulse(t:Double,rate:Double):Double{
        val i=attacks.binarySearchBy(t){it.time}.let{if(it<0)-it-2 else it}
        val a=attacks.getOrNull(i) ?: return 0.0;val age=(t-a.time)/rate.coerceAtLeast(.01)
        return if(age in 0.0..0.32)((a.strength*.55+a.bass*.28+a.beatWeight*.17)*exp(-age*14)).coerceIn(0.0,1.0) else 0.0
    }
    fun motion(t:Double)=composition.binarySearchBy(t){it.t}.let{if(it<0)-it-2 else it}
    companion object {
        fun smooth(x:Double):Double{val t=x.coerceIn(0.0,1.0);return t*t*(3-2*t)}
        private fun smooth5(x:Double):Double{val t=x.coerceIn(0.0,1.0);return t*t*t*(10+t*(-15+6*t))}
        fun distance(x:Int,y:Int)=(abs(x).toDouble().pow(1.25)+abs(y).toDouble().pow(1.25)).pow(.8)
        fun scale(p:Double,x:Int,y:Int,maxDist:Double):Float{
            val d=(distance(x,y)/max(1.0,maxDist)).coerceIn(0.0,1.0);val delay=.465*d.pow(.88)+.015*(abs(x+y)%2)
            val u=(p-delay)/.51;val over=1+.135*.39;val under=1-.11*.39
            return when{u<=0->0.0;u>=1->1.0;u<.612745->over*smooth5(u/.612745);u<.81->over+(under-over)*smooth5((u-.612745)/(.81-.612745));else->under+(1-under)*smooth5((u-.81)/.19)}.toFloat()
        }
    }
}
internal class GameLyricScore(val lines:List<LyricLine>){
    val words=lines.map{Regex("""\S+""").findAll(it.text).map{m->m.range}.toList()}
    val ends=LongArray(lines.size){i->
        val l=lines[i];val start=l.at ?: 0
        if(l.text.isBlank())start else {
            val estimate=max((1800+words[i].size*460L).coerceIn(3000,8000),(l.cues.maxOfOrNull{it.at} ?: start)-start+350)
            val next=lines.getOrNull(i+1)?.at
            if(next==null||next-start>max(8000,estimate+3000))start+estimate else next
        }
    }
    fun active(t:Long):Int {val i=LyricTimeline.active(lines,t);return if(i>=0&&t<ends[i]&&lines[i].text.isNotBlank())i else -1}
    fun connected(i:Int,j:Int)=j==i+1 && i in lines.indices && j in lines.indices && lines[i].text.isNotBlank() && lines[j].text.isNotBlank() && ends[i]>=((lines[j].at ?: 0)-1)
}
