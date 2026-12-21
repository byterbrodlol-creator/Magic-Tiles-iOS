package dev.magictiles.android

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.settings.tr
import kotlin.math.*

@Composable internal fun Introduction(language: String, onLanguage: (String) -> Unit, openAccount: () -> Unit, finish: (Boolean) -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("interface",Context.MODE_PRIVATE) }
    val pages = listOf("language","welcome","account","profile","engine","appearance","ready")
    var current by rememberSaveable { mutableIntStateOf(0) }
    var tips by rememberSaveable { mutableStateOf(prefs.getBoolean("tips", true)) }
    var engine by rememberSaveable { mutableStateOf(prefs.getString("engine","Adaptive") ?: "Adaptive") }
    var style by rememberSaveable { mutableStateOf(prefs.getString("style","Spectrum") ?: "Spectrum") }
    var tileTheme by rememberSaveable { mutableStateOf(prefs.getString("theme","Classic") ?: "Classic") }
    val profile by remember { AccountClient.get(context) }.profile.collectAsState()
    val accent = MaterialTheme.colorScheme.primary
    BackHandler(enabled = current > 0) { current-- }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth().heightIn(min = 46.dp),verticalAlignment = Alignment.CenterVertically) {
            Text("MAGIC TILES / SPECTRUM", Modifier.weight(1f),fontSize = 12.sp,letterSpacing = 1.sp,fontWeight=FontWeight.Bold)
            TextButton(onClick = { finish(false) },modifier = Modifier.semantics { contentDescription = "Skip introduction" }) { Text(tr("onboard.skip")) }
        }
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(3.dp)) {
            pages.indices.forEach { Box(Modifier.weight(1f).height(4.dp).background(if(it<=current)accent else MaterialTheme.colorScheme.surface)) }
        }
        AnimatedContent(current,modifier=Modifier.weight(1f).widthIn(max=560.dp).fillMaxWidth(),label="orientation step",
            transitionSpec={ (fadeIn(tween(190))+slideInHorizontally(tween(190)){it/16}).togetherWith(fadeOut(tween(95))) }) { page ->
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical=16.dp), verticalArrangement=Arrangement.spacedBy(12.dp)) {
                val key = "onboard."+pages[page]
                Text(tr(key).uppercase(),fontWeight=FontWeight.Black,fontStyle=FontStyle.Italic,fontSize=30.sp,lineHeight=32.sp,
                    modifier=Modifier.semantics { heading() })
                Text(tr(key+".detail"),color=MaterialTheme.colorScheme.onSurfaceVariant)
                when(page) {
                    0 -> {
                        Globe(accent)
                        listOf("system" to tr("System"),"ru" to "Русский","en" to "English").forEach { (id,title) ->
                            IntroChoice(title,if(id=="system") tr("onboard.system.detail") else "",id==language){onLanguage(id)}
                        }
                    }
                    1 -> {
                        IntroEmblem(Icons.Default.MusicNote)
                        listOf("account","engine","appearance").forEach { InfoPanel(tr("onboard."+it)) }
                    }
                    2,3 -> {
                        IntroEmblem(Icons.Default.AccountCircle)
                        if (profile != null) {
                            InfoPanel(profile!!.optString("nickname")+"   @"+profile!!.optString("username"))
                        } else if (page == 3) Text(tr("onboard.profile.guest"))
                        Button(openAccount,Modifier.fillMaxWidth()) { Text(tr(if(page==3 && profile!=null) "onboard.profile.open" else "onboard.account.open")) }
                        if(page==2 && profile==null) OutlinedButton({current=3},Modifier.fillMaxWidth()) { Text(tr("onboard.account.guest")) }
                    }
                    4 -> {
                        IntroEmblem(Icons.Default.GraphicEq)
                        IntroChoice("Adaptive",tr("onboard.engine.adaptive"),engine=="Adaptive") {
                            engine="Adaptive"; prefs.edit().putString("engine",engine).apply()
                        }
                        IntroChoice("Phonon",tr("onboard.engine.phonon"),engine=="Phonon") {
                            engine="Phonon"; prefs.edit().putString("engine",engine).apply()
                        }
                    }
                    5 -> {
                        Text(tr("onboard.style"),fontWeight=FontWeight.Bold)
                        Row(horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                            listOf("Spectrum","Legacy").forEach { value -> FilterChip(selected=style==value,onClick={
                                style=value; prefs.edit().putString("style",value).apply()
                            },label={Text(value)}) }
                        }
                        Text(tr("onboard.theme"),fontWeight=FontWeight.Bold)
                        val palettes=listOf("Classic" to Color(0xffd5eca9),"Neon" to Color(0xffe684ff),"Glass" to Color(0xff9adcff),"Minimal" to Color.LightGray,
                            "Adaptive" to Color(0xffe8c19c),"Profile Adaptive" to Color(0xffa4bcfc))
                        palettes.chunked(3).forEach { row ->
                            Row(Modifier.fillMaxWidth(), horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                                row.forEach { (name,tint) ->
                                    Column(Modifier.weight(1f).border(if(tileTheme==name) 2.dp else 1.dp,if(tileTheme==name)accent else Color.DarkGray)
                                        .clickable { tileTheme=name; prefs.edit().putString("theme",name).apply() }.padding(7.dp)) {
                                        Row(Modifier.fillMaxWidth().height(40.dp),horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically) {
                                            repeat(3){Box(Modifier.weight(1f).fillMaxHeight(if(it==1).6f else 1f).background(tint))}
                                        }
                                        Text(tr(name),fontSize=12.sp,maxLines=2)
                                    }
                                }
                            }
                        }
                    }
                    6 -> {
                        IntroEmblem(Icons.Default.Check)
                        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).padding(14.dp),verticalAlignment=Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) { Text(tr("onboard.quick"),fontWeight=FontWeight.Bold);Text(tr("onboard.quick.detail"),fontSize=12.sp) }
                            Switch(tips,{tips=it})
                        }
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(vertical=8.dp), horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            if(current>0) OutlinedButton({current--},Modifier.heightIn(min=50.dp)) { Text(tr("onboard.back")) }
            Button(onClick={if(current==pages.lastIndex)finish(tips) else current++},modifier=Modifier.weight(1f).heightIn(min=50.dp),shape=RectangleShape) {
                Text(tr(if(current==pages.lastIndex)"onboard.finish" else "onboard.next").uppercase(),fontWeight=FontWeight.Bold)
            }
        }
    }
}

@Composable private fun InfoPanel(title:String) = Text(title,Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).padding(16.dp),fontWeight=FontWeight.Bold)
@Composable private fun IntroChoice(title:String,detail:String,chosen:Boolean,onClick:()->Unit) {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface)
        .border(if(chosen)1.5.dp else 0.dp,if(chosen)MaterialTheme.colorScheme.primary else Color.Transparent)
        .clickable(onClick=onClick).semantics{selected=chosen}.heightIn(min=52.dp).padding(horizontal=14.dp,vertical=8.dp),verticalAlignment=Alignment.CenterVertically) {
        Column(Modifier.weight(1f)){Text(title,fontWeight=FontWeight.SemiBold);if(detail.isNotEmpty()) Text(detail,fontSize=12.sp)}
        if(chosen) Icon(Icons.Default.Check,contentDescription=null,tint=MaterialTheme.colorScheme.primary)
    }
}
@Composable private fun IntroEmblem(icon:androidx.compose.ui.graphics.vector.ImageVector) {
    Box(Modifier.fillMaxWidth().height(136.dp).background(MaterialTheme.colorScheme.primary.copy(alpha=.07f)),contentAlignment=Alignment.Center) {
        Icon(icon,null,Modifier.size(58.dp),tint=MaterialTheme.colorScheme.primary)
    }
}

// Simplified decorative coastlines mirrored from FirstExperienceGlobe.swift.
private val land = listOf(
    listOf(-168 to 66,-145 to 70,-120 to 72,-95 to 77,-65 to 64,-60 to 48,-80 to 27,-98 to 18,-116 to 30,-124 to 45,-148 to 59,-168 to 66),
    listOf(-82 to 10,-65 to 11,-48 to 1,-35 to -7,-48 to -25,-57 to -38,-70 to -55,-76 to -31,-81 to -8,-82 to 10),
    listOf(-12 to 36,-9 to 47,10 to 60,28 to 71,60 to 73,100 to 77,142 to 67,174 to 63,157 to 48,140 to 35,122 to 20,108 to 9,100 to 20,80 to 8,66 to 23,48 to 30,35 to 43,18 to 39,-12 to 36),
    listOf(-17 to 32,5 to 37,30 to 31,45 to 12,39 to -16,28 to -34,12 to -34,0 to -12,-12 to 6,-17 to 32),
    listOf(112 to -11,137 to -12,153 to -24,151 to -39,126 to -36,113 to -24,112 to -11),
    listOf(-55 to 60,-30 to 68,-25 to 80,-50 to 83,-65 to 75,-55 to 60)
)
@Composable private fun Globe(accent:Color) {
    val transition=rememberInfiniteTransition(label="globe")
    val phase=transition.animateFloat(initialValue=0f,targetValue=(2*PI).toFloat(),
        animationSpec=infiniteRepeatable(tween(26400,easing=LinearEasing)),label="longitude")
    Canvas(Modifier.fillMaxWidth().height(166.dp).background(accent.copy(alpha=.06f))) {
        val r=size.minDimension*.35f
        val w=size.width/2;val h=size.height/2;val angle=phase.value.toDouble()
        fun path(values:Sequence<Pair<Double,Double>>,color:Color,line:Float) {
            val p=Path();var visible=false
            for((lon,lat) in values) {
                val lo=Math.toRadians(lon)+angle;val la=Math.toRadians(lat)
                val a=cos(la)*sin(lo);val b=sin(la)
                if(cos(la)*cos(lo)>=0) {
                    val x=w+r*(a*cos(-.27)-b*sin(-.27)).toFloat();val y=h-r*(a*sin(-.27)+b*cos(-.27)).toFloat()
                    if(visible)p.lineTo(x,y) else p.moveTo(x,y);visible=true
                } else visible=false
            }
            drawPath(p,color,style=Stroke(line))
        }
        for(lat in -60..60 step 30)path((0..360 step 4).asSequence().map{it.toDouble() to lat.toDouble()},accent.copy(alpha=.3f),1f)
        for(lon in 0 until 360 step 30)path((-90..90 step 4).asSequence().map{lon.toDouble() to it.toDouble()},accent.copy(alpha=.3f),1f)
        for(edge in land)path(edge.zipWithNext().asSequence().flatMap{(a,b)->(0..8).asSequence().map{i->val f=i/8.0;(a.first+(b.first-a.first)*f) to (a.second+(b.second-a.second)*f)}},accent.copy(alpha=.85f),1.6f)
        drawCircle(accent,r,style=Stroke(1.7f));drawCircle(accent.copy(alpha=.25f),r*1.14f,style=Stroke(1f))
        drawCircle(accent.copy(alpha=.2f),r*1.24f,style=Stroke(1f,pathEffect=PathEffect.dashPathEffect(floatArrayOf(3f,6f))))
    }
}

@Composable internal fun LearningCenter(onBack:()->Unit,onReplay:()->Unit) {
    val context=LocalContext.current;val prefs=remember{context.getSharedPreferences("interface",Context.MODE_PRIVATE)}
    val topics=remember{linkedMapOf(
        "song" to listOf("import","files","analysis","results","edit","source","find","recognize","save","lyricmode","difficulty","play"),
        "studio" to listOf("studio","tools","map","chartSave","lrc","vion"),
        "multi" to listOf("multi","room","modes","matchsong","share","ready"),
        "appearance" to listOf("appearance","themeStudio","beat","highlights"),
        "profile" to listOf("profile","security","friends"),
        "advanced" to listOf("audio","library","performance","cloud","language")
    )}
    var opened by rememberSaveable{mutableStateOf("")}
    var showTips by rememberSaveable{mutableStateOf(prefs.getBoolean("tips",true))}
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){Text(tr("onboard.help"),Modifier.weight(1f),fontWeight=FontWeight.Bold,fontSize=24.sp);TextButton(onBack){Text(tr("Close"))}}
        Text(tr("onboard.help.detail"))
        OutlinedButton(onReplay){Text(tr("onboard.replay"))}
        Row(verticalAlignment=Alignment.CenterVertically){Text(tr("onboard.quick"),Modifier.weight(1f));Switch(showTips,{showTips=it;prefs.edit().putBoolean("tips",it).apply()})}
        topics.forEach{(category,tips)->
            OutlinedButton({opened=if(opened==category)"" else category},Modifier.fillMaxWidth()){Text(tr("onboard.module."+category))}
            if(opened==category)tips.forEach{tip->
                Text(tr("onboard.tip."+tip),fontWeight=FontWeight.Bold);Text(tr("onboard.tip."+tip+".detail"),color=MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
