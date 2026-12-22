package dev.magictiles.android.settings

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import dev.magictiles.android.sources.SourceBase
import dev.magictiles.android.sources.SourceSurface
import dev.magictiles.android.sources.SourceEaseOut
import dev.magictiles.android.sources.sourceInk
import dev.magictiles.android.sources.sourceLighten
import dev.magictiles.android.sources.stiffness

// Native/ProfileView.swift: entry uses the GAME interface/palette even when reached via Music.
private val muted=Color.White.copy(alpha=.62f)
private enum class GuestMark { Person, Key, Lock, Arrow }
private fun slant(x:Float,y:Float,w:Float,h:Float,left:Float,right:Float)=Path().apply{
    moveTo(x+minOf(w*.25f,left*h),y);lineTo(x+w,y)
    lineTo(x+w-minOf(w*.25f,right*h),y+h);lineTo(x,y+h);close()
}

@Composable private fun Label(s:String,size:Int,color:Color=Color.White,bold:FontWeight=FontWeight.Normal,
    modifier:Modifier=Modifier,center:Boolean=false,italics:Boolean=false,spacing:TextUnit=0.sp,maxLines:Int=Int.MAX_VALUE){
    BasicText(s,modifier,style=TextStyle(color=color,fontSize=size.sp,lineHeight=(size+3).sp,fontWeight=bold,
        letterSpacing=spacing,textAlign=if(center)TextAlign.Center else TextAlign.Start,
        fontStyle=if(italics)FontStyle.Italic else FontStyle.Normal),maxLines=maxLines)
}
@Composable private fun Mark(type:GuestMark,color:Color,size:Dp){
    Canvas(Modifier.size(size)){
        val f=this.size.minDimension/24f
        withTransform({scale(f,f,Offset.Zero)}){
            val pen=Stroke(width=1.65f,cap=StrokeCap.Round,join=StrokeJoin.Round)
            val p=Path()
            when(type){
                GuestMark.Person->{drawCircle(color,3.8f,Offset(12f,7f),style=pen)
                    p.moveTo(3f,21f);p.cubicTo(3f,12f,21f,12f,21f,21f);p.close()}
                GuestMark.Key->{drawCircle(color,4.2f,Offset(16f,7.8f),style=pen)
                    p.moveTo(13f,11f);p.lineTo(3f,21f);p.lineTo(3f,17f);p.lineTo(6f,17f);p.lineTo(6f,14f);p.lineTo(9f,14f);p.lineTo(12f,11f)}
                GuestMark.Lock->{drawRoundRect(color,Offset(5f,10f),Size(14f,11f),CornerRadius(2f),style=pen)
                    p.moveTo(8f,10f);p.lineTo(8f,7f);p.cubicTo(8f,1.3f,16f,1.3f,16f,7f);p.lineTo(16f,10f)}
                GuestMark.Arrow->{p.moveTo(3f,12f);p.lineTo(21f,12f);p.moveTo(14f,5f);p.lineTo(21f,12f);p.lineTo(14f,19f)}
            };drawPath(p,color,style=pen)
        }
    }
}
@Composable private fun pressScale(source:MutableInteractionSource,reduced:Boolean,legacy:Boolean):Modifier {
    val down by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if(down&&!reduced){if(legacy).96f else .965f}else 1f,
        if(reduced)snap() else if(down||legacy)tween(140,easing=SourceEaseOut) else spring(.76f,stiffness(.26)),label="profile.press")
    return Modifier.graphicsLayer{scaleX=scale;scaleY=scale;alpha=if(down){if(legacy).76f else .90f}else 1f}
}
@Composable private fun FlowTabs(flow:GuestFlow,editorial:Boolean,accent:Color,reduced:Boolean,busy:Boolean,choose:(GuestFlow)->Unit){
    val idx by animateFloatAsState(flow.ordinal.toFloat(),if(reduced||!editorial)snap() else spring(.70f,stiffness(.24)),label="profile.selection")
    val tall=Modifier.fillMaxWidth().height(52.dp).background(SourceSurface).drawBehind{
        val slot=size.width/3;val inset=minOf(4.dp.toPx(),slot*.1f);val top=6.dp.toPx()
        drawPath(slant(slot*idx+inset,top,(slot-2*inset).coerceAtLeast(1f),(size.height-2*top).coerceAtLeast(1f),
            .18f*idx.coerceIn(0f,1f),.18f*(2f-idx).coerceIn(0f,1f)),accent)
    }
    Row((if(editorial)tall else Modifier.fillMaxWidth()).selectableGroup(),
        horizontalArrangement=Arrangement.spacedBy(if(editorial)0.dp else 6.dp)){
        for(v in GuestFlow.entries){
            val selected=v==flow;val source=remember{MutableInteractionSource()}
            val label=tr(v.titleKey)
            val cell=if(editorial)Modifier.weight(1f).fillMaxHeight() else Modifier.weight(1f,false)
                .background(if(selected)accent else accent.copy(alpha=.13f),RoundedCornerShape(10.dp))
            Box(cell.then(pressScale(source,reduced,!editorial)).selectable(selected,source,null,enabled=!busy,role=Role.Tab){choose(v)}
                .testTag("profile.guest.tab."+v.operation).padding(horizontal=if(editorial)2.dp else 6.dp,vertical=if(editorial)0.dp else 8.dp),
                contentAlignment=Alignment.Center){
                Label(label,if(editorial)12 else 15,if(selected){if(editorial)sourceInk(accent) else Color.Black}
                    else if(editorial)Color.White.copy(alpha=.75f) else accent,if(editorial)FontWeight.Bold else FontWeight.SemiBold,
                    center=true,maxLines=2)
            }
        }
    }
}
@Composable private fun GuestField(key:String,tag:String,value:String,change:(String)->Unit,editorial:Boolean,accent:Color,
    mark:GuestMark,secret:Boolean=false,last:Boolean=false){
    val locale=LocalConfiguration.current.locales[0];val caption=tr(key)
    val shape=RoundedCornerShape(10.dp)
    val outer=if(editorial)Modifier.background(SourceSurface).padding(12.dp)
        else Modifier.background(accent.copy(alpha=.10f),shape).border(1.dp,accent.copy(alpha=.26f),shape).padding(horizontal=13.dp,vertical=12.dp)
    Column(Modifier.fillMaxWidth().then(outer),verticalArrangement=Arrangement.spacedBy(5.dp)){
        if(editorial)Label(caption.uppercase(locale),11,muted,FontWeight.Bold,Modifier.clearAndSetSemantics{},spacing=.7.sp)
        Row(Modifier.fillMaxWidth().then(if(editorial)Modifier.heightIn(min=34.dp) else Modifier),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(10.dp)){
            if(editorial)Mark(mark,muted,17.dp)
            BasicTextField(value,change,Modifier.weight(1f).heightIn(min=if(editorial)34.dp else 22.dp).testTag("profile.guest."+tag).semantics{contentDescription=caption},
                textStyle=TextStyle(color=Color.White,fontSize=(if(editorial)15 else 17).sp,fontWeight=if(editorial)FontWeight.Normal else FontWeight.Medium),
                singleLine=true,cursorBrush=SolidColor(accent),
                visualTransformation=if(secret)PasswordVisualTransformation() else VisualTransformation.None,
                keyboardOptions=KeyboardOptions(capitalization=if(tag=="nickname")KeyboardCapitalization.Words else KeyboardCapitalization.None,
                    autoCorrectEnabled=tag=="nickname",keyboardType=if(secret)KeyboardType.Password else KeyboardType.Text,
                    imeAction=if(last)ImeAction.Done else ImeAction.Next),
                decorationBox={inner->Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.CenterStart){
                    if(value.isEmpty())Label(caption,if(editorial)15 else 17,muted.copy(alpha=.52f),modifier=Modifier.clearAndSetSemantics{})
                    inner()
                }})
        }
    }
}
@Composable private fun GuestTransfer(on:Boolean,change:(Boolean)->Unit,editorial:Boolean,accent:Color,reduced:Boolean){
    val offset by animateFloatAsState(if(on)1f else 0f,if(reduced)snap() else spring(.7f,stiffness(.26)),label="profile.optin")
    val track=if(editorial)RectangleShape else CircleShape
    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).then(if(editorial)Modifier.background(SourceSurface)else Modifier)
        .toggleable(on,remember{MutableInteractionSource()},null,role=Role.Switch,onValueChange=change)
        .testTag("profile.guest.optIn").padding(horizontal=if(editorial)12.dp else 0.dp),verticalAlignment=Alignment.CenterVertically){
        Label(tr("Import local progress"),15,Color.White,FontWeight.Medium,Modifier.weight(1f))
        Box(Modifier.size(if(editorial)42.dp else 51.dp,if(editorial)23.dp else 31.dp)
            .background(if(on)accent else if(editorial)SourceBase else Color.White.copy(alpha=.2f),track)
            .border(1.dp,if(on)accent else Color.White.copy(alpha=.20f),track)){
            Box(Modifier.align(Alignment.CenterStart).offset(x=(if(editorial)4f+19f*offset else 2f+20f*offset).dp)
                .size(if(editorial)15.dp else 27.dp).background(if(editorial){if(on)sourceInk(accent)else Color.White.copy(alpha=.65f)}else Color.White,track))
        }
    }
}
/** SwiftUI's small indeterminate progress wheel, drawn at the same size without a Material track. */
@Composable internal fun GuestProfileProgress(color:Color,reduced:Boolean,modifier:Modifier=Modifier){
    val description=tr("Account request in progress")
    val phase=if(reduced)0 else {
        val ticker=rememberInfiniteTransition(label="profile.busy")
        val p by ticker.animateFloat(0f,8f,infiniteRepeatable(tween(840,easing=LinearEasing)),label="profile.spoke")
        p.toInt()%8
    }
    Canvas(modifier.size(18.dp).semantics{contentDescription=description;progressBarRangeInfo=ProgressBarRangeInfo.Indeterminate}){
        val r=this.size.minDimension*.42f
        for(i in 0 until 8)rotate(i*45f,center){
            val alpha=1f-((phase-i+8)%8)*.10f
            drawLine(color.copy(alpha=color.alpha*alpha),center.copy(y=center.y-r),center.copy(y=center.y-r*.54f),
                r*.24f,cap=StrokeCap.Round)
        }
    }
}

@Composable private fun GuestSubmit(flow:GuestFlow,editorial:Boolean,accent:Color,busy:Boolean,enabled:Boolean,reduced:Boolean,submit:()->Unit){
    val locale=LocalConfiguration.current.locales[0];val label=tr(flow.titleKey);val src=remember{MutableInteractionSource()}
    val color=if(editorial)sourceInk(accent)else Color.Black
    val style=if(editorial)Modifier.fillMaxWidth().height(52.dp).drawBehind{drawPath(slant(0f,0f,size.width,size.height,0f,.15f),accent)}
        else Modifier.background(accent,RoundedCornerShape(10.dp))
    Row(Modifier.alpha(if(!enabled&&!busy){if(editorial).4f else .48f}else 1f)
        .then(pressScale(src,reduced,!editorial)).then(style).clickable(src,null,enabled=enabled,role=Role.Button,onClick=submit)
        .testTag("profile.guest.submit").padding(horizontal=if(editorial)14.dp else 12.dp,vertical=if(editorial)0.dp else 8.dp),
        verticalAlignment=Alignment.CenterVertically){
        Label(if(editorial)label.uppercase(locale)else label,if(editorial)17 else 15,color,
            if(editorial)FontWeight.Black else FontWeight.SemiBold,italics=editorial)
        if(editorial){Spacer(Modifier.weight(1f));if(busy)GuestProfileProgress(color,reduced,Modifier.clearAndSetSemantics{})
            else Mark(GuestMark.Arrow,color,20.dp)}
    }
}
// No account singleton here: rendered/tested in isolation; account networking remains the caller's responsibility.
@Composable internal fun GuestProfileEntry(editorial:Boolean,paletteAccent:Color,panel:Color,busy:Boolean,reduced:Boolean,entrance:Float?=null,
    submit:(GuestFlow,String,String,String,String,Boolean)->Unit){
    val accent=if(editorial)sourceLighten(paletteAccent) else paletteAccent
    var savedMode by rememberSaveable{mutableStateOf(GuestFlow.Login)}
    var form by remember{mutableStateOf(GuestAccountForm(savedMode))}
    val flow=form.flow
    val shape=RoundedCornerShape(13.dp)
    val withDp6=with(LocalDensity.current){6.dp.roundToPx()}
    val deco=if(editorial)Modifier else Modifier.background(panel,shape).border(1.dp,Color.White.copy(alpha=.10f),shape).padding(14.dp)
    val own=remember{Animatable(if(reduced || entrance!=null)1f else 0f)}
    LaunchedEffect(reduced,entrance!=null){if(reduced||entrance!=null)own.snapTo(1f)
        else own.animateTo(1f,tween(300,delayMillis=40,easing=LinearEasing))}
    val arrival=Modifier.graphicsLayer{
        if(!reduced && entrance!=null){
            val t=((entrance-.04f*.72f)/.40f).coerceIn(0f,1f)
            val travel=1f-profileOvershoot(t,.12f)
            alpha=weeklySmooth(t/.58f);scaleX=1f-.035f*travel;scaleY=scaleX;translationY=18.dp.toPx()*travel
        }else if(!reduced){
            val p=own.value;val t=p*p*p*(p*(p*6f-15f)+10f);alpha=t;translationY=10.dp.toPx()*(1f-t)
        }
    }
    Column(Modifier.fillMaxWidth().then(arrival).then(deco),verticalArrangement=Arrangement.spacedBy(if(editorial)12.dp else 13.dp)){
        FlowTabs(flow,editorial,accent,reduced,busy){savedMode=it;form=form.select(it)}
        GuestField("Username","username",form.username,{form=form.edit(username=it)},editorial,accent,GuestMark.Person)
        // Keep surviving fields mounted: entering nickname or recovery must not move focus into Password.
        @Composable fun motion(show:Boolean,child:@Composable ()->Unit){
            if(reduced||!editorial){if(show)child()}
            else AnimatedVisibility(show,
                enter=fadeIn(tween(220,easing=SourceEaseOut))+slideInVertically(tween(220,easing=SourceEaseOut)){withDp6},
                exit=fadeOut(tween(220,easing=SourceEaseOut))+slideOutVertically(tween(220,easing=SourceEaseOut)){withDp6}){child()}
        }
        motion(flow==GuestFlow.Register){
            Column(verticalArrangement=Arrangement.spacedBy(if(editorial)12.dp else 13.dp)){
                GuestField("Display nickname","nickname",form.nickname,{form=form.edit(nickname=it)},editorial,accent,GuestMark.Person)
                GuestTransfer(form.transfer,{form=form.edit(transfer=it)},editorial,accent,reduced)
            }
        }
        motion(flow==GuestFlow.Recover){GuestField("One-time recovery code","recovery",form.recovery,{form=form.edit(recovery=it)},editorial,accent,GuestMark.Key,secret=true)}
        GuestField(flow.passwordKey,"password",form.password,{form=form.edit(password=it)},editorial,accent,GuestMark.Lock,secret=true,last=true)
        if(flow!=GuestFlow.Login)Label(tr("Use at least 12 characters."),12,muted)
        GuestSubmit(flow,editorial,accent,busy,form.enabled(busy),reduced){
            form=form.submit(busy,submit)
        }
    }
}
