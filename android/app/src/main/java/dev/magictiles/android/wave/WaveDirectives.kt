package dev.magictiles.android.wave

import kotlin.math.*

internal enum class Directive{ Artist,Sound,LessGenre,Later,Tired }
internal object WaveDirectives{
    fun keys(d:Directive,s:WSong):Set<String>{val a=WaveRank.artist(s.artist);val g=WaveRank.norm(s.genre)
        return when(d){Directive.Artist->setOf("a:$a");Directive.Sound->s.features().filterNot{it.startsWith("a:")}.toSet()
            Directive.LessGenre->if(g.isNotEmpty())setOf("less:$g")else emptySet()
            Directive.Later->s.features();Directive.Tired->setOf("rest:$a")}}
    fun adjustment(s:WSong,d:Map<String,Long>,later:Set<String>,history:List<Outcome>,now:Long):Double{
        fun fresh(key:String,days:Long)=d[key]?.let{now-it in 0 until days*WaveRank.day}==true
        val tags=s.features();var v=0.0
        if(tags.any{fresh(it,30)})v+=.18
        if(s.genre.isNotBlank()&&fresh("less:"+WaveRank.norm(s.genre),30))v-=.22
        if(fresh("rest:"+WaveRank.artist(s.artist),7))v-=.38
        if(tags.any{it in later})v-=.20
        history.takeLast(10).asReversed().forEachIndexed{i,o->
            val dt=(now-o.at).coerceAtLeast(0)/1000.0;val fade=2.0.pow(-i/3.0-dt/900.0)
            if(WaveRank.artist(o.song.artist)==WaveRank.artist(s.artist))v-=.10*fade
            if(s.genre.isNotBlank()&&WaveRank.norm(o.song.genre)==WaveRank.norm(s.genre))v-=(if(o.weight<0).08 else .014)*fade
            if(s.mood!=null&&s.mood==o.song.mood)v-=.009*fade
        }
        return v.coerceIn(-.45,.32)
    }
}
