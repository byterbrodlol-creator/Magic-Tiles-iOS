package dev.magictiles.android.settings

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*

/** Compact chart buttons have stable geometry even when the accessible text is translated. */
@Composable internal fun WeeklyChartSwitch(
    mode:Int, small:Boolean, motion:Boolean, select:(Int)->Unit,
) {
    val k=skin()
    val accent=weeklyAccent(k)
    val outer=if(small)133.dp else 144.dp
    val slot=(outer-6.dp)/3
    val pos by animateFloatAsState(mode.toFloat(),
        if(motion)tween(310,easing=CubicBezierEasing(.16f,1.35f,.32f,1f)) else snap(),label="Weekly chart mode")
    val outline=RoundedCornerShape(if(!k.apple)0.dp else if(k.glass)24.dp else 11.dp)
    val marker=remember(mode){GenericShape { s,_ ->
        moveTo(if(mode==0)0f else s.width*.08f,0f);lineTo(s.width,0f)
        lineTo(if(mode==2)s.width else s.width*.92f,s.height);lineTo(0f,s.height);close()
    }}
    Box(Modifier.width(outer).height(44.dp).testTag("weekly.chart.mode").selectableGroup()
        .onPreviewKeyEvent {
            if(it.type!=KeyEventType.KeyDown)false else when(it.key){
                Key.DirectionLeft->{select((mode-1).coerceAtLeast(0));true}
                Key.DirectionRight->{select((mode+1).coerceAtMost(2));true}
                else->false
            }
        },contentAlignment=Alignment.Center){
        Box(Modifier.fillMaxWidth().height(40.dp).clip(outline)
            .background(if(k.apple)Color(0xff242426)else k.panel)
            .then(if(k.glass)Modifier.border(.7.dp,Color.White.copy(alpha=.20f),outline)else Modifier).padding(3.dp)) {
            val m=Modifier.offset(x=slot*pos).width(slot).fillMaxHeight().testTag("weekly.chart.marker")
            when {
                k.glass -> Box(m.background(Brush.linearGradient(listOf(Color.White.copy(alpha=.27f),Color.White.copy(alpha=.14f))),CircleShape)
                    .border(.7.dp,Color.White.copy(alpha=.27f),CircleShape))
                k.apple -> Box(m.background(Color(0xff56565c),RoundedCornerShape(9.dp)))
                else -> Box(m.background(accent,marker))
            }
        }
        Row(Modifier.fillMaxSize().padding(horizontal=3.dp)) {
            listOf("Weekly graph","Weekly ring","Weekly table").forEachIndexed{i,key->
                val description=tr(key)
                val tint=when{mode!=i->k.muted; !k.apple->weeklyInk(accent)
                    k.glass->Color(0xffff9fb2);else->Color.White}
                Box(Modifier.weight(1f).fillMaxHeight()
                    .selectable(selected=mode==i,interactionSource=remember { MutableInteractionSource() },indication=null,role=Role.Tab,onClick={select(i)})
                    .testTag("weekly.chart.mode.$i").semantics{contentDescription=description},contentAlignment=Alignment.Center){
                    Canvas(Modifier.size(19.dp)){
                        val s=size.width/24f
                        val path=Path().apply { when(i){
                            0->if(k.glass){
                                moveTo(3f,17f);lineTo(8f,10f);lineTo(14f,14f);lineTo(21f,4f);moveTo(3f,21f);lineTo(21f,21f)
                            }else repeat(3){ j->val x=3+j*8f;addRect(Rect(x,9-3f*j,x+3f,19f)) }
                            1->{
                                arcTo(Rect(2.2f,2.2f,21.8f,21.8f),-102f,-246f,true)
                                arcTo(Rect(8.35f,8.35f,15.65f,15.65f),33f,204f,false);close()
                                moveTo(14f,2.4f);lineTo(14f,9f);lineTo(15f,10f);lineTo(21.6f,10f)
                                arcTo(Rect(2.2f,2.2f,21.8f,21.8f),-12f,-66f,false);close()
                            }
                            else->{addRect(Rect(3f,4f,21f,20f));moveTo(3f,9f);lineTo(21f,9f)
                                moveTo(3f,14f);lineTo(21f,14f);moveTo(10f,4f);lineTo(10f,20f)}
                        }}
                        scale(s,s,Offset.Zero){
                            drawPath(path,tint,style=Stroke((if(i==1)1.425.dp else 1.5.dp).toPx()/s,cap=StrokeCap.Round,join=StrokeJoin.Round))
                        }
                    }
                }
            }
        }
    }
}

/** Text variant of the source WeeklyPlotSegments for top rankings and skip order, not an appearance picker. */
@Composable internal fun WeeklyRankSwitch(keys:List<String>,mode:Int,landscape:Boolean,motion:Boolean,select:(Int)->Unit){
    val k=skin()
    val accent=weeklyAccent(k)
    val inset=if(!k.apple)4.dp else if(k.glass)5.dp else 3.dp
    val h=if(k.apple)40.dp else if(landscape)36.dp else 44.dp
    val radius=if(!k.apple)0.dp else if(k.glass)100.dp else 11.dp
    val top=RoundedCornerShape(radius)
    val pos by animateFloatAsState(mode.toFloat(),if(motion)tween(310,easing=CubicBezierEasing(.16f,1.35f,.32f,1f))else snap(),label="Weekly ranking mode")
    val marker=remember(mode,keys.size){GenericShape { s,_ ->
        moveTo(if(mode==0)0f else s.width*.08f,0f);lineTo(s.width,0f)
        lineTo(if(mode==keys.lastIndex)s.width else s.width*.92f,s.height);lineTo(0f,s.height);close()
    }}
    BoxWithConstraints(Modifier.fillMaxWidth().clip(top).background(if(k.apple)Color(0xff242426)else k.panel)
        .then(if(k.glass)Modifier.border(.7.dp,Color.White.copy(alpha=.20f),top)else Modifier).padding(inset)
        .height(h).selectableGroup().onPreviewKeyEvent {
            if(it.type!=KeyEventType.KeyDown)false else when(it.key){
                Key.DirectionLeft->{select((mode-1).coerceAtLeast(0));true}
                Key.DirectionRight->{select((mode+1).coerceAtMost(keys.lastIndex));true}
                else->false
            }
        }){
        val slot=maxWidth/keys.size
        val m=Modifier.offset(x=slot*pos).width(slot).fillMaxHeight()
        when{
            k.glass -> Box(m.background(Brush.linearGradient(listOf(Color.White.copy(alpha=.27f),Color.White.copy(alpha=.14f))),CircleShape)
                .border(.7.dp,Color.White.copy(alpha=.27f),CircleShape))
            k.apple -> Box(m.background(Color(0xff56565b),RoundedCornerShape(9.dp)))
            else -> Box(m.background(accent,marker))
        }
        Row(Modifier.fillMaxSize()){
            keys.forEachIndexed{i,key->
                Box(Modifier.weight(1f).fillMaxHeight().selectable(selected=i==mode,role=Role.Tab,
                    interactionSource=remember { MutableInteractionSource() },indication=null,onClick={select(i)}),contentAlignment=Alignment.Center){
                    androidx.compose.material3.Text(tr(key),color=when{
                        i==mode && !k.apple->weeklyInk(accent)
                        i==mode->Color.White;k.apple->Color(0xffeeeef0);else->k.muted
                    },fontWeight=if(i==mode || !k.apple)androidx.compose.ui.text.font.FontWeight.SemiBold else androidx.compose.ui.text.font.FontWeight.Medium,
                        fontSize=if(landscape)12.sp else 13.sp,letterSpacing=(-.15).sp,maxLines=1,overflow=androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                }
            }
        }
    }
}

internal val LocalWeeklyAccent=compositionLocalOf<Color?>{null}
@Composable internal fun weeklyAccent(k:Skin):Color=if(k.apple)k.accent else LocalWeeklyAccent.current?:k.accent

private fun weeklyInk(accent:Color):Color {
    val light=accent.luminance()+.05f
    return if(light/.05f>=1.05f/light)Color.Black else Color.White
}
