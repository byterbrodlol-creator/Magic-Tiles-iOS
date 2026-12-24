package dev.magictiles.android.game

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.tr

internal val railGold=Color(1f,.83f,.36f)
internal val railPale=Color(1f,.96f,.77f)
internal val railDark=Color(.83f,.57f,.12f)
internal val railWhiteGold=Color(1f,.98f,.88f)

private fun medalPath(glyph:Int,scale:Float=1f,dx:Float=0f,dy:Float=0f):Path=Path().apply{
    for(i in 0 until RhythmMedalGeometry.corners(glyph)){
        val x=RhythmMedalGeometry.x(glyph,i)*scale+dx
        val y=RhythmMedalGeometry.y(glyph,i)*scale+dy
        if(i==0)moveTo(x,y)else lineTo(x,y)
    }
    close()
}
private fun polygon(vararg p:Float)=Path().apply{
    moveTo(p[0],p[1])
    for(i in 2 until p.size step 2)lineTo(p[i],p[i+1])
    close()
}
private val railCrown by lazy{medalPath(RhythmMedalGeometry.RAIL_CROWN)}
private val railStar by lazy{medalPath(RhythmMedalGeometry.RAIL_STAR)}
private val paleFacet by lazy{polygon(-20f,-20f,0f,-20f,0f,0f,-20f,8f)}
private val darkFacet by lazy{polygon(0f,0f,20f,-10f,20f,20f,0f,20f)}
private val railBrush by lazy{Brush.linearGradient(listOf(railPale,railGold,railDark),Offset(-14f,-16f),Offset(12f,16f))}

/** Source-measured HUD mark with its independent rotation, anisotropic scale and facet flash. */
internal fun DrawScope.drawGoldenRailMark(crown:Boolean,earned:Boolean,x:Float,y:Float,unit:Float,
    sx:Float,sy:Float,alpha:Float,angle:Float,flash:Float){
    val path=if(crown)railCrown else railStar
    val opacity=alpha.coerceIn(0f,1f)
    withTransform({translate(x,y);rotate(angle,Offset.Zero);scale(.70f*unit*sx,.70f*unit*sy,Offset.Zero)}){
        if(earned){
            drawPath(path,railBrush,alpha=opacity)
            clipPath(path){
                drawPath(paleFacet,railPale.copy(alpha=.56f*opacity))
                drawPath(darkFacet,railDark.copy(alpha=.44f*opacity))
                if(flash>0f)drawRect(railWhiteGold.copy(alpha=flash.coerceIn(0f,1f)*opacity),Offset(-20f,-20f),Size(40f,40f))
            }
            drawPath(path,railPale.copy(alpha=opacity),style=Stroke(1.2f,join=StrokeJoin.Miter))
        }else{
            drawPath(path,Color(.20f,.25f,.30f,.65f*opacity))
            drawPath(path,Color.White.copy(alpha=.62f*opacity),style=Stroke(1.25f,join=StrokeJoin.Miter))
        }
        if(crown){
            val glyph=RhythmMedalGeometry.RAIL_CROWN
            val base=RhythmMedalGeometry.baseY(glyph)
            drawLine(if(earned)railGold.copy(alpha=opacity) else Color.White.copy(alpha=.62f*opacity),
                Offset(RhythmMedalGeometry.baseLeft(glyph),base),Offset(RhythmMedalGeometry.baseRight(glyph),base),1.8f)
        }
    }
}

/** App-owned filled crown for the function of iOS crown.fill; no platform font is copied. */
@Composable
internal fun MatchCrownMark(tint:Color,label:String){
    Spacer(Modifier.size(11.dp).clearAndSetSemantics{contentDescription=label}.drawWithCache{
        val span=size.minDimension
        val glyph=RhythmMedalGeometry.OUTLINE_CROWN
        val outline=medalPath(glyph,span)
        val y=RhythmMedalGeometry.baseY(glyph)*span
        val left=RhythmMedalGeometry.baseLeft(glyph)*span
        val right=RhythmMedalGeometry.baseRight(glyph)*span
        onDrawBehind{
            drawPath(outline,tint)
            drawLine(tint,Offset(left,y),Offset(right,y),span*.085f,StrokeCap.Round)
        }
    })
}

/** Static medals: original app's stroked CrownMark. Star uses the app's own source
 * star path rather than bundling Apple's private system symbol. */
@Composable internal fun RhythmMedalGlyph(crown:Boolean,earned:Boolean,side:Dp,modifier:Modifier=Modifier){
    Canvas(modifier.size(side).drawWithCache{
        val span=this.size.minDimension
        val ink=if(earned)Color.Yellow else Color.White.copy(alpha=.85f)
        val shape=if(crown)medalPath(RhythmMedalGeometry.OUTLINE_CROWN,span)
                  else medalPath(RhythmMedalGeometry.RAIL_STAR,span/32,span/2,span/2)
        val stroke=Stroke(RhythmMedalGeometry.outlineWidth(side.value).dp.toPx(),miter=8f,cap=StrokeCap.Square,join=StrokeJoin.Miter)
        val glyph=RhythmMedalGeometry.OUTLINE_CROWN
        val base=RhythmMedalGeometry.baseY(glyph)*span
        onDrawBehind{
            if(crown){
                drawPath(shape,ink,style=stroke)
                drawLine(ink,Offset(RhythmMedalGeometry.baseLeft(glyph)*span,base),
                    Offset(RhythmMedalGeometry.baseRight(glyph)*span,base),stroke.width,StrokeCap.Square)
            }else drawPath(shape,ink)
        }
    }){}
}

@Composable internal fun RhythmMedalLine(stars:Int,crowns:Int,size:Dp,modifier:Modifier=Modifier,compact:Boolean=false){
    val s=RhythmMedalGeometry.visibleCount(stars);val c=RhythmMedalGeometry.visibleCount(crowns)
    val desc="$s ${tr("Star")}, $c ${tr("Crown")}"
    Row(modifier.clearAndSetSemantics{contentDescription=desc},
        horizontalArrangement=Arrangement.spacedBy(if(compact)2.dp else 6.dp),
        verticalAlignment=Alignment.CenterVertically){
        for(i in 0..5){
            if(i==3&&!compact)Box(Modifier.size(1.dp,size).background(Color.White.copy(alpha=.16f)))
            val won=RhythmMedalGeometry.visibleEarned(i,s,c)
            if(compact)RhythmMedalGlyph(i>=3,won,size)
            else Box(Modifier.weight(1f),contentAlignment=Alignment.Center){RhythmMedalGlyph(i>=3,won,size)}
        }
    }
}
@Composable internal fun RhythmMedalPanel(stars:Int,crowns:Int,heading:String,size:Dp){
    val s=RhythmMedalGeometry.visibleCount(stars);val c=RhythmMedalGeometry.visibleCount(crowns)
    Column(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface).padding(9.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            Text(tr(heading),Modifier.weight(1f),color=RhythmSpectrum.Quiet,fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=.9.sp)
            Text("${s+c}/6",color=RhythmSpectrum.Quiet,fontSize=11.sp,fontFamily=FontFamily.Monospace)
        }
        RhythmMedalLine(s,c,size,Modifier.fillMaxWidth())
    }
}
