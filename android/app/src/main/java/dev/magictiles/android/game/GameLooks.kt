package dev.magictiles.android.game

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import kotlin.math.*

internal data class GamePalette(val stops:List<List<Color>>) {
    val accent get()=stops[0][0]
    val deep get()=stops[1][0]
    val card get()=stops[2][0]
    val panel get()=stops[3][0]
    val screen get()=stops[4][0]
    val board get()=stops[5]
    val menu get()=stops[6]
    val ring get()=stops[7]
    val hold get()=stops[8]
    val slide get()=stops[9]
    val slideFill get()=stops[10]
    val tile get()=stops[11]
    val longTile get()=stops[12]
}
internal data class SavedGameLook(val id:String,val name:String,val palette:GamePalette)
internal object GameLooks {
    val modes=listOf("Classic","Neon","Glass","Minimal","Adaptive","Profile Adaptive")
    val names=listOf("Accent","Deep accent","Card","Panel","Screen","Game background","Menu background",
        "Ring","Hold fill","Slide","Slide fill","Tile","Long tile")
    private fun c(value:Long)=Color(value)
    private fun colors(vararg value:Long)=value.map(::c)
    private fun palette(a:Long,b:Long,card:Long,panel:Long,screen:Long,vararg rows:List<Color>)=GamePalette(
        listOf(colors(a),colors(b),colors(card),colors(panel),colors(screen))+rows
    )
    private val customKey="game.looks.v1"
    fun decode(j:JSONObject):SavedGameLook {
        val id=j.getString("id");require(UUID.fromString(id).toString().equals(id,true))
        val name=j.getString("name")
        require(name.isNotBlank()&&name.codePointCount(0,name.length)<=60)
        val rows=j.getJSONArray("colors")
        require(rows.length()==13)
        val out=(0 until 13).map{i->
            val v=rows.getJSONArray(i)
            require(if(i<5)v.length()==1 else v.length() in 2..(if(i==7)5 else 4))
            (0 until v.length()).map{k->
                val n=v.getLong(k);require(n in 0..0xFFFFFFFF)
                Color(((n and 255) shl 24) or (n ushr 8))
            }
        }
        return SavedGameLook(id.uppercase(java.util.Locale.ROOT),name,GamePalette(out))
    }
    fun all(context:Context):List<SavedGameLook> {
        val raw=context.getSharedPreferences("interface",0).getString(customKey,null)?:return emptyList()
        return runCatching {
            val a=JSONArray(raw)
            (0 until min(40,a.length())).mapNotNull{idx->runCatching{decode(a.getJSONObject(idx))}.getOrNull()}.distinctBy{it.id}
        }.getOrDefault(emptyList())
    }
    fun encoded(looks:List<SavedGameLook>):JSONArray {
        require(looks.size<=40&&looks.map{it.id.uppercase(java.util.Locale.ROOT)}.distinct().size==looks.size)
        fun byte(x:Float)=(x.coerceIn(0f,1f)*255).roundToLong()
        return JSONArray(looks.map{l->
            val stops=JSONArray(l.palette.stops.map{row->
                JSONArray(row.map{c->byte(c.red)*0x1000000+byte(c.green)*0x10000+byte(c.blue)*0x100+byte(c.alpha)})
            })
            JSONObject().put("id",l.id).put("name",l.name).put("colors",stops)
        })
    }
    fun save(context:Context,looks:List<SavedGameLook>) {
        context.getSharedPreferences("interface",0).edit().putString(customKey,encoded(looks).toString()).apply()
    }
    fun resolve(name:String,custom:List<SavedGameLook>,adaptive:Color?=null):GamePalette {
        custom.firstOrNull{"Custom:${it.id}".equals(name,true)}?.let{return it.palette}
        return when(name) {
            "Glass"->palette(0xFFBABAFF,0xFF7830F5,0xFF1B1F29,0xFF212436,0xFF121424,
                colors(0xFFA1B8E6,0xFF918ACC,0xFF7AACD4),colors(0xFF303052,0xFF1F2942,0xFF121424),
                colors(0xFF6673F0,0xFF80CCFF,0xFFFFFFFF,0xFFBABAFF,0xFF6673F0),colors(0xFF80CCFF,0xFFBABAFF,0xFF7830F5),
                colors(0xFFBFE0FF,0xFF7080C7),colors(0xFF2975FF,0xFF7830F5),
                colors(0xB8FFFFFF,0x8080CCFF,0x8C000000),colors(0xB8FFFFFF,0x8080CCFF,0x8C000000))
            "Neon"->palette(0xFF59EDF5,0xFF215CE0,0xFF11191F,0xFF17242E,0xFF0D131F,
                colors(0xFF0F173B,0xFF291752,0xFF0D405C),colors(0xFF0F173B,0xFF17243B,0xFF0D131F),
                colors(0xFF59EDF5,0xFF215CE0,0xFFFFFFFF,0xFF59EDF5),colors(0xFF59EDF5,0xFF59EDF5,0xFF215CE0),
                colors(0xFF59EDF5,0xFF215CE0),colors(0xFF59EDF5,0xFF215CE0),colors(0xFF0F2142,0xFF000000),
                colors(0xFF5040CF,0xFF000000))
            "Minimal"->palette(0xFFD4D9E3,0xFF7A7A7A,0xFF2B2B2B,0xFF363636,0xFF1F1F1F,
                colors(0xFFD6D6DB,0xFFB8BDC4,0xFFD1D1D4),colors(0xFF404040,0xFF1F1F1F),
                colors(0xFF999999,0xFFFFFFFF,0xFFBFBFBF,0xFF999999),colors(0xFFD4D9E3,0xFFD4D9E3,0xFF7A7A7A),
                colors(0xFF575757,0xFF2B2B2B),colors(0xFFD4D9E3,0xFF7A7A7A),colors(0xFF383838,0xFF212121),
                colors(0xFF383838,0xFF212121))
            "Adaptive","Profile Adaptive"->{
                val a=adaptive?:Color(0xFFA8B5D9)
                fun dark(x:Float)=lerp(a,Color.Black,x)
                GamePalette(listOf(listOf(a),listOf(dark(.35f)),listOf(dark(.78f)),listOf(dark(.70f)),listOf(dark(.9f)),
                    listOf(a,dark(.35f),dark(.15f)),listOf(dark(.70f),dark(.91f)),listOf(a,Color.White,dark(.35f),a),
                    listOf(a,dark(.35f)),listOf(a,dark(.55f)),listOf(a,dark(.35f)),listOf(dark(.86f),Color.Black),
                    listOf(dark(.64f),Color.Black)))
            }
            else->palette(0xFF00FFFF,0xFF126BFA,0xFF171B21,0xFF1D212E,0xFF0E0F17,
                colors(0xFF916EBA,0xFF9966CC),colors(0xFF1C1245,0xFF000000),
                colors(0xFF00FFFF,0xFF126BFA,0xFFFFFFFF,0xFF00FFFF),colors(0xFF1AF5FF,0xFF17BFFF,0xFF126BFA),
                colors(0xFFFA109E,0xFF5E12C9),colors(0xFFFF70AC,0xFF8C0FD6),colors(0xFF000000,0xFF000000),
                colors(0xFF055CA8,0xFF031F38,0xFF000000))
        }
    }
    fun artwork(bitmap:Bitmap):Color {
        val sampled=Bitmap.createScaledBitmap(bitmap,20,20,true)
        val counts=IntArray(27);val sums=Array(27){IntArray(3)}
        for(x in 0 until 20)for(y in 0 until 20){
            val color=sampled.getPixel(x,y)
            if(color ushr 24<160)continue
            val r=color shr 16 and 255;val g=color shr 8 and 255;val b=color and 255
            if(maxOf(r,g,b)<35)continue
            val k=(r/86)*9+(g/86)*3+b/86
            counts[k]++;sums[k][0]+=r;sums[k][1]+=g;sums[k][2]+=b
        }
        if(sampled!==bitmap)sampled.recycle()
        val i=counts.indices.maxBy{counts[it]}
        return if(counts[i]==0) Color(0xFFA8B5D9) else Color(sums[i][0]/counts[i],sums[i][1]/counts[i],sums[i][2]/counts[i])
    }
}
@Composable
internal fun GameLookDialog(context:Context,selected:String,set:(String)->Unit,close:()->Unit){
    var looks by remember{mutableStateOf(GameLooks.all(context))}
    var editing by remember{mutableStateOf<SavedGameLook?>(null)}
    val edit=editing
    if(edit!=null){
        var name by remember(edit.id){mutableStateOf(edit.name)}
        var stops by remember(edit.id){mutableStateOf(edit.palette.stops)}
        var group by remember(edit.id){mutableIntStateOf(0)}
        var stop by remember(edit.id){mutableIntStateOf(0)}
        fun update(color:Color){stops=stops.mapIndexed{g,row->if(g==group)row.mapIndexed{i,c->if(i==stop)color else c}else row}}
        AlertDialog(onDismissRequest={editing=null},title={Text("Edit theme")},text={
            Column(Modifier.heightIn(max=425.dp).verticalScroll(rememberScrollState())){
                OutlinedTextField(name,{name=it.take(60)},label={Text("Name")},singleLine=true)
                Box(Modifier.fillMaxWidth().height(62.dp).background(Brush.horizontalGradient(stops[5])))
                GameLooks.names.forEachIndexed{i,title->
                    if(i==group) Text(title,color=MaterialTheme.colorScheme.primary,modifier=Modifier.padding(top=10.dp))
                    else Text(title,modifier=Modifier.fillMaxWidth().clickable{group=i;stop=0}.padding(vertical=9.dp))
                    if(i==group) {
                        Row(horizontalArrangement=Arrangement.spacedBy(12.dp)){
                            stops[i].forEachIndexed{j,c->Box(Modifier.size(if(j==stop)38.dp else 30.dp).background(c,CircleShape).clickable{stop=j})}
                        }
                        val c=stops[i][stop]
                        Text("Red");Slider(c.red,{update(c.copy(red=it))})
                        Text("Green");Slider(c.green,{update(c.copy(green=it))})
                        Text("Blue");Slider(c.blue,{update(c.copy(blue=it))})
                        Text("Opacity");Slider(c.alpha,{update(c.copy(alpha=it))})
                    }
                }
            }
        },confirmButton={TextButton(enabled=name.isNotBlank(),onClick={
            looks=(looks.filterNot{it.id==edit.id}+SavedGameLook(edit.id,name.trim(),GamePalette(stops))).take(40)
            GameLooks.save(context,looks);set("Custom:${edit.id}");editing=null
        }){Text("Save")}},dismissButton={TextButton(onClick={editing=null}){Text("Cancel")}})
    }else{
        AlertDialog(onDismissRequest=close,title={Text("Game theme")},text={
            Column(Modifier.heightIn(max=400.dp).verticalScroll(rememberScrollState())){
                (GameLooks.modes.map{it to it}+looks.map{"Custom:${it.id}" to it.name}).forEach{(key,name)->
                    Row(Modifier.fillMaxWidth().clickable{set(key)},verticalAlignment=Alignment.CenterVertically){
                        RadioButton(selected==key,onClick={set(key)})
                        Text(name,modifier=Modifier.weight(1f))
                        val saved=looks.firstOrNull{"Custom:${it.id}"==key}
                        if(saved!=null)TextButton(onClick={editing=saved}){Text("Edit")}
                    }
                }
                if(looks.size<40)TextButton(onClick={editing=SavedGameLook(UUID.randomUUID().toString(),"New theme",GameLooks.resolve(selected,looks))}){Text("New custom theme")}
                if(selected.startsWith("Custom:")&&looks.any{"Custom:${it.id}"==selected})TextButton(onClick={
                    looks=looks.filterNot{"Custom:${it.id}"==selected};GameLooks.save(context,looks);set("Classic")
                }){Text("Delete selected theme")}
            }
        },confirmButton={TextButton(onClick=close){Text("Done")}})
    }
}
