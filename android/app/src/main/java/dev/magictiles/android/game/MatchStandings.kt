package dev.magictiles.android.game

import java.text.NumberFormat
import java.util.Locale
import kotlin.math.max
import org.json.JSONObject

internal data class MatchLine(
    val id:String,val name:String,val score:Int,val perfect:Int,val great:Int,val cool:Int,val misses:Int,
    val progress:Double,val rank:Int,val state:String,val online:Boolean
){
    fun accuracy(chartCount:Int):Double {
        val hits=perfect.toLong()+great+cool
        val total=max(1L,max(chartCount.toLong(),hits+misses))
        return ((3L*perfect+2L*great+cool)/(3.0*total)).coerceIn(0.0,1.0)
    }
    fun metric(mode:MatchMode,count:Int):Double=when(mode){
        MatchMode.ACCURACY->accuracy(count)
        MatchMode.SURVIVAL->progress
        else->score.toDouble()
    }
    companion object{
        fun from(member:JSONObject):MatchLine {
            val s=member.optJSONObject("stats")?:JSONObject()
            fun positive(key:String)=s.optInt(key).coerceAtLeast(0)
            return MatchLine(member.optString("id"),member.optString("name").take(32),positive("score"),
                positive("perfect"),positive("great"),positive("cool"),positive("miss"),
                s.optDouble("progress",0.0).takeIf(Double::isFinite)?.coerceIn(0.0,1.0)?:0.0,
                member.optInt("rank").coerceAtLeast(0),s.optString("state","playing"),member.optBoolean("online"))
        }
    }
}

internal object MatchStandings {
    fun order(lines:List<MatchLine>,mode:MatchMode,count:(String)->Int,finished:Boolean):List<MatchLine> =
        if(finished)lines.sortedWith(compareBy<MatchLine>{it.rank.takeIf{r->r>0}?:Int.MAX_VALUE}
            .thenBy{it.state=="left"}.thenByDescending{it.metric(mode,count(it.id))}.thenBy{it.id})
        else lines.sortedWith(compareByDescending<MatchLine>{
            when(mode){MatchMode.ACCURACY->it.accuracy(count(it.id));MatchMode.SURVIVAL->it.progress;else->it.score.toDouble()}
        }.thenByDescending{it.score}.thenBy{it.id})
    fun text(line:MatchLine,mode:MatchMode,count:Int,locale:Locale=Locale.getDefault()):String =
        if(mode in setOf(MatchMode.ACCURACY,MatchMode.SURVIVAL)) NumberFormat.getPercentInstance(locale).apply{
            maximumFractionDigits=1
        }.format(line.metric(mode,count))
        else NumberFormat.getIntegerInstance(locale).format(line.score)
}
