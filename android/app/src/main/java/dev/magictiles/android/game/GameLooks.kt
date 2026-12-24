package dev.magictiles.android.game

import android.content.Context
import android.graphics.Bitmap
import android.icu.text.BreakIterator
import androidx.compose.ui.graphics.Color
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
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
        require(name.isNotBlank()&&studioName(name)==name.trim())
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
    fun studioName(raw:String):String {
        val name=raw.trim()
        val iter=BreakIterator.getCharacterInstance(Locale.ROOT).also{it.setText(name)}
        var end=iter.first()
        repeat(60){val next=iter.next();if(next==BreakIterator.DONE)return name;end=next}
        return name.substring(0,end)
    }
    fun studioQuantized(c:Color):Color {
        fun byte(x:Float)=(x.coerceIn(0f,1f)*255).roundToInt()/255f
        return Color(byte(c.red),byte(c.green),byte(c.blue),byte(c.alpha))
    }
    fun studioRecord(name:String,palette:GamePalette)=SavedGameLook(
        UUID.randomUUID().toString().uppercase(Locale.ROOT),studioName(name),
        GamePalette(palette.stops.map{row->row.map(::studioQuantized)})
    )
    fun studioUpsert(looks:List<SavedGameLook>,record:SavedGameLook):List<SavedGameLook>? {
        val name=studioName(record.name)
        if(name.isBlank())return null
        val changed=record.copy(name=name)
        val index=looks.indexOfFirst{it.id.equals(record.id,true)}
        return if(index>=0)looks.toMutableList().apply{set(index,changed)}
        else if(looks.size<40)looks+changed else null
    }
    suspend fun storeStudio(context:Context,looks:List<SavedGameLook>):Boolean=withContext(Dispatchers.IO){
        runCatching{context.getSharedPreferences("interface",0).edit().putString(customKey,encoded(looks).toString()).commit()}.getOrDefault(false)
    }
    fun save(context:Context,looks:List<SavedGameLook>) {
        context.getSharedPreferences("interface",0).edit().putString(customKey,encoded(looks).toString()).apply()
    }
    fun resolve(name:String,custom:List<SavedGameLook>,adaptive:GamePalette?=null):GamePalette {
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
            "Adaptive"->adaptive ?: fallbackAdaptive
            "Profile Adaptive"->fallbackAdaptive // Never treat arbitrary album art as the account's profile.
            else->palette(0xFF00FFFF,0xFF126BFA,0xFF171B21,0xFF1D212E,0xFF0E0F17,
                colors(0xFF916EBA,0xFF9966CC),colors(0xFF1C1245,0xFF000000),
                colors(0xFF00FFFF,0xFF126BFA,0xFFFFFFFF,0xFF00FFFF),colors(0xFF1AF5FF,0xFF17BFFF,0xFF126BFA),
                colors(0xFFFA109E,0xFF5E12C9),colors(0xFFFF70AC,0xFF8C0FD6),colors(0xFF000000,0xFF000000),
                colors(0xFF055CA8,0xFF031F38,0xFF000000))
        }
    }
    /** iOS ThemeStyle.swift:98–133 authored RGB stops. The settings canvas keeps
     * those full float values without pre-rounding to byte values. Named SwiftUI
     * colors have no cross-platform runtime, so the existing Android equivalents
     * for cyan, indigo and pink are retained as explicit named approximations. */
    fun settingsPalette(name:String,custom:List<SavedGameLook>,adaptive:GamePalette?=null,profile:GamePalette?=null):GamePalette {
        custom.firstOrNull{"Custom:${it.id}".equals(name,true)}?.let{return it.palette}
        return when(name){
            "Adaptive"->adaptive ?: fallbackAdaptive
            "Profile Adaptive"->profile ?: fallbackAdaptive
            else->settingsBuiltIns[name] ?: settingsBuiltIns.getValue("Classic")
        }
    }
    private val settingsBuiltIns by lazy {
        fun rgb(r:Float,g:Float,b:Float)=Color(r,g,b)
        fun gray(v:Float)=rgb(v,v,v)
        fun p(a:Color,d:Color,c:Color,panel:Color,s:Color,vararg stop:List<Color>)=
            GamePalette(listOf(listOf(a),listOf(d),listOf(c),listOf(panel),listOf(s))+stop)
        val w=Color.White;val b=Color.Black
        val cyan=Color.Cyan;val cd=rgb(.07f,.42f,.98f)
        val ga=rgb(.73f,.73f,1f);val gd=rgb(.47f,.19f,.96f);val sky=rgb(.50f,.80f,1f);val indigo=rgb(.40f,.45f,.94f)
        val glass=listOf(w.copy(alpha=.72f),sky.copy(alpha=.5f),b.copy(alpha=.55f))
        val na=rgb(.35f,.93f,.96f);val nd=rgb(.13f,.36f,.88f)
        val ma=rgb(.83f,.85f,.89f);val md=gray(.48f);val mt=listOf(gray(.22f),gray(.13f))
        mapOf(
            "Classic" to p(cyan,cd,rgb(.09f,.105f,.13f),rgb(.115f,.13f,.18f),rgb(.055f,.06f,.09f),
                listOf(rgb(.57f,.43f,.73f),rgb(.60f,.40f,.80f)),listOf(rgb(.11f,.07f,.27f),b),
                listOf(cyan,cd,w,cyan),listOf(rgb(.10f,.96f,1f),rgb(.09f,.75f,1f),cd),
                listOf(rgb(.98f,.06f,.62f),rgb(.37f,.07f,.79f)),listOf(Color(0xFFFF70AC),rgb(.55f,.06f,.84f)),
                listOf(b,b),listOf(rgb(.02f,.36f,.66f),rgb(.01f,.12f,.22f),b)),
            "Neon" to p(na,nd,rgb(.065f,.10f,.12f),rgb(.09f,.14f,.18f),rgb(.05f,.075f,.12f),
                listOf(rgb(.06f,.09f,.23f),rgb(.16f,.09f,.32f),rgb(.05f,.25f,.36f)),
                listOf(rgb(.06f,.09f,.23f),rgb(.09f,.14f,.23f),rgb(.05f,.075f,.12f)),listOf(na,nd,w,na),
                listOf(na,na,nd),listOf(na,nd),listOf(na,nd),listOf(rgb(.06f,.13f,.26f),b),listOf(Color(0xFF5040CF),b)),
            "Glass" to p(ga,gd,rgb(.105f,.12f,.16f),rgb(.13f,.14f,.21f),rgb(.07f,.08f,.14f),
                listOf(rgb(.63f,.72f,.90f),rgb(.57f,.54f,.80f),rgb(.48f,.68f,.83f)),
                listOf(rgb(.19f,.19f,.32f),rgb(.12f,.16f,.26f),rgb(.07f,.08f,.14f)),
                listOf(indigo,sky,w,ga,indigo),listOf(sky,ga,gd),listOf(rgb(.75f,.88f,1f),rgb(.44f,.50f,.78f)),
                listOf(rgb(.16f,.46f,1f),gd),glass,glass),
            "Minimal" to p(ma,md,gray(.17f),gray(.21f),gray(.12f),listOf(rgb(.84f,.84f,.86f),rgb(.72f,.74f,.77f),rgb(.82f,.82f,.83f)),
                listOf(gray(.25f),gray(.12f)),listOf(gray(.60f),w,gray(.75f),gray(.60f)),listOf(ma,ma,md),
                listOf(gray(.34f),gray(.17f)),listOf(ma,md),mt,mt)
        )
    }

    /** Source-only projection of an already-local profile. The settings UI never signs in or fetches one. */
    fun settingsProfilePalette(accountId:String?,symbol:String,avatar:Bitmap?,primary:Color?,secondary:Color?):GamePalette {
        val hues=listOf(.62,.10,.02,.76,.92,.52)
        val symbols=listOf("music.note","star.fill","bolt.fill","moon.fill","heart.fill","flame.fill")
        val hue=accountId?.let{(AmbientSeed.fromFingerprint(it)%360)/360.0} ?: hues[symbols.indexOf(symbol).coerceAtLeast(0)]
        val base=avatar?.let(::artwork) ?: swatches(GameAdaptiveSwatches.Hue(hue,GameAdaptiveSwatches.secondary(hue,null),.72,.72))
        val first=primary ?: base.accent
        val second=secondary ?: base.deep
        val l=.2126f*first.red+.7152f*first.green+.0722f*first.blue
        val mix=((.68f-l)/max(.01f,1-l)).coerceAtLeast(0f)
        fun dark(c:Color,k:Float)=Color(c.red*k,c.green*k,c.blue*k)
        val a=Color(first.red+(1-first.red)*mix,first.green+(1-first.green)*mix,first.blue+(1-first.blue)*mix)
        val screen=dark(base.screen,.32f)
        return GamePalette(listOf(listOf(a),listOf(second),listOf(dark(first,.18f)),listOf(dark(first,.23f)),listOf(screen),
            listOf(first,second,base.screen),listOf(dark(first,.32f),dark(second,.32f),screen),listOf(a,second,Color.White,a),
            listOf(a,first,second),listOf(first,second),listOf(a,second),listOf(dark(first,.14f),Color.Black),
            listOf(dark(second,.28f),dark(first,.14f),Color.Black)))
    }
    private fun swatches(v:GameAdaptiveSwatches.Hue)=GamePalette(GameAdaptiveSwatches.roles(v).map { stops->
        stops.map{Color(it.r.toFloat(),it.g.toFloat(),it.b.toFloat())}
    })
    private val fallbackAdaptive by lazy { swatches(GameAdaptiveSwatches.fallback) }
    fun artwork(bitmap:Bitmap):GamePalette {
        val w=bitmap.width;val h=bitmap.height
        if(w<=0 || h<=0)return fallbackAdaptive
        val ratio=min(1.0,64.0/max(w,h))
        val thumb=if(ratio==1.0)bitmap else Bitmap.createScaledBitmap(bitmap,max(1,(w*ratio).roundToInt()),max(1,(h*ratio).roundToInt()),true)
        val px=IntArray(thumb.width*thumb.height)
        try { thumb.getPixels(px,0,thumb.width,0,0,thumb.width,thumb.height) } finally { if(thumb!==bitmap)thumb.recycle() }
        return swatches(GameAdaptiveSwatches.hue(px))
    }
}