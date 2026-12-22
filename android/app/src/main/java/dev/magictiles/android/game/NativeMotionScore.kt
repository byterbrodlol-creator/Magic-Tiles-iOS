package dev.magictiles.android.game

import kotlin.math.*

internal enum class NativePhrase { Calm, Groove, Build, Drop, Peak, Melodic }
internal data class NativePhraseContext(val phrase:NativePhrase,val drive:Double)
internal data class NativeMotionFrame(val style:Int,val previousStyle:Int,val phase:Double,val entry:Boolean,
    val strength:Double,val bass:Double,val percussion:Double,val melody:Double,val sustain:Double,val pitch:Double,
    val turn:Double,val visibility:Double,val age:Double,val entryAge:Double,val exit:Double,val motionTime:Double,val seed:ULong,
    val phrase:NativePhrase,val drive:Double,val impact:Double)

private fun unit(x:Double)=if(x.isFinite())x.coerceIn(0.0,1.0) else 0.0
private inline fun lower(n:Int,predicate:(Int)->Boolean):Int{
    var lo=0;var hi=n
    while(lo<hi){val mid=(lo+hi)/2;if(predicate(mid))lo=mid+1 else hi=mid}
    return lo
}

private class NativePhraseAnalyzer(events:List<Attack>) {
    private val ts=events.map{it.time}.toDoubleArray()
    private val en=DoubleArray(ts.size+1)
    private val tones=DoubleArray(ts.size+1)
    private val reference:Double
    init {
        events.forEachIndexed{i,e->
            val w=unit(e.strength)*(.6+.25*unit(e.bass)+.15*unit(e.layered))
            en[i+1]=en[i]+w;tones[i+1]=tones[i]+if(e.pitch>0&&e.pitch.isFinite())w else 0.0
        }
        var start=0
        val samples=ArrayList<Double>()
        while(start<ts.size){val next=max(start+1,index(ts[start]+2));samples+=(en[next]-en[start])/2;start=next}
        samples.sort();reference=max(.10,samples.getOrNull(((samples.size-1)*.70).toInt()) ?: 0.0)
    }
    private fun index(value:Double)=lower(ts.size){ts[it]<value}
    private fun sum(v:DoubleArray,a:Double,b:Double)=v[index(b)]-v[index(a)]
    fun context(e:Attack):NativePhraseContext{
        val t=e.time
        val now=sum(en,t-.65,t+1.35)/2
        val prior=sum(en,t-3,t-.10)/2.9
        val early=sum(en,t-4.5,t-2.0)/2.5
        val recent=sum(en,t-2.0,t)/2
        val future=sum(en,t,t+1.6)/1.6
        val tonal=sum(tones,t-.65,t+1.35)/max(.001,now*2)
        val history=t-(ts.firstOrNull() ?: t)>=3
        val relative=now/reference
        val drive=unit(relative/1.45)
        return when {
            history&&e.strength>=.68&&(e.bass>=.48||e.layered>=.62)&&future>=max(reference*.78,prior*1.65)&&future-prior>=reference*.30 -> NativePhraseContext(NativePhrase.Drop,max(.8,drive))
            history&&recent>=early*1.25&&recent-early>=reference*.12&&future>=recent*.90&&relative>=.58 -> NativePhraseContext(NativePhrase.Build,max(.40,drive))
            relative<.58 -> NativePhraseContext(NativePhrase.Calm,drive)
            relative>=1.18 -> NativePhraseContext(NativePhrase.Peak,max(.72,drive))
            tonal>=.66&&e.bass<.60 -> NativePhraseContext(NativePhrase.Melodic,drive)
            else -> NativePhraseContext(NativePhrase.Groove,drive)
        }
    }
}

/** Source-audio seconds and finite attacks only. This class is queried by Canvas, never gameplay. */
internal class NativeMotionScore(input:List<Attack>,bpm:Double?){
    data class Cue(val event:Attack,val style:Int,val turn:Int,val entry:Boolean,val entryTime:Double,val context:NativePhraseContext,val duration:Double)
    val events=input.filter{it.time.isFinite()&&it.time>=0}.sortedBy{it.time}
    val seed:ULong
    val cues:List<Cue>
    init {
        var state=14695981039346656037uL
        for(e in events.take(256)){
            state=(state xor e.time.toRawBits().toULong())*1099511628211uL
            state=(state xor e.strength.toRawBits().toULong())*1099511628211uL
        }
        seed=state
        // Explicit Swift UInt64 wrapping and top 53 bits, not Kotlin's Random.
        fun random():Double{state=state*6364136223846793005uL+1442695040888963407uL;return (state shr 11).toDouble()/9007199254740992.0}
        val result=ArrayList<Cue>()
        var last=-10.0;var lastEvent=-10.0;var entryTime=-10.0;var turn=0;var previousPitch=0.0;var sinceCarousel=0
        val remaining=(0..6).toMutableList()
        val analyzer=NativePhraseAnalyzer(events);val contexts=events.map(analyzer::context)
        val beat=if(bpm!=null&&bpm.isFinite()&&bpm in 45.0..240.0)60/bpm else .5
        for((i,e) in events.withIndex()){
            val context=contexts[i];val phrase=context.phrase
            val entry=e.time-lastEvent>3.2;lastEvent=e.time
            val gap=e.time-last;val attack=e.strength>=.38||e.beatWeight>=.48
            val (minimum,fallback,duration)=when(phrase){
                NativePhrase.Calm->Triple(max(2.1,beat*4),4.0,1.35)
                NativePhrase.Melodic->Triple(max(1.65,beat*3),3.0,1.10)
                NativePhrase.Build->Triple(max(1.15,beat*2),2.1,.82)
                NativePhrase.Drop->Triple(1.15,1.15,.48)
                NativePhrase.Peak->Triple(max(1.15,beat*2),1.8,.68)
                NativePhrase.Groove->Triple(max(1.15,beat*2),2.4,.95)
            }
            if(!entry && !(gap>=max(minimum,(result.lastOrNull()?.duration ?: 0.0)+.08) && (attack||gap>=fallback||phrase==NativePhrase.Drop)))continue
            if(!entry&&phrase!=NativePhrase.Drop){
                var j=i+1;var reserve=false
                while(j<events.size&&events[j].time-e.time<max(1.15,duration+.08)){
                    if(contexts[j].phrase==NativePhrase.Drop){reserve=true;break}
                    j++
                }
                if(reserve)continue
            }
            if(entry)entryTime=e.time
            if(remaining.isEmpty())remaining.addAll(0..6)
            val jump=if(e.pitch>0&&previousPitch>0)min(1.0,abs(log2(e.pitch/previousPitch))) else 0.0
            val tonal=if(e.pitch>0)1.0 else 0.0
            val base=doubleArrayOf(1+4*unit(e.bass),1+2*unit(e.strength),1+3*tonal,1+4*unit(e.layered),
                1+4*unit(e.high),1+4*unit(e.sustain),1+3*jump+2*tonal)
            val bias=when(phrase) {
                NativePhrase.Calm->doubleArrayOf(.55,.8,2.4,1.4,.55,2.3,1.0)
                NativePhrase.Groove->doubleArrayOf(1.0,1.5,1.0,1.3,1.3,1.0,1.0)
                NativePhrase.Build->doubleArrayOf(2.6,1.8,1.2,1.3,2.5,1.7,1.0)
                NativePhrase.Drop->doubleArrayOf(4.5,2.7,.7,3.8,1.9,.6,2.3)
                NativePhrase.Peak->doubleArrayOf(1.7,2.0,1.0,2.1,2.2,.8,2.5)
                NativePhrase.Melodic->doubleArrayOf(.7,.8,2.4,.9,.8,1.7,4.0)
            }
            val weights=DoubleArray(7){base[it]*bias[it]}
            val pool=remaining.filter{it!=result.lastOrNull()?.style}.ifEmpty{remaining}
            val style=if(sinceCarousel>=3&&6 in pool)6 else {
                var pick=random()*pool.sumOf{weights[it]}
                pool.firstOrNull{pick-=weights[it];pick<=0} ?: pool.last()
            }
            remaining.remove(style);sinceCarousel=if(style==6)0 else sinceCarousel+1
            if(e.pitch>0)previousPitch=e.pitch
            result+=Cue(e,style,++turn,entry,entryTime,context,duration);last=e.time
        }
        cues=result
    }
    fun cueIndex(time:Double)=lower(cues.size){cues[it].event.time<=time}-1
    fun frame(time:Double):NativeMotionFrame?{
        if(!time.isFinite()||time<0)return null
        val i=cueIndex(time);if(i<0)return null
        val cue=cues[i];val age=time-cue.event.time
        val n=lower(events.size){events[it].time<=time};if(n<1)return null
        val quiet=time-events[n-1].time;if(quiet>=3.2)return null
        val prev=if(i>0&&!cue.entry)cues[i-1] else cue
        val phase=unit(age/cue.duration)
        var bass=0.0;var high=0.0;var melody=0.0;var sustain=0.0;var strength=0.0
        for(j in max(0,n-32) until n){
            val e=events[j];val a=time-e.time
            if(a>2.8)continue
            val tail=1-ease((a-2.4)/.4);val attack=ease(a/.075)
            val fast=attack*exp(-a*4.5)*tail;val slow=attack*exp(-a*1.35)*tail
            bass=max(bass,e.bass*fast);high=max(high,e.high*fast);melody=max(melody,(if(e.pitch>0)e.strength else 0.0)*slow)
            sustain=max(sustain,e.sustain*slow);strength=max(strength,e.strength*fast)
        }
        val end=n==events.size||events[n].time-events[n-1].time>3.2
        val ease=ease(phase)
        return NativeMotionFrame(cue.style,prev.style,phase,cue.entry,strength,bass,high,melody,sustain,cue.event.pitch,
            prev.turn+(cue.turn-prev.turn)*ease,if(end)1-ease((quiet-2.95)/.25) else 1.0,age,time-cue.entryTime,
            if(end)unit((quiet-2)/1.2) else 0.0,time,seed,cue.context.phrase,
            prev.context.drive+(cue.context.drive-prev.context.drive)*ease,if(cue.context.phrase==NativePhrase.Drop)sin(PI*ease) else 0.0)
    }
    companion object {
        val compositions=listOf("Unfold","Split","Morph","Assemble","Vector","Cascade","3D Carousel")
        fun canonicalPreset(value:String)=if(value in compositions)"Motion Mix" else value
        fun ease(value:Double):Double {val x=unit(value);return x*x*x*(x*(x*6-15)+10)}
    }
}
