package dev.magictiles.android.settings

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.interaction.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.unit.*
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.sources.SourceBase
import dev.magictiles.android.sources.SourceSurface
import dev.magictiles.android.sources.sourceInk
import dev.magictiles.android.sources.sourceLighten
import dev.magictiles.android.sources.stiffness
import kotlinx.coroutines.delay

private val routeCurve=CubicBezierEasing(.16f,1f,.3f,1f)
private val switchCurve=CubicBezierEasing(.16f,.76f,.25f,1f)
private val grouped=Color(0xff1c1c1e)
private val paper=Color(0xfff4f4f1)
private val secondary=Color(0xffa6a8ad)
private val separators=Color.White.copy(alpha=.125f)

@Composable private fun Label(text:String,size:Int,color:Color=paper,weight:FontWeight=FontWeight.Normal,
    modifier:Modifier=Modifier,tracking:TextUnit=0.sp){
    BasicText(text,modifier,style=TextStyle(color=color,fontSize=size.sp,lineHeight=(size+3).sp,fontWeight=weight,letterSpacing=tracking))
}
@Composable internal fun <T> settingsPreference(p:SharedPreferences,key:String,read:()->T):State<T>{
    val reader by rememberUpdatedState(read)
    val result=remember(p,key){mutableStateOf(read())}
    DisposableEffect(p,key){
        val watch=SharedPreferences.OnSharedPreferenceChangeListener{_,changed->if(changed==key||changed==null)result.value=reader()}
        p.registerOnSharedPreferenceChangeListener(watch)
        result.value=reader()
        onDispose{p.unregisterOnSharedPreferenceChangeListener(watch)}
    }
    return result
}
@Composable internal fun settingsHomeAccent(p:SharedPreferences,apple:Boolean):Color{
    if(apple)return Color(1f,.19f,.33f)
    val context=LocalContext.current
    val mode by settingsPreference(p,"spectrumTheme"){p.getString("spectrumTheme","Classic")?:"Classic"}
    val game=remember(context){context.getSharedPreferences("interface",Context.MODE_PRIVATE)}
    val custom by settingsPreference(game,"game.looks.v1"){game.getString("game.looks.v1",null)}
    return remember(context,mode,custom){sourceLighten(GameLooks.resolve(mode,GameLooks.all(context)).accent)}
}

@Composable internal fun rememberSettingsTimer(p:SharedPreferences):Pair<Int,(Int)->Unit>{
    val deadline by settingsPreference(p,"sleepUntil"){p.getLong("sleepUntil",0)}
    val displayDeadline by settingsPreference(p,"settingsSleepDisplayDeadline"){p.getLong("settingsSleepDisplayDeadline",0)}
    val displayMinutes by settingsPreference(p,"settingsSleepDisplayPreset"){p.getInt("settingsSleepDisplayPreset",0)}
    var now by remember(deadline){mutableLongStateOf(System.currentTimeMillis())}
    LaunchedEffect(deadline){
        while(deadline>now){
            delay((deadline-now).coerceIn(1,60_000L));now=System.currentTimeMillis()
        }
    }
    return settingsTimerMinutes(deadline,now,displayDeadline,displayMinutes) to {m->
        require(m in settingsSleepPresets)
        val end=if(m==0)0L else System.currentTimeMillis()+m*60_000L
        p.edit().putLong("settingsSleepDisplayDeadline",end).putInt("settingsSleepDisplayPreset",m).putLong("sleepUntil",end).apply()
    }
}
// The pinned bundle's format strings use Swift printf placeholders.
@Composable private fun minutesLabel(m:Int,option:Boolean=false):String {
    if(m==0)return tr(if(option)"Offline timer off" else "Off")
    val locale=LocalConfiguration.current.locales[0]
    return tr("Offline minutes %lld").replace("%lld",String.format(locale,"%d",m))
}

@Composable internal fun SettingsHomeMenu(p:SharedPreferences,apple:Boolean,accent:Color,reduced:Boolean,onOpen:(SettingsCategory)->Unit){
    val crossfade by settingsPreference(p,"crossfade"){p.getBoolean("crossfade",false)}
    val seconds by settingsPreference(p,"crossfadeSeconds"){p.getFloat("crossfadeSeconds",5f)}
    val launchMusic by settingsPreference(p,"startupMusic"){p.getBoolean("startupMusic",false)}
    val locale=LocalConfiguration.current.locales[0]
    val (timer,_)=rememberSettingsTimer(p)
    val summary: @Composable (SettingsCategory)->String={item->
        when(item){
            SettingsCategory.Lyrics->tr("Sync to word timestamps")
            SettingsCategory.Crossfade->if(crossfade)String.format(locale,tr("%.1f s"),seconds) else tr("Off")
            SettingsCategory.Timer->minutesLabel(timer)
            SettingsCategory.Audio->tr("Volume")
            SettingsCategory.Startup->tr(if(launchMusic)"Open music player" else "Open game menu")
            SettingsCategory.LockScreen->tr("Cover artwork and favorites")
            SettingsCategory.Performance->tr("Animation and motion")
            SettingsCategory.Cloud->tr("Cloud music folders")+" · "+tr("Cloud backups")
            SettingsCategory.Telegram->tr("Connect music source")
            SettingsCategory.Help->tr("Controls and mode switching")
            SettingsCategory.Language->""
        }
    }
    Column(Modifier.fillMaxWidth().testTag("settings.home.sections"),verticalArrangement=Arrangement.spacedBy(if(apple)18.dp else 10.dp)){
        for(section in settingsSections(apple)){
            Column(verticalArrangement=Arrangement.spacedBy(if(apple)6.dp else 10.dp)){
                SettingsSectionHeading(section.title,apple)
                val style=if(apple)Modifier.clip(RoundedCornerShape(16.dp)).background(grouped) else Modifier
                Column(Modifier.fillMaxWidth().then(style).testTag("settings.section."+section.title),
                    verticalArrangement=Arrangement.spacedBy(if(apple)0.dp else 10.dp)){
                    section.rows.forEachIndexed{i,item->
                        if(apple&&i>0)Spacer(Modifier.padding(start=54.dp).fillMaxWidth().height(1.dp).background(separators))
                        SettingsCategoryRow(item,summary(item),apple,accent,crossfade,reduced){onOpen(item)}
                    }
                }
            }
        }
    }
}
@Composable internal fun SettingsSectionHeading(key:String,apple:Boolean){
    val label=tr(key);val locale=LocalConfiguration.current.locales[0]
    Label(if(apple)label else label.uppercase(locale),if(apple)13 else 11,secondary,FontWeight.SemiBold,
        Modifier.padding(start=if(apple)12.dp else 0.dp,top=if(apple)0.dp else 8.dp).semantics{heading()},
        tracking=if(apple)0.sp else 1.3.sp)
}
@Composable private fun SettingsCategoryRow(item:SettingsCategory,summary:String,apple:Boolean,accent:Color,
    crossfade:Boolean,reduced:Boolean,open:()->Unit){
    val tint=if(item==SettingsCategory.Crossfade&&!crossfade)secondary else accent
    val src=remember{MutableInteractionSource()}
    val down by src.collectIsPressedAsState()
    // Native .plain buttons keep 58pt row geometry while providing press feedback.
    val dim by animateFloatAsState(if(down).78f else 1f,if(reduced)snap() else tween(115),label="settings.row.press")
    Row(Modifier.fillMaxWidth().heightIn(min=58.dp).then(if(apple)Modifier else Modifier.background(SourceSurface))
        .clickable(src,null,role=Role.Button,onClick=open).testTag("settings.category."+item.key).padding(horizontal=12.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        if(!apple)Box(Modifier.size(2.dp,34.dp).background(accent))
        Box(Modifier.width(30.dp),contentAlignment=Alignment.Center){SettingsCategoryGlyph(item.key,tint,if(apple)20.dp else 24.dp,apple)}
        Column(Modifier.weight(1f).alpha(dim).padding(vertical=6.dp),verticalArrangement=Arrangement.spacedBy(4.dp)){
            Label(tr(item.title),if(apple)17 else 15,weight=if(apple)FontWeight.Normal else FontWeight.SemiBold)
            if(summary.isNotEmpty())Label(summary,if(apple)12 else 11,secondary)
        }
        SettingsCategoryGlyph("right",secondary,if(apple)15.dp else 18.dp)
    }
}
@Composable internal fun SettingsDestinationBody(reduced:Boolean,content:@Composable ColumnScope.()->Unit){
    val pos=remember{Animatable(if(reduced)1f else 0f)}
    LaunchedEffect(reduced){if(reduced)pos.snapTo(1f)else pos.animateTo(1f,tween(280,easing=routeCurve))}
    Column(Modifier.fillMaxWidth().graphicsLayer{alpha=pos.value;translationX=12.dp.toPx()*(1f-pos.value)}
        .testTag("settings.destination.body"),verticalArrangement=Arrangement.spacedBy(10.dp),content=content)
}
@Composable internal fun SettingsNativeToggle(title:String,value:Boolean,apple:Boolean,accent:Color,reduced:Boolean,
    key:String,change:(Boolean)->Unit){
    val x by animateFloatAsState(if(value)1f else 0f,if(reduced)snap() else tween(260,easing=switchCurve),label="settings.switch.thumb")
    val track=if(apple)CircleShape else RectangleShape
    val row=if(apple)Modifier.clip(RoundedCornerShape(16.dp)).background(grouped).padding(horizontal=14.dp)else Modifier
    Row(Modifier.fillMaxWidth().heightIn(min=if(apple)50.dp else 52.dp)
        .toggleable(value,remember{MutableInteractionSource()},null,role=Role.Switch,onValueChange=change)
        .testTag("settings.toggle."+key).then(row),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        Label(tr(title),if(apple)17 else 15,weight=if(apple)FontWeight.Normal else FontWeight.Bold,modifier=Modifier.weight(1f))
        Box(Modifier.size(if(apple)51.dp else 42.dp,if(apple)31.dp else 23.dp)
            .background(lerp(Color.White.copy(alpha=.18f),accent,x),track)){
            Box(Modifier.offset(x=(if(apple)2f+20f*x else 3f+19f*x).dp).align(Alignment.CenterStart)
                .size(if(apple)27.dp else 15.dp).background(if(apple)Color.White else lerp(Color.White,Color(0xff141519),x),track))
        }
    }
}
@Composable internal fun SettingsTimerOptions(minutes:Int,apple:Boolean,accent:Color,onChoice:(Int)->Unit){
    val group=if(apple)Modifier.clip(RoundedCornerShape(16.dp)).background(grouped)else Modifier
    Column(Modifier.fillMaxWidth().then(group).selectableGroup(),verticalArrangement=Arrangement.spacedBy(if(apple)0.dp else 10.dp)){
        settingsSleepPresets.forEachIndexed{i,m->
            if(apple&&i>0)Spacer(Modifier.padding(start=14.dp).fillMaxWidth().height(1.dp).background(separators))
            val selected=m==minutes
            val ink=if(!apple&&selected)sourceInk(accent)else paper
            Row(Modifier.fillMaxWidth().heightIn(min=if(apple)48.dp else 44.dp)
                .then(if(apple)Modifier else Modifier.background(if(selected)accent else SourceSurface))
                .selectable(selected,remember{MutableInteractionSource()},null,role=Role.RadioButton){onChoice(m)}
                .testTag("settings.timer."+m).padding(horizontal=if(apple)14.dp else 12.dp),
                horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
                Label(minutesLabel(m,true),17,ink,modifier=Modifier.weight(1f))
                if(selected)SettingsCategoryGlyph("check",if(apple)accent else ink,19.dp)
            }
        }
    }
}
@Composable internal fun SettingsNativeSlider(title:String,value:Float,key:String,apple:Boolean,accent:Color,reduced:Boolean,
    bounds:ClosedFloatingPointRange<Float>,onValue:(Float)->Unit){
    val span=bounds.endInclusive-bounds.start
    var dragging by remember{mutableStateOf(false)}
    val label=tr(title)
    val thumb by animateFloatAsState(if(dragging&&!reduced&&!apple)1.16f else 1f,
        if(reduced)snap()else spring(.69f,stiffness(.25)),label="settings.slider.thumb")
    val setter by rememberUpdatedState(onValue)
    fun set(raw:Float){setter(raw.coerceIn(bounds))}
    val thumbWidth=if(apple)27.dp else 20.dp
    val step=span/20f
    Canvas(Modifier.fillMaxWidth().height(44.dp).testTag("settings.slider."+key)
        .semantics{contentDescription=label;progressBarRangeInfo=ProgressBarRangeInfo(value,bounds);setProgress{set(it);true}}
        .onKeyEvent{e->if(e.type==KeyEventType.KeyDown&&(e.key==Key.DirectionLeft||e.key==Key.DirectionRight)){
            set(value+if(e.key==Key.DirectionRight)step else -step);true}else false}
        .focusable()
        .pointerInput(key,bounds,thumbWidth){
            detectTapGestures{pt->
                val half=thumbWidth.toPx()/2f
                set(bounds.start+span*((pt.x-half)/(size.width-2*half).coerceAtLeast(1f)).coerceIn(0f,1f))
            }
        }.pointerInput(key,bounds,thumbWidth){
            fun from(x:Float):Float{
                val half=thumbWidth.toPx()/2f
                return bounds.start+span*((x-half)/(size.width-2*half).coerceAtLeast(1f)).coerceIn(0f,1f)
            }
            detectHorizontalDragGestures(onDragStart={dragging=true;set(from(it.x))},
                onDragEnd={dragging=false},onDragCancel={dragging=false}){change,_->set(from(change.position.x))}
        }){
        val w=thumbWidth.toPx();val x=w*.5f;val y=size.height*.5f;val travel=(size.width-w).coerceAtLeast(1f)
        val pos=travel*((value-bounds.start)/span).coerceIn(0f,1f);val h=if(apple)4.dp.toPx()else 6.dp.toPx()
        if(apple){
            drawRoundRect(Color.White.copy(alpha=.19f),Offset(x,y-h/2f),Size(travel,h),CornerRadius(h/2f))
            if(pos>0f)drawRoundRect(accent,Offset(x,y-h/2f),Size(pos,h),CornerRadius(h/2f))
            drawCircle(paper,w/2f,Offset(x+pos,y))
        }else{
            drawRect(SourceBase,Offset(x,y-h/2f),Size(travel,h));drawRect(accent,Offset(x,y-h/2f),Size(pos,h))
            val ht=22.dp.toPx();val l=pos;val t=y-ht/2f;val cut=ht*.15f
            scale(thumb,thumb,Offset(x+pos,y)){
                drawPath(Path().apply{moveTo(l+cut,t);lineTo(l+w,t);lineTo(l+w-cut,t+ht);lineTo(l,t+ht);close()},accent)
                drawRect(sourceInk(accent),Offset(x+pos-1.dp.toPx(),y-5.dp.toPx()),Size(2.dp.toPx(),10.dp.toPx()))
            }
        }
    }
}

@Composable internal fun SettingsDetailToggle(p:SharedPreferences,apple:Boolean,accent:Color,reduced:Boolean,
    key:String,title:String,default:Boolean){
    val value by settingsPreference(p,key){p.getBoolean(key,default)}
    SettingsNativeToggle(title,value,apple,accent,reduced,key){p.edit().putBoolean(key,it).apply()}
}

@Composable internal fun SettingsDetailLevel(p:SharedPreferences,apple:Boolean,accent:Color,reduced:Boolean,
    key:String,title:String,default:Float,bounds:ClosedFloatingPointRange<Float> =0f..1f,showPercent:Boolean=false){
    val value by settingsPreference(p,key){p.getFloat(key,default).coerceIn(bounds)}
    Column(Modifier.fillMaxWidth()){
        if(showPercent||bounds!=0f..1f){
            val locale=LocalConfiguration.current.locales[0]
            val formatted=when(key){
                "crossfadeSeconds"->String.format(locale,tr("%.1f s"),value)
                "silenceDB"->if(value<=-80f)tr("Off")else tr("%lld dB").replace("%lld",String.format(locale,"%d",kotlin.math.round(value).toInt()))
                else->java.text.NumberFormat.getPercentInstance(locale).format(value.toDouble())
            }
            Row(verticalAlignment=Alignment.CenterVertically){
                Label(tr(title),15,weight=FontWeight.SemiBold,modifier=Modifier.weight(1f))
                Label(formatted,15,secondary,modifier=Modifier.clearAndSetSemantics{})
            }
        }else SettingsSectionHeading(title,false)
        SettingsNativeSlider(title,value,key,apple,accent,reduced,bounds){
            p.edit().putFloat(key,it).apply()
        }
    }
}
