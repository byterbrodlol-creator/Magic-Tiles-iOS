package dev.magictiles.android.wave

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

internal class WaveProfile(context:Context,profile:String){
    private val prefs=context.getSharedPreferences("wave-v1-"+profile.filter{it.isLetterOrDigit()||it=='-'}.take(96).ifEmpty{"guest"},0)
    private fun array(name:String)=runCatching{JSONArray(prefs.getString(name,"[]"))}.getOrElse{JSONArray()}
    fun flag(k:String)=prefs.getBoolean(k,false)
    fun set(k:String,v:Boolean){prefs.edit().putBoolean(k,v).apply()}
    fun text(k:String,default:String="")=prefs.getString(k,default)?:default
    fun textSet(k:String)=prefs.getStringSet(k,emptySet()).orEmpty().toSet()
    fun store(k:String,value:String){prefs.edit().putString(k,value).apply()}
    fun history():List<Outcome>{val a=array("history"); return (0 until a.length()).mapNotNull{ i->
        a.optJSONObject(i)?.let{o->Outcome(WSong(o.optString("id"),o.optString("t"),o.optString("a"),fileKey=o.optString("k"),
            mood=Mood.entries.find{it.name==o.optString("m")},genre=o.optString("g"),year=o.optInt("y"),artistMbid=o.optString("mb")),o.optLong("at"),o.optDouble("w",0.0),o.optString("session"))}}}
    fun listen(s:WSong,at:Long=System.currentTimeMillis()){val a=array("plays");val list=(0 until a.length()).mapNotNull{a.optJSONObject(it)}.filter{it.optString("s")!=s.identity&&at-it.optLong("at")<30*WaveRank.day}.takeLast(511)
        prefs.edit().putString("plays",JSONArray(list+JSONObject().put("s",s.identity).put("at",at)).toString()).apply()}
    fun recent():List<Pair<String,Long>>{val a=array("plays");return (0 until a.length()).mapNotNull{a.optJSONObject(it)?.let{o->o.optString("s") to o.optLong("at")}}}
    fun sound(key:String):List<Double>?{
        if(key.isBlank())return null
        val a=runCatching{JSONArray(prefs.getString("sound:$key",null))}.getOrNull()?:return null
        return (0 until a.length()).map{a.optDouble(it)}.takeIf{v->v.size==32&&v.all{it.isFinite()}}
    }
    fun sound(key:String,vector:List<Double>){
        if(key.isBlank()||key.length>256||vector.size!=32||vector.any{!it.isFinite()})return
        val ids=array("sounds");val ordered=((0 until ids.length()).map{ids.optString(it)}.filter{it!=key}+key)
        val edit=prefs.edit();ordered.dropLast(96.coerceAtMost(ordered.size)).forEach{edit.remove("sound:$it")}
        edit.putString("sounds",JSONArray(ordered.takeLast(96)).toString()).putString("sound:$key",JSONArray(vector).toString()).apply()
    }
    fun directives():Map<String,Long>{val o=runCatching{JSONObject(text("directives","{}"))}.getOrElse{JSONObject()}
        return o.keys().asSequence().take(96).associateWith{o.optLong(it)}}
    fun direct(keys:Set<String>,now:Long){val m=directives().toMutableMap();keys.forEach{m[it]=now}
        val kept=m.entries.filter{now-it.value in 0 until 30*WaveRank.day}.sortedByDescending{it.value}.take(96)
        store("directives",JSONObject(kept.associate{it.key to it.value}).toString())}
    fun counts(mood:Mood,arm:Arm)=Counts(prefs.getInt("yes:$mood:$arm",0).coerceIn(0,64),prefs.getInt("no:$mood:$arm",0).coerceIn(0,64))
    fun learn(mood:Mood,arm:Arm,weight:Double){val c=counts(mood,arm).observe(weight);prefs.edit().putInt("yes:$mood:$arm",c.yes).putInt("no:$mood:$arm",c.no).apply()}
    fun vote(s:WSong,value:Double,at:Long=System.currentTimeMillis(),session:String=""){
        val a=array("history");val kept=(0 until a.length()).mapNotNull{a.optJSONObject(it)}.filterNot{
            kotlin.math.abs(value)==5.0&&kotlin.math.abs(it.optDouble("w",0.0))==5.0&&WaveRank.identity(it.optString("t"),it.optString("a"))==s.identity}
        val row=JSONObject().put("id",s.id).put("t",s.title).put("a",s.artist).put("k",s.fileKey).put("m",s.mood?.name.orEmpty())
            .put("g",s.genre).put("y",s.year).put("mb",s.artistMbid).put("at",at).put("w",value).put("session",session)
        val edit=prefs.edit().putString("history",JSONArray(kept.takeLast(255)+row).toString())
        if(value==5.0||value== -5.0){
            val aliases=setOf(s.id,s.identity)+listOfNotNull(s.fileKey.takeIf{it.isNotBlank()}?.let{"file:$it"})
            edit.putStringSet("blocked",if(value<0)textSet("blocked")+aliases else textSet("blocked")-aliases)
            edit.putStringSet("liked",if(value>0)textSet("liked")+s.identity else textSet("liked")-s.identity)
        }
        edit.apply()
    }
}
