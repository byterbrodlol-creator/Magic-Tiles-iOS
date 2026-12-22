package dev.magictiles.android.settings

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlin.math.*

@Composable internal fun DailyPanel(w:WeekReport,p:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean) {
    var style by rememberSaveable{mutableIntStateOf(1)}
    var day by rememberSaveable(w.first.toEpochDay()){mutableIntStateOf(-1)}
    val d=if(day<0)w.peakDay else day
    val k=skin();val accent=weeklyAccent(k)
    val viewport=LocalConfiguration.current
    val landscape=viewport.screenHeightDp<=510 && viewport.screenWidthDp>=540
    val small=viewport.screenWidthDp<=365 || landscape && viewport.screenWidthDp<=706
    val edge=if(!k.apple)0.dp else if(k.glass)16.dp else 15.dp
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius))
        .background(if(k.apple)k.panel else Color.Transparent).padding(start=edge,end=edge,bottom=edge,top=if(!k.apple)0.dp else if(k.glass)11.dp else 10.dp)) {
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
            val title=tr("Weekly by day")
            val titleSize=if(viewport.screenWidthDp<=370)19 else 22
            Text(if(k.apple)title else title.uppercase(viewport.locales[0]),Modifier.weight(1f).semantics{heading()},
                color=k.ink,fontSize=titleSize.sp,lineHeight=(titleSize*1.05f).sp,
                fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,
                fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,
                letterSpacing=(-titleSize*(if(k.apple).034f else .036f)).sp,maxLines=2)
            WeeklyChartSwitch(style,small,motion){style=it}
        }
        Spacer(Modifier.height(10.dp))
        if(style!=2) {
            Row(Modifier.fillMaxWidth().heightIn(min=23.dp).testTag("weekly.day.selected").semantics(mergeDescendants=true){},verticalAlignment=Alignment.CenterVertically){
                Text(weeklyDay(d,true),Modifier.weight(1f),fontSize=if(viewport.screenWidthDp<=370)13.sp else 15.sp,fontWeight=FontWeight.Bold,color=k.ink,maxLines=1)
                Text(displayTime(w.days[d],hours),fontWeight=FontWeight.Bold,color=accent,fontSize=13.sp)
                if(compare){
                    val diff=dayMinutes(w,d)-dayMinutes(p,d)
                    Text("  ("+(if(diff>0)"+" else "")+displayMinutes(diff,false)+")",color=k.muted,fontSize=11.sp,modifier=Modifier.testTag("weekly.day.delta"))
                }
            }
            val leader=w.dayLeader(d)
            Spacer(Modifier.height(3.dp))
            Text(leader?.let{(if(d==w.peakDay)tr("Weekly day peak")+" · " else "")+it.title+(if(it.subtitle.isNotBlank())" — "+it.subtitle else "")}?: "—",
                Modifier.heightIn(min=20.dp),fontSize=12.sp,lineHeight=15.sp,color=k.muted,maxLines=2,overflow=TextOverflow.Ellipsis)
            Spacer(Modifier.height(if(style==1)9.dp else 12.dp))
        }
        when(style) {
            0 -> DayGraph(w,p,compare,d,hours){day=it}
            1 -> DayRing(w,d,hours,small,motion){day=it}
            else -> DayTable(w,p,d,compare,hours){day=it}
        }
    }
}

private fun dayMinutes(w:WeekReport,d:Int)=(w.days[d]/60).roundToInt()

/** Handle horizontal scrubbing without stealing ordinary vertical scrolling. */
private fun Modifier.scrub(token:Any,drag:Boolean=true,onPosition:(Offset,IntSize)->Unit):Modifier =
    pointerInput(token){detectTapGestures{onPosition(it,size)}}
        .then(if(!drag)Modifier else Modifier.pointerInput(token){
            detectDragGestures(onDragStart={onPosition(it,size)}){change,_->onPosition(change.position,size);change.consume()}
        })

@Composable private fun DayGraph(w:WeekReport,p:WeekReport,compare:Boolean,day:Int,hours:Boolean,select:(Int)->Unit) {
    val k=skin();val accent=weeklyAccent(k)
    val scale=max(w.days.maxOrNull()?:0.0,if(compare)p.days.maxOrNull()?:0.0 else 0.0).coerceAtLeast(1.0)
    val choose by rememberUpdatedState(select)
    val weekLabel=tr("Weekly graph")
    Column(verticalArrangement=Arrangement.spacedBy(4.dp)) {
        Canvas(Modifier.fillMaxWidth().height(116.dp).testTag("weekly.day.graph").scrub(w.first){pos,size->
            if(size.width>0)choose((pos.x*7/size.width).toInt().coerceIn(0,6))
        }.semantics{contentDescription=weekLabel}) {
            val pitch=size.width/7
            val zero=size.height-6.dp.toPx()
            fun point(i:Int,sec:Double)=Offset((i+.5f)*pitch,zero-(sec/scale*zero*.92f).toFloat())
            repeat(4){i-> val y=zero*(1f-i/4f);drawLine(k.ink.copy(alpha=.12f),Offset(0f,y),Offset(size.width,y),1.dp.toPx()) }
            if(compare) w.days.indices.forEach{i->
                val level=point(i,p.days[i])
                drawLine(k.muted.copy(alpha=.72f),level.copy(x=level.x-pitch*.30f),level.copy(x=level.x+pitch*.30f),1.25.dp.toPx())
            }
            if(k.glass) {
                val pts=w.days.mapIndexed{ i,secs->point(i,secs) }
                val line=Path().apply{
                    moveTo(pts.first().x,pts.first().y)
                    pts.zipWithNext().forEach{(a,b)->val x=(a.x+b.x)/2;cubicTo(x,a.y,x,b.y,b.x,b.y)}
                }
                val fill=Path().apply{ addPath(line);lineTo(pts.last().x,zero);lineTo(pts.first().x,zero);close() }
                drawPath(fill,Brush.verticalGradient(listOf(accent.copy(alpha=.44f),Color.Transparent)))
                drawPath(line,accent,style=Stroke(2.dp.toPx()))
                pts.forEachIndexed{i,pt->drawCircle(if(i==day)k.ink else accent,(if(i==day)5.dp else 2.5.dp).toPx(),pt)}
            } else w.days.forEachIndexed{i,value->
                val point=point(i,value);val width=pitch*(if(k.apple).48f else .62f)
                val rect=Offset(point.x-width/2,point.y);val side=Size(width,max(1.dp.toPx(),zero-point.y))
                val color=if(i==day)k.ink else accent.copy(alpha=.73f)
                if(k.apple)drawRoundRect(color,rect,side,CornerRadius(5.dp.toPx()))
                else {
                    drawRect(color.copy(alpha=.32f),rect,side)
                    val step=4.dp.toPx();var y=rect.y
                    while(y<zero){drawLine(color,Offset(rect.x,y),Offset(rect.x+width,y),1.dp.toPx());y+=step}
                }
            }
        }
        Row{ repeat(7){i->
            val desc=weeklyDay(i,true)+", "+displayTime(w.days[i],hours)
            Box(Modifier.weight(1f).heightIn(min=36.dp).selectable(i==day){select(i)}.semantics{contentDescription=desc},contentAlignment=Alignment.Center){
                Text(weeklyDay(i),fontSize=11.sp,color=if(i==day)accent else k.muted,maxLines=1)
            }
        }}
        if(compare)Text(tr("Weekly this week")+"  ·  "+tr("Weekly last week"),color=k.muted,fontSize=11.sp,modifier=Modifier.testTag("weekly.graph.legend"))
    }
}

@Composable private fun DayRing(w:WeekReport,day:Int,hours:Boolean,small:Boolean,motion:Boolean,select:(Int)->Unit) {
    val k=skin();val accent=weeklyAccent(k)
    val colors=(if(k.apple)listOf(0xffffa076,0xfff5ce78,0xff63d9bd,0xff65baff,0xffa39bff,0xffff5377,0xfffb93ca)
        else listOf(0xfff3cc8f,0xfff493a9,0xffccabfb,0xff9ab8ff,0xff76d5dc,0xffdcf8a5,0xff86d9a5)).mapIndexed{ i,n->if(!k.apple && i==5)accent else Color(n)}
    val sectors=w.days.map{(w.share(it)*360).toFloat()}
    val chooser by rememberUpdatedState(select)
    var entered by remember(w.first){mutableStateOf(false)}
    LaunchedEffect(w.first){entered=true}
    val enter=CubicBezierEasing(.18f,.86f,.26f,1f)
    val revealed by animateFloatAsState(if(entered||!motion)1f else 0f,if(motion)tween(410,easing=enter)else snap(),label="Weekly ring entry")
    val gap=if(small)7.dp else 12.dp
    BoxWithConstraints(Modifier.fillMaxWidth()){
        val available=(maxWidth-gap).coerceAtLeast(0.dp)
        val keyWidth=(available/2.38f).coerceAtLeast(if(small)100.dp else 114.dp).coerceAtMost(available)
        val side=(available-keyWidth).coerceAtMost(214.dp)
        val ringHeight=side.coerceAtLeast(if(small)182.dp else 203.dp)
        Row(Modifier.fillMaxWidth().heightIn(min=ringHeight),horizontalArrangement=Arrangement.spacedBy(gap),verticalAlignment=Alignment.CenterVertically) {
        Box(Modifier.width(available-keyWidth),contentAlignment=Alignment.Center){
            Canvas(Modifier.size(side).scrub(w){pt,size->
                val side=min(size.width,size.height)
                val x=(pt.x-size.width/2f)/side;val y=(pt.y-size.height/2f)/side
                if(hypot(x,y) in 0.215f..0.56f) {
                    val angle=((atan2(x,-y)*180/PI)+360)%360
                    var end=0f
                    val index=sectors.indexOfFirst{end+=it;angle<end}
                    if(index>=0)chooser(index)
                }
            }) {
                val r=size.minDimension
                val inx=r*.105f
                val ring=Size(r-2*inx,r-2*inx)
                if(w.totalSeconds==0.0)drawArc(k.ink.copy(alpha=if(k.apple).16f else .22f),0f,360f,false,Offset(inx,inx),ring,style=Stroke(r*.115f))
                var angle=-90f
                sectors.forEachIndexed{i,sweep->
                    if(sweep>0) {
                        val shift=if(i==day)r*.02f else 0f
                        val direction=(angle+sweep/2)*PI/180
                        val offset=Offset(inx+shift*cos(direction).toFloat(),inx+shift*sin(direction).toFloat())
                        val gap=min(2.7f,sweep/4)
                        drawArc(colors[i].copy(alpha=if(i==day)1f else .82f),angle+gap/2,(sweep-gap)*revealed,false,offset,ring,style=Stroke(r*(if(i==day).15f else .115f)))
                    }
                    angle+=sweep
                }
            }
            Column(horizontalAlignment=Alignment.CenterHorizontally){
                val share=weeklyFormat("%.1f",w.share(w.days[day])*100).removeSuffix(".0").removeSuffix(",0")+"%"
                Text(share,color=k.ink,fontSize=if(small)21.sp else (LocalConfiguration.current.screenWidthDp*.07f).coerceIn(23f,31f).sp,fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic)
                Text(tr("Weekly share caption"),color=k.muted,fontSize=if(small)10.5.sp else 12.sp)
            }
        }
        Column(Modifier.width(keyWidth)){
            repeat(7){i->
                val active=i==day
                val keyAlpha by animateFloatAsState(if(entered||!motion)1f else 0f,if(motion)tween(410,delayMillis=i*32,easing=enter)else snap(),label="Weekday legend")
                val duration=displayTime(w.days[i],hours)
                Row(Modifier.graphicsLayer{alpha=keyAlpha;translationY=(1f-keyAlpha)*5.dp.toPx()}.clip(RoundedCornerShape(if(k.apple)6.dp else 0.dp)).background(if(active)k.ink.copy(alpha=.08f) else Color.Transparent)
                    .fillMaxWidth().heightIn(min=if(small)26.dp else 29.dp).selectable(active){select(i)}.testTag("weekly.day.ring.$i").padding(horizontal=6.dp),
                    horizontalArrangement=Arrangement.spacedBy(5.dp),verticalAlignment=Alignment.CenterVertically){
                    Box(Modifier.size(8.dp).background(colors[i],RoundedCornerShape(if(k.apple)3.dp else 0.dp)))
                    Text(weeklyDay(i),Modifier.weight(1f),color=k.ink,fontSize=12.sp,maxLines=1)
                    Text(duration,color=if(active)colors[i] else k.muted,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
            }
        }
    }
    }
}
@Composable private fun DayTable(w:WeekReport,p:WeekReport,day:Int,compare:Boolean,hours:Boolean,select:(Int)->Unit) {
    val k=skin();val accent=weeklyAccent(k)
    @Composable fun line(title:String,time:String,plays:String,delta:String?,i:Int) {
        val active=i==day;val main=when{active->accent;i==-1->k.muted;else->k.ink}
        val m=if(i in 0..6)Modifier.selectable(active){select(i)} else Modifier
        Row(Modifier.fillMaxWidth().then(m).heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
            Text(title,Modifier.weight(.85f),color=main,fontSize=12.sp,fontWeight=if(i<0)FontWeight.Bold else FontWeight.Medium,maxLines=1)
            Text(time,Modifier.weight(1f),color=main,fontSize=12.sp,maxLines=1)
            Text(plays,Modifier.weight(.63f),color=main,fontSize=12.sp,maxLines=1)
            if(delta!=null)Text(delta,Modifier.weight(.85f).testTag(if(i==-1)"weekly.table.delta.header" else "weekly.table.delta.$i"),color=k.muted,fontSize=12.sp,maxLines=1)
        }
    }
    Column(Modifier.testTag("weekly.day.table")){
        line(tr("Weekly day"),tr("Weekly time"),tr("Weekly starts"),if(compare)tr("Weekly difference")else null,-1)
        repeat(7){i->
            Box(Modifier.fillMaxWidth().height(1.dp).background(k.muted.copy(alpha=.18f)))
            line(weeklyDay(i),displayTime(w.days[i],hours),w.dailyPlays[i].toString(),if(compare)weeklyDelta(dayMinutes(w,i)-dayMinutes(p,i)) else null,i)
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(k.muted.copy(alpha=.22f)))
        line(tr("Weekly total"),displayMinutes(w.minutes,hours),w.plays.toString(),if(compare)weeklyDelta(w.minutes-p.minutes) else null,-2)
    }
}
private fun hourRange(hour:Int):String="%02d:00–%02d:00".format(LocaleRoot,hour,(hour+1)%24)
private val LocaleRoot=java.util.Locale.ROOT
@Composable internal fun HourlyPanel(w:WeekReport) {
    val k=skin();val accent=weeklyAccent(k)
    var selected by rememberSaveable(w.first.toEpochDay()){mutableIntStateOf(-1)}
    val cell=if(selected<0)w.peakCell else selected
    val peak=w.grid.maxOf{it.maxOrNull()?:0.0}.coerceAtLeast(.001)
    val label=tr("Weekly hourly listening")
    val time=displayTime(w.grid[cell/24][cell%24],true)
    val date=weeklyDay(cell/24,true)+" · "+hourRange(cell%24)
    val next=tr("Weekly next day");val previous=tr("Weekly previous day")
    fun move(dx:Int):Boolean{selected=(cell+dx).coerceIn(0,167);return true}
    Column(verticalArrangement=Arrangement.spacedBy(5.dp)) {
        Title("Weekly by hour")
        StatRow("Weekly peak hour",if(w.totalSeconds>0)hourRange(w.peakHour)+" · "+displayTime(w.hours[w.peakHour],true) else "—","weekly.heat.peak")
        Row(horizontalArrangement=Arrangement.spacedBy(5.dp)) {
            Column(Modifier.width(26.dp)){
                repeat(7){i->Box(Modifier.height(15.dp),contentAlignment=Alignment.CenterStart){Text(weeklyDay(i),fontSize=9.sp,color=if(cell/24==i)k.ink else k.muted,maxLines=1)}}
            }
            Canvas(Modifier.weight(1f).height(105.dp).testTag("weekly.heatmap").scrub(w.first){p,size->
                selected=(p.y*7/size.height).toInt().coerceIn(0,6)*24+(p.x*24/size.width).toInt().coerceIn(0,23)
            }.semantics{
                contentDescription=label
                stateDescription="$date, $time"
                customActions=listOf(
                    CustomAccessibilityAction("−1 h"){move(-1)},CustomAccessibilityAction("+1 h"){move(1)},
                    CustomAccessibilityAction(previous){move(-24)},CustomAccessibilityAction(next){move(24)},
                )
            }.onKeyEvent{e->e.type==KeyEventType.KeyDown && when(e.key){
                Key.DirectionLeft->move(-1);Key.DirectionRight->move(1);Key.DirectionUp->move(-24);Key.DirectionDown->move(24);else->false
            }}.focusable()){
                val wd=size.width/24;val ht=size.height/7;val r=CornerRadius(if(k.glass)3.dp.toPx() else 1.5.dp.toPx())
                for(d in 0..6)for(hr in 0..23){
                    val v=w.grid[d][hr]/peak
                    val xy=Offset(wd*hr+1,ht*d+1);val wh=Size(max(1f,wd-2),max(1f,ht-2))
                    drawRoundRect(if(v>0)accent.copy(alpha=(.14+.86*v).toFloat())else k.panel,xy,wh,r)
                    if(d*24+hr==cell)drawRoundRect(k.ink,xy,wh,r,style=Stroke(1.6.dp.toPx()))
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(start=30.dp),horizontalArrangement=Arrangement.SpaceBetween){
            listOf("00","06","12","18","24").forEach{Text(it,color=k.muted,fontSize=10.sp)}
        }
        StatRow(date,time,"weekly.heat.selected")
    }
}
