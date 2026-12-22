package dev.magictiles.android.game

import android.content.Context
import android.provider.Settings
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import dev.magictiles.android.player.LyricLine
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.*

private val classic=listOf(
    listOf(Color(.35f,.78f,.98f),Color(.46f,.91f,1f),Color(.25f,.40f,.86f)),
    listOf(Color(.30f,.80f,.30f),Color(.40f,.97f,.58f),Color(.12f,.68f,.51f)),
    listOf(Color(.57f,.43f,.73f),Color(.99f,.44f,.86f),Color(.60f,.40f,.80f)),
    listOf(Color(.98f,.48f,.35f),Color(1f,.78f,.45f),Color(.77f,.34f,.70f)),
    listOf(Color(.32f,.38f,.85f),Color(.63f,.62f,1f),Color(.36f,.27f,.70f)))
private val types=listOf("Classic","Mixed","Sparkles","Dust","Confetti","Orbits")
private class Preset(p:android.content.SharedPreferences){
    val particles=NativeMotionScore.canonicalPreset(p.getString("particlesKind","Auto") ?: "Auto")
    val density=p.getFloat("particleDensity",1f).coerceIn(0f,1f)
    val color=p.getBoolean("reactiveColor",false);val sensitivity=p.getFloat("colorSensitivity",.3f).toDouble()
    val lyricStyle=p.getString("lyricStyle","Wave") ?: "Wave";val opacity=p.getFloat("lyricOpacity",.12f).coerceIn(.05f,.22f)
    val wordAnimation=p.getBoolean("lyricWords",true)
    val semantic=p.getBoolean("semanticHighlight",true);val colorWords=p.getBoolean("colorWords",true)
    val kinetic=p.getString("kineticEffect","Auto") ?: "Auto";val cinematic=p.getString("cinematicEffect","Auto") ?: "Auto"
}
private fun gradient(look:String,pal:GamePalette,i:Int):List<Color> = if(look=="Classic")classic[Math.floorMod(i,classic.size)] else when(i%3){
    0->pal.board
    else->{val accent=if(i%3==1)pal.deep else pal.accent
        val k=if(look=="Neon"){if(i%3==1).72f else .48f}else .70f
        pal.board.map{lerp(it,accent,k)}}
}
@Composable internal fun GameVisualBackdrop(fingerprint:String,analysis:TrackAnalysis,palette:GamePalette,look:String,lyrics:List<LyricLine>,
    clock:()->Double,rate:()->Double,frame:()->Int,playing:Boolean,beatPulse:Boolean,modifier:Modifier=Modifier,
    impact:()->BoardImpact?={null},impactStyle:BoardImpactStyle=BoardImpactStyle()){
    val ctx=LocalContext.current.applicationContext;val options=remember{Preset(ctx.getSharedPreferences("rhythm-game",Context.MODE_PRIVATE))}
    val reduced=remember{Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)<=0f}
    var score by remember(analysis,options.sensitivity){mutableStateOf<GameFxTimeline?>(null)}
    LaunchedEffect(analysis,options.sensitivity){
        score=withContext(Dispatchers.Default){
            GameFxTimeline(analysis.attacks,analysis.loudness,analysis.bpm,options.sensitivity).also{
                if(options.particles=="Motion Mix" && !reduced)it.motionScore // Warm only requested cues off the UI/render thread.
            }
        }
    }
    val grain=remember(fingerprint){AmbientSeed(AmbientSeed.fromFingerprint(fingerprint))}
    val glyph=remember{android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply{
        color=android.graphics.Color.WHITE;alpha=22;textAlign=android.graphics.Paint.Align.CENTER
        typeface=android.graphics.Typeface.create("sans-serif-light",android.graphics.Typeface.NORMAL)
    }}
    var lyricPainter by remember(lyrics,options.semantic,options.colorWords){mutableStateOf<GameLyricPainter?>(null)}
    LaunchedEffect(ctx,lyrics,options.semantic,options.colorWords){
        lyricPainter=if(lyrics.isEmpty())null else withContext(Dispatchers.Default){GameLyricPainter(ctx,GameLyricScore(lyrics),options.semantic,options.colorWords)}
    }
    Canvas(modifier){
        frame()
        val t=clock().takeIf{it.isFinite()}?.coerceAtLeast(0.0) ?: 0.0;val speed=rate().coerceAtLeast(.01)
        val w=size.width;val h=size.height;if(w<=0f||h<=0f)return@Canvas
        val timeline=score
        val pulse=if(!reduced && beatPulse && playing)timeline?.pulse(t,speed) ?: 0.0 else 0.0
        val c=if(options.color)timeline?.color(t,speed)else null
        val from:List<Color>;val to:List<Color>;val phase:Float
        if(c!=null){from=gradient(look,palette,c.prior);to=gradient(look,palette,c.next);phase=if(reduced)1f else c.fraction.toFloat()}
        else if(look=="Classic"){
            val time=if(reduced)0.0 else t/12
            from=gradient(look,palette,time.toInt());to=gradient(look,palette,time.toInt()+1)
            phase=GameFxTimeline.smooth((time-floor(time)-.66)/.34).toFloat()
        }else{from=palette.board;to=from;phase=1f}
        val diagonal=Offset(w,h)
        if(c!=null && phase>0f && phase<1f && c.prior!=c.next){
            drawRect(Brush.linearGradient(from,Offset.Zero,diagonal))
            val cell=w/11f;val nx=ceil(w/cell/2).toInt()+1;val ny=ceil(h/cell/2).toInt()+1;val maxD=GameFxTimeline.distance(nx,ny)
            val mask=Path()
            for(y in -ny..ny)for(x in -nx..nx){
                val s=GameFxTimeline.scale(phase.toDouble(),x,y,maxD);if(s<.0001f)continue
                val side=cell*s+.04f;val center=Offset(w*.5f+x*cell,h*.5f+y*cell)
                mask.addRect(Rect(center-Offset(side/2,side/2),Size(side,side)))
            }
            clipPath(mask){drawRect(Brush.linearGradient(to,Offset.Zero,diagonal))}
        }else{
            val colors=if(phase==1f)to else if(phase==0f)from else from.zip(to){a,b->lerp(a,b,phase)}
            drawRect(Brush.linearGradient(colors,Offset.Zero,diagonal))
        }
        val glow=if(look=="Minimal").06f else .32f;val mid=if(look=="Minimal").02f else .06f
        drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha=glow),Color.White.copy(alpha=mid),Color.Transparent),Offset(w*.52f,h*.43f),h*.54f))
        val preset=grain.preset(options.particles)
        if(preset=="Motion Mix"){
            if(!reduced && timeline!=null){
                // Native uses the same Classic cycle or beat frame; contrast follows resting palette.
                val mix=if(c!=null)NativeMotionScore.ease(c.fraction).toFloat() else phase
                val displayed=from.zip(to){a,b->Color(a.red+(b.red-a.red)*mix,a.green+(b.green-a.green)*mix,a.blue+(b.blue-a.blue)*mix)}
                drawNativeMotion(timeline.motionScore.frame(t),options.density.toDouble(),
                    motionMixInk(look,palette,gradient(look,palette,0),displayed,c!=null),reduced)
            }
        }else{
            val motionTime=if(reduced)0.0 else t
            ambientSilhouettes(grain,look,pulse,motionTime,options.density,glyph)
            drawAmbientParticles(grain,preset,look,palette.accent,options.density,motionTime,pulse)
        }
        // The native legacy Minimal branch returns before the local hit bloom.
        if(look!="Minimal"||preset=="Motion Mix")drawBoardBackdropBloom(impact(),clock(),palette.accent,impactStyle,reduced)
        if(playing && clock()>=0 && lyricPainter!=null){
            val dark=look=="Classic" || look=="Minimal" || from.first().luminance()>.47f
            lyricPainter?.draw(drawContext.canvas.nativeCanvas,w,h,density,t,speed,options.lyricStyle,options.opacity,options.wordAnimation,
                reduced,if(dark)Color.Black.toArgb()else Color.White.toArgb(),palette.accent.toArgb(),options.kinetic,options.cinematic)
        }
    }
}

internal enum class GameSettingsFxScope { All, Appearance, Lyrics }

@Composable internal fun GameFxSettings(accent:Color,spectrum:Boolean,scope:GameSettingsFxScope=GameSettingsFxScope.All){
    val p=LocalContext.current.getSharedPreferences("rhythm-game",0)
    if(scope==GameSettingsFxScope.All){
        var show by remember{mutableStateOf(false)}
        GameFxDisclosure(tr("Visual effects"),"",show,accent,spectrum){show=!show}
        if(!show)return
    }
    @Composable fun choose(label:String,key:String,values:List<String>,default:String){
        var sel by remember(key){
            val stored=p.getString(key,default) ?: default
            mutableStateOf(if(key=="particlesKind")NativeMotionScore.canonicalPreset(stored) else stored)
        }
        GameFxChoice(tr(label),tr(sel),values.map{tr(it)},values.indexOf(sel),accent,spectrum){i->
            sel=values[i];p.edit().putString(key,sel).apply()
        }
    }
    @Composable fun toggle(label:String,key:String,default:Boolean){
        var value by remember(key){mutableStateOf(p.getBoolean(key,default))}
        GameSettingToggle(label,value,spectrum,accent){value=it;p.edit().putBoolean(key,it).apply()}
    }
    @Composable fun range(label:String,key:String,default:Float,range:ClosedFloatingPointRange<Float>){
        var value by remember(key){mutableFloatStateOf(p.getFloat(key,default))}
        val title=tr(label)
        Text(title+": "+(value*100).roundToInt()+"%",color=Color.White)
        GameFxSlider(title,value,range,accent,spectrum,{value=it},{p.edit().putFloat(key,value).apply()})
    }
    if(scope!=GameSettingsFxScope.Lyrics){
        choose("Particle preset","particlesKind",listOf("Auto")+types+listOf("Motion Mix","Off"),"Auto")
        range("Particles","particleDensity",1f,0f..1f);toggle("Beat-reactive color","reactiveColor",false)
        range("Sensitivity","colorSensitivity",.3f,0f..1f)
    }
    if(scope!=GameSettingsFxScope.Appearance){
        choose("Lyrics","lyricStyle",listOf("Wave","Slide Up","Kinetic","Cinematic"),"Wave")
        range("Lyrics visibility","lyricOpacity",.12f,.05f.. .22f);toggle("Sync to word timestamps","lyricWords",true)
        toggle("Semantic highlighting","semanticHighlight",true);toggle("Color words","colorWords",true)
        choose("Kinetic","kineticEffect",listOf("Auto","Split Reveal","Spring Type-In","Cube Horizontal","Cube Vertical"),"Auto")
        choose("Cinematic","cinematicEffect",listOf("Auto","Chromatic Burst","Morph Focus","3D Camera"),"Auto")
    }
}
