package dev.magictiles.android.game

import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import kotlin.math.*

/** Source LyricStyleIllustration samples, not screenshots or artist-owned lyrics. Draws native text in-place. */
@Composable internal fun RhythmLyricStyleIllustration(style:String,modifier:Modifier=Modifier) {
    val paint=remember{Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply{textAlign=Paint.Align.CENTER}}
    val regular=remember{Typeface.create("sans-serif-medium",Typeface.NORMAL)}
    val heavy=remember{Typeface.create("sans-serif-condensed",Typeface.BOLD)}
    Canvas(modifier.clearAndSetSemantics{}){
        drawRect(Brush.linearGradient(listOf(Color(.28f,.33f,.47f),Color(.13f,.17f,.25f))))
        drawIntoCanvas{target->
            val c=target.nativeCanvas
            val w=size.width;val h=size.height
            fun label(s:String,x:Float,y:Float,pixels:Float,color:Color,font:Typeface=regular,fit:Float=w-6.dp.toPx()){
                paint.typeface=font;paint.textSize=pixels
                val width=paint.measureText(s)
                if(width>fit && fit>0f)paint.textSize*=fit/width
                paint.color=color.toArgb()
                c.drawText(s,x,y-(paint.ascent()+paint.descent())*.5f,paint)
            }
            c.save()
            c.clipRect(0f,0f,w,h)
            when(style){
                "Kinetic"->{
                    // The Swift fixture is a fully settled, reduced-motion KineticWordView.
                    val words=listOf("DESIGN","BEYOND","THE","OBVIOUS")
                    val rows=RhythmLyricSettingsModel.kineticRows(words).map{row->row.joinToString(" "){words[it]}}
                    val base=min(21.dp.toPx(),h/rows.size*.69f)
                    for((i,row) in rows.withIndex())
                        label(row,w*.5f,h*.5f+(i-(rows.size-1)/2f)*base*1.2f,base,Color.White.copy(alpha=.86f),heavy,w*.90f)
                }
                "Cinematic"->{
                    c.rotate(-7f,w/2,h/2)
                    label("FEEL THE",w/2-1.5.dp.toPx(),h/2-9.dp.toPx(),12.dp.toPx(),Color.Cyan.copy(alpha=.65f),heavy)
                    label("FEEL THE",w/2,h/2-9.dp.toPx(),12.dp.toPx(),Color.White,heavy)
                    label("MOMENT",w/2+2.dp.toPx(),h/2+7.dp.toPx(),17.dp.toPx(),Color(0xffff2d55).copy(alpha=.65f),heavy)
                    label("MOMENT",w/2,h/2+7.dp.toPx(),17.dp.toPx(),Color.White,heavy)
                }
                "Slide Up"->{
                    val step=14.dp.toPx()
                    for((i,phrase) in listOf("IN THE QUIET","FOLLOW THE LIGHT","KEEP MOVING").withIndex())
                        label(phrase,w/2,h/2+(i-1)*step,10.dp.toPx(),Color.White.copy(alpha=if(i==1).9f else .28f))
                }
                else->{
                    val k=2*PI/max(1.0,w.toDouble());val amp=7.dp.toPx()
                    "FOLLOW THE LIGHT · FOLLOW THE LIGHT".forEachIndexed{i,char->
                        val x=(i*5.5-10).dp.toPx()
                        if(x in 0f..w){
                            val y=(h*.5+amp*sin(x*k)).toFloat()
                            c.save();c.rotate((atan(amp*k*cos(x*k))*180/PI).toFloat(),x,y)
                            label(char.toString(),x,y,9.dp.toPx(),Color.White.copy(alpha=.8f));c.restore()
                        }
                    }
                }
            }
            c.restore()
        }
    }
}

/** Synthetic same-word preview. Only live rainbow colors use a frame clock, paused under reduced motion. */
@Composable internal fun RhythmLyricColorPreview(
    colors:List<Color>,ink:Color,accent:Color,semantic:Boolean,literal:Boolean,visibility:Float,reduced:Boolean
) {
    val label=tr("Lyric color preview")
    var seconds by remember{mutableDoubleStateOf(0.0)}
    LaunchedEffect(literal,reduced){
        seconds=0.0
        if(literal&&!reduced){ var start=0L;var last=0L
            while(true)withFrameNanos{now->
                if(start==0L)start=now
                if(now-last>=50_000_000L){last=now;seconds=(now-start)/1e9%120}
            }
        }
    }
    val words=if(literal)listOf("LOVE","RED","RAINBOW") else listOf("I CAN","LOVE")
    val paint=remember{Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply{
        typeface=Typeface.create("sans-serif-condensed",Typeface.BOLD)
    }}
    val shape=RoundedCornerShape(8.dp)
    Canvas(Modifier.fillMaxWidth().height(44.dp).clip(shape).background(Brush.linearGradient(colors))
        .testTag("rhythm.lyrics.color.preview").semantics{contentDescription=label}){
        val t=seconds
        drawIntoCanvas{
            val c:AndroidCanvas=it.nativeCanvas
            paint.textSize=19.dp.toPx()
            val space=8.dp.toPx();val measured=words.map(paint::measureText)
            val group=measured.sum()+space*(words.size-1)
            val fit=((size.width-12.dp.toPx())/group.coerceAtLeast(1f)).coerceIn(.01f,1f)
            c.save();c.scale(fit,fit,size.width/2,size.height/2)
            var x=(size.width-group)/2
            val y=(size.height-paint.ascent()-paint.descent())/2
            val normalized=(visibility/RhythmLyricSettingsModel.opacityMax).coerceIn(0f,1f)
            words.forEachIndexed{i,word->
                val tint=when(word){
                    "LOVE"->if(semantic)lerp(ink,accent,.65f) else ink
                    "RED"->lerp(accent,Color(0xffff3b42),.82f)
                    else->ink
                }
                val glyphAlpha=(if(tint==ink).57f else .82f)*(.45f+.55f*normalized)
                paint.color=tint.copy(alpha=glyphAlpha).toArgb()
                if(word=="RAINBOW"){
                    val hue=((225+t*14)%360).toFloat()
                    val swatches=listOf(-32f,0f,32f).map{shift->
                        Color.hsv((hue+shift+360)%360,.63f,.91f,alpha=.84f*(.45f+.55f*normalized)).toArgb()
                    }.toIntArray()
                    paint.shader=android.graphics.LinearGradient(x,y,x+measured[i],y,swatches,null,android.graphics.Shader.TileMode.CLAMP)
                }
                c.drawText(word,x,y,paint);paint.shader=null;x+=measured[i]+space
            }
            c.restore()
        }
    }
}
