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
    val particles=p.getString("particlesKind","Auto") ?: "Auto"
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
private fun DrawScope.polygon(center:Offset,r:Float,sides:Int,angle:Double,ink:Color,star:Boolean=false){
    val path=Path()
    for(i in 0 until sides){val a=angle+i*PI*2/sides;val v=if(star&&i%2==1)r*.19f else r;val x=center.x+v*cos(a).toFloat();val y=center.y+v*sin(a).toFloat()
        if(i==0)path.moveTo(x,y)else path.lineTo(x,y)}
    path.close();drawPath(path,ink)
}
private class Grain(seed:Int){
    val data=Array(64){i->DoubleArray(10){j->val x=sin((i*137+(70+j)*271+19+seed)*12.9898)*43758.5453;x-floor(x)}}
}
private fun DrawScope.particles(preset:String,grains:Grain,score:GameFxTimeline,theme:String,palette:GamePalette,density:Float,t:Double,pulse:Double){
    if(density<=0f||preset=="Off")return
    val w=size.width;val h=size.height
    val ink=if(theme=="Minimal")Color.Black else Color.White
    val scale=density*(if(preset=="Dust")52 else if(preset=="Confetti")25 else if(preset=="Classic")44 else 38)
    if(preset=="Motion Mix"){
        val ci=score.motion(t);val cue=score.composition.getOrNull(ci) ?: return
        val j=score.attacks.binarySearchBy(t){it.time}.let{if(it<0)-it-2 else it}
        val latest=score.attacks.getOrNull(j) ?: return;val quiet=t-latest.time
        if(quiet>=3.2)return
        val visibility=(1-GameFxTimeline.smooth((quiet-2.95)/.25)).toFloat()
        val p=GameFxTimeline.smooth((t-cue.t)/cue.duration);val prev=score.composition.getOrNull(ci-1)?.style ?: cue.style
        val n=(8+14*density).roundToInt();val cx=w*.5f;val cy=h*.46f
        fun layout(style:Int,i:Int):Offset{
            val f=i.toDouble()/n;val swing=t*.65;val a=f*2*PI+swing
            val v=when(style){
                0->(cos(a)*(.12+.26*f)) to (sin(a)*.15)
                1->((if(i%2==0)-1 else 1)*(.08+.27*f)) to ((f-.5)*.44)
                2->(cos(a)*(.24+.08*sin(3*a))) to (sin(a)*(.15+.04*cos(3*a)))
                3->(((i%5)-2)*.12) to ((i/5-(n/5)*.5)*.07)
                4->((f-.5)*.73) to (sin(f*PI*2+swing)*.10+(f-.5)*.2)
                5->((i%3-1)*.21+sin(f*8+swing)*.035) to ((f-.5)*.5)
                else->(cos(a)*.34) to (sin(a)*.065+sin(a*2)*.033)
            };return Offset(cx+(v.first*w).toFloat(),cy+(v.second*h).toFloat())
        }
        for(i in 0 until n){val a=layout(prev,i);val b=layout(cue.style,i);val c=a+(b-a)*p.toFloat()
            val depth=if(cue.style==6)(.55+.45*(1+sin(i.toDouble()/n*PI*2+t*.65))*.5).toFloat() else 1f
            val col=if(theme=="Classic"||theme=="Minimal")Color(0xff362b4c) else if(i%3==0)palette.accent else ink
            polygon(c,w*(.014f+.012f*(i%3))*depth*(1+pulse*.16).toFloat(),if(cue.style==3||cue.style==1)4 else if(cue.style==4)3 else 6,t*.32+i,col.copy(alpha=(.13f+.1f*depth)*visibility))
        };return
    }
    for(i in 0 until scale.toInt().coerceAtMost(64)){
        val v=grains.data[i];val speed=.018+v[0]*.055;val age=v[1]+t*speed;val life=age-floor(age)
        val x=(w*v[3]+sin(t*(.15+v[2]*.45)+i*1.6)*w*.035).toFloat();val margin=w*.06f
        val y=if(i%3==0)-margin+(h+2*margin)*life.toFloat() else h+margin-(h+2*margin)*life.toFloat()
        val kind=when(preset){"Dust"->0;"Sparkles"->if(i%3==0)1 else 0;"Confetti"->2+i%3;"Orbits"->if(i%3==0)0 else 5;"Classic"->if(i<18)2+i%2 else 1;else->abs((score.seed%97+i*17)%6)}
        val radius=((1+v[4]*(if(kind==0)2.4 else 5.2))*(1+pulse*.10)).toFloat()*this.density
        val alpha=((.12+v[6]*.25)*minOf(1.0,life*8,(1-life)*8)*(.68+.32*sin(t*(.9+v[5]*2)+i*1.8))).toFloat()
        val col=(if(theme=="Minimal"||i%4!=0)ink else palette.accent).copy(alpha=alpha)
        val c=Offset(x,y);val spin=v[7]*2*PI+t*(.18+v[8]*.7)*(if(i%2==0)1 else -1)
        when(kind){0->drawCircle(col,radius,c);1->polygon(c,radius*1.65f,8,spin,col,true);5->drawCircle(col,radius,c,style=Stroke(1.dp.toPx()));else->polygon(c,radius,if(kind==2)3 else if(kind==3)4 else 6,spin,col)}
    }
}

@Composable internal fun GameVisualBackdrop(analysis:TrackAnalysis,palette:GamePalette,look:String,lyrics:List<LyricLine>,
    clock:()->Double,rate:()->Double,frame:()->Int,playing:Boolean,beatPulse:Boolean,modifier:Modifier=Modifier){
    val ctx=LocalContext.current.applicationContext;val options=remember{Preset(ctx.getSharedPreferences("rhythm-game",Context.MODE_PRIVATE))}
    val reduced=remember{Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)<=0f}
    var score by remember(analysis,options.sensitivity){mutableStateOf<GameFxTimeline?>(null)}
    LaunchedEffect(analysis,options.sensitivity){
        score=withContext(Dispatchers.Default){GameFxTimeline(analysis.attacks,analysis.loudness,analysis.bpm,options.sensitivity)}
    }
    val grain=remember(score?.seed){Grain(score?.seed ?: 0)}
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
        val glow=(if(look=="Minimal").06f else .25f)+(pulse*.08).toFloat()
        drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha=glow),Color.White.copy(alpha=glow*.19f),Color.Transparent),Offset(w*.52f,h*.43f),h*.54f))
        val preset=if(options.particles=="Auto")types[Math.floorMod(timeline?.seed ?: 0,types.size)]else options.particles
        if(preset!="Motion Mix" && preset!="Off" && look!="Minimal"){
            for(i in 0..4){
                val x=(i*w*.54-w*1.1+sin((if(reduced)0.0 else t)*.085)*w*.15).toFloat()
                val facet=Path().apply{moveTo(x,0f);lineTo(x+w*.28f,0f);lineTo(x+w*1.48f,h);lineTo(x+w*1.20f,h);close()}
                drawPath(facet,if(i%2==0)Color.White.copy(alpha=.085f) else Color.Black.copy(alpha=.06f))
            }
        }
        if(timeline!=null && (!reduced || preset!="Motion Mix"))particles(preset,grain,timeline,look,palette,options.density,if(reduced)0.0 else t,pulse)
        if(playing && clock()>=0 && lyricPainter!=null){
            val dark=look=="Classic" || look=="Minimal" || from.first().luminance()>.47f
            lyricPainter?.draw(drawContext.canvas.nativeCanvas,w,h,density,t,speed,options.lyricStyle,options.opacity,options.wordAnimation,
                reduced,if(dark)Color.Black.toArgb()else Color.White.toArgb(),palette.accent.toArgb(),options.kinetic,options.cinematic)
        }
    }
}

@Composable internal fun GameFxSettings(){
    val p=LocalContext.current.getSharedPreferences("rhythm-game",0)
    var show by remember{mutableStateOf(false)}
    TextButton(onClick={show=!show}){Text(tr("Visual effects")+"  "+if(show)"▴" else "▾")}
    if(!show)return
    @Composable fun choose(label:String,key:String,values:List<String>,default:String){
        var sel by remember(key){mutableStateOf(p.getString(key,default) ?: default)};var up by remember{mutableStateOf(false)}
        Box{TextButton(onClick={up=true}){Text(tr(label)+": "+tr(sel))}
            DropdownMenu(expanded=up,onDismissRequest={up=false}){values.forEach{v->DropdownMenuItem(text={Text(tr(v))},onClick={sel=v;p.edit().putString(key,v).apply();up=false})}}}
    }
    @Composable fun toggle(label:String,key:String,default:Boolean){
        var value by remember(key){mutableStateOf(p.getBoolean(key,default))}
        ListItem(headlineContent={Text(tr(label))},trailingContent={Switch(value,{value=it;p.edit().putBoolean(key,it).apply()})})
    }
    @Composable fun range(label:String,key:String,default:Float,range:ClosedFloatingPointRange<Float>){
        var value by remember(key){mutableFloatStateOf(p.getFloat(key,default))}
        Text(tr(label)+": "+(value*100).roundToInt()+"%");Slider(value,{value=it},onValueChangeFinished={p.edit().putFloat(key,value).apply()},valueRange=range)
    }
    choose("Particle preset","particlesKind",listOf("Auto")+types+listOf("Motion Mix","Off"),"Auto")
    range("Particles","particleDensity",1f,0f..1f);toggle("Beat-reactive color","reactiveColor",false)
    range("Sensitivity","colorSensitivity",.3f,0f..1f)
    choose("Lyrics","lyricStyle",listOf("Wave","Slide Up","Kinetic","Cinematic"),"Wave")
    range("Lyrics visibility","lyricOpacity",.12f,.05f.. .22f);toggle("Sync to word timestamps","lyricWords",true)
    toggle("Semantic highlighting","semanticHighlight",true);toggle("Color words","colorWords",true)
    choose("Kinetic","kineticEffect",listOf("Auto","Split Reveal","Spring Type-In","Cube Horizontal","Cube Vertical"),"Auto")
    choose("Cinematic","cinematicEffect",listOf("Auto","Chromatic Burst","Morph Focus","3D Camera"),"Auto")
}
