package dev.magictiles.android.player

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import kotlin.math.*

internal enum class PlayerGlyph { Play,Pause,Chevron,Heart,Star,More,Library,Lyrics,Queue,Expand,Shuffle,Repeat,Skip }
internal val playerEase=CubicBezierEasing(.16f,1f,.30f,1f)
private val applePlayEase=CubicBezierEasing(.17f,.12f,.22f,1f)

@Composable internal fun PlayerTap(
    label:String,modifier:Modifier=Modifier,enabled:Boolean=true,selected:Boolean=false,
    scalePress:Boolean=true,click:()->Unit,content:@Composable BoxScope.()->Unit
){
    val interaction=remember{MutableInteractionSource()}
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if(pressed&&scalePress).84f else 1f,
        if(pressed)tween(90,easing=LinearOutSlowInEasing)else spring(.88f,450f),label="transport press")
    Box(modifier.clickable(interactionSource=interaction,indication=null,enabled=enabled,role=Role.Button,onClick=click)
        .semantics{contentDescription=label;if(selected)this.selected=true},contentAlignment=Alignment.Center){
        Box(Modifier.fillMaxSize().graphicsLayer{
            scaleX=scale;scaleY=scale;alpha=if(enabled)1f else .3f
        }.background(Color.White.copy(alpha=if(pressed).12f else 0f),CircleShape),contentAlignment=Alignment.Center,content=content)
    }
}

@Composable internal fun NativePlayButton(
    playing:Boolean,drawing:Int,modifier:Modifier,enabled:Boolean=true,apple:Boolean=true,
    ink:Color=Color.White,scalePress:Boolean=true,appleStageGlyph:Boolean=false,onClick:()->Unit
){
    val phase=animateFloatAsState(if(playing)1f else 0f,tween(if(apple)340 else 270,easing=if(apple)applePlayEase else playerEase),label="play replacement")
    PlayerTap(tr(if(playing)"Pause" else "Play"),modifier,enabled,scalePress=scalePress,click=onClick){
        Canvas(Modifier.size(drawing.dp)){
            val p=phase.value
            val strength=abs(p*2-1)
            val s=if(apple).30f+.70f*strength else .52f+.48f*strength
            val pa=((p-.38f)/.24f).coerceIn(0f,1f)
            val op=.68f+.32f*strength
            scale(s,s){
                if(apple && appleStageGlyph){
                    // Full-size Apple controls use the rounded filled silhouette. Mini and
                    // Spectrum keep their existing scale and drawing; slot and action stay put.
                    appleTransportWedge(center+Offset(size.width*.043f,0f),
                        size.width*.68f,size.height*.765f,ink.copy(alpha=op*(1-pa)))
                    scale(.88f,.88f){glyph(PlayerGlyph.Pause,ink.copy(alpha=op*pa))}
                }else{
                    val tone=if(apple).88f else 1f
                    scale(tone,tone){
                        glyph(PlayerGlyph.Play,ink.copy(alpha=op*(1-pa)))
                        glyph(PlayerGlyph.Pause,ink.copy(alpha=op*pa))
                    }
                }
            }
        }
    }
}

@Composable internal fun NativeSkipButton(
    forward:Boolean,drawing:Int,modifier:Modifier,apple:Boolean=true,scalePress:Boolean=true,
    appleStageGlyph:Boolean=false,click:()->Unit
){
    var serial by remember{mutableIntStateOf(0)}
    val phase=animateFloatAsState(serial.toFloat(),tween(290,easing=LinearEasing),label="skip flight")
    PlayerTap(tr(if(forward)"Next" else "Previous"),modifier,scalePress=scalePress,click={serial++;click()}){
        Canvas(Modifier.size((drawing*(if(apple)1.48f else 1f)).dp,drawing.dp)){
            val p=phase.value-floor(phase.value)
            val dir=if(forward)1f else -1f
            scale(dir,1f){
                if(!apple){
                    // Spectrum keeps a fixed bar while the wedge compresses and travels.
                    val step=sin(p*PI).toFloat().coerceIn(0f,1f)
                    val w=size.width/24
                    translate(left=w*step*3){
                        drawPath(Path().apply{moveTo(w*3,w*5);lineTo(w*16,w*12);lineTo(w*3,w*19);close()},Color.White.copy(alpha=1-step*.30f))
                    }
                    drawRect(Color.White,Offset(w*17.7f,w*3.7f),Size(w*2.6f,w*16.6f))
                }else{
                    val w=size.height*.62f
                    fun ease(from:Float,to:Float):Float{val t=((p-from)/(to-from)).coerceIn(0f,1f);return t*t*(3-2*t)}
                    fun wedge(x:Float,amount:Float){
                        if(amount<=0)return
                        val anchor=center+Offset(x*w,0f)
                        val width=w*1.04f*amount;val height=size.height*.72f*amount
                        val ink=Color.White.copy(alpha=amount)
                        if(appleStageGlyph)appleTransportWedge(anchor,width,height,ink)
                        else miniTransportWedge(anchor,width,height,ink)
                    }
                    val out=ease(0f,.65f);val inside=ease(.31f,1f)
                    wedge(.50f+.32f*out,1-out)
                    wedge(-.82f+.32f*inside,inside)
                    wedge(ease(.17f,.81f)-.5f,1f)
                }
            }
        }
    }
}

// Keep the mini's existing wedge; its measured Library parity belongs to the dock.
private fun DrawScope.miniTransportWedge(anchor:Offset,width:Float,height:Float,ink:Color){
    val l=anchor.x-width/2f;val r=anchor.x+width/2f
    val y=anchor.y;val t=y-height/2f;val b=y+height/2f
    val c=height*.07f
    val p=Path().apply{
        moveTo(l,t+c);quadraticTo(l,t,l+c,t);lineTo(r-c,y-c);quadraticTo(r,y,r-c,y+c)
        lineTo(l+c,b);quadraticTo(l,b,l,b-c);close()
    }
    drawPath(p,ink)
}

// A rounded triangle, drawn as native vector geometry (no SF Symbol assets or font dependency).
// The same section scales independently in each skip-flight wedge without shifting its anchor.
private fun DrawScope.appleTransportWedge(anchor:Offset,width:Float,height:Float,ink:Color){
    if(ink.alpha<=0f || width<=0f || height<=0f)return
    val l=anchor.x-width/2f;val r=anchor.x+width/2f
    val y=anchor.y;val t=y-height/2f;val b=y+height/2f
    val c=min(width,height)*.102f
    val p=Path().apply{
        moveTo(l,t+c)
        cubicTo(l,t+c*.18f,l+c*.66f,t-c*.28f,l+c*1.55f,t+c*.13f)
        lineTo(r-c*.54f,y-c*.8f)
        cubicTo(r+c*.18f,y-c*.38f,r+c*.18f,y+c*.38f,r-c*.54f,y+c*.8f)
        lineTo(l+c*1.55f,b-c*.13f)
        cubicTo(l+c*.66f,b+c*.28f,l,b-c*.18f,l,b-c)
        close()
    }
    drawPath(p,ink)
}

@Composable internal fun PlayerVector(kind:PlayerGlyph,modifier:Modifier,tint:Color=Color.White,filled:Boolean=false){
    Canvas(modifier){glyph(kind,tint,filled)}
}

private fun DrawScope.glyph(kind:PlayerGlyph,tint:Color,filled:Boolean=false){
    val u=size.minDimension/24f
    val left=(size.width-u*24)/2
    val top=(size.height-u*24)/2
    fun xy(x:Float,y:Float)=Offset(left+x*u,top+y*u)
    val p=Path()
    fun path(vararg coords:Float,close:Boolean=false){
        for(i in coords.indices step 2){
            val q=xy(coords[i],coords[i+1]);if(i==0)p.moveTo(q.x,q.y) else p.lineTo(q.x,q.y)
        }
        if(close)p.close()
    }
    fun rounded(x:Float,y:Float,w:Float,h:Float,r:Float){
        drawRoundRect(tint,xy(x,y),Size(w*u,h*u),CornerRadius(r*u))
    }
    var solid=filled
    when(kind){
        PlayerGlyph.Play->{path(5f,3f,22f,12f,5f,21f,close=true);solid=true}
        PlayerGlyph.Pause->{rounded(5f,4f,5f,16f,.8f);rounded(14f,4f,5f,16f,.8f);return}
        PlayerGlyph.Chevron->path(15f,4f,7f,12f,15f,20f)
        PlayerGlyph.Heart->path(12f,21f,3f,12f,3f,6f,7f,3f,12f,7f,17f,3f,21f,6f,21f,13f,close=true)
        PlayerGlyph.Star->{
            val outline=FloatArray(20){i->val n=i/2;val a=n*PI/5-PI/2;val r=if(n%2==0)10.5 else 4.65
                (12+r*(if(i%2==0)cos(a) else sin(a))).toFloat()}
            path(*outline,close=true)
        }
        PlayerGlyph.More->{listOf(4f,12f,20f).forEach{drawCircle(tint,1.65f*u,xy(it,12f))};return}
        PlayerGlyph.Library->{
            p.addRoundRect(RoundRect(Rect(xy(4f,6f),xy(20f,23f)),CornerRadius(3f*u)))
            path(8f,3.8f,16f,3.8f);path(9.5f,1.2f,14.5f,1.2f)
        }
        PlayerGlyph.Lyrics->{
            path(5f,4f,19f,4f,22f,7f,22f,15f,19f,18f,12f,18f,7f,22f,7f,18f,5f,18f,2f,15f,2f,7f,close=true)
            if(!filled){listOf(8.7f,14.6f).forEach{n->drawCircle(tint,1.3f*u,xy(n,10f));drawLine(tint,xy(n+.8f,10f),xy(n-1f,13.4f),1.2f*u,StrokeCap.Round)}}
        }
        PlayerGlyph.Queue->{
            listOf(5f,12f,19f).forEach{y->drawCircle(tint,1.05f*u,xy(3f,y));path(7f,y,22f,y)}
        }
        PlayerGlyph.Expand->{
            path(3f,10f,3f,3f,10f,3f);path(14f,3f,21f,3f,21f,10f)
            path(21f,14f,21f,21f,14f,21f);path(10f,21f,3f,21f,3f,14f)
            path(3f,3f,9f,9f);path(21f,21f,15f,15f)
        }
        PlayerGlyph.Skip->{path(3f,5f,16f,12f,3f,19f,close=true);rounded(17.7f,3.7f,2.6f,16.6f,0f);solid=true}
        PlayerGlyph.Shuffle,PlayerGlyph.Repeat->{
            val sh=kind==PlayerGlyph.Shuffle
            for(second in listOf(false,true)){
                val x=if(sh)22f else if(second)3f else 21f
                val y=if(sh)if(second)5f else 19f else if(second)18.5f else 5.5f
                fun move(x:Float,y:Float){val q=xy(x,y);p.moveTo(q.x,q.y)}
                fun line(x:Float,y:Float){val q=xy(x,y);p.lineTo(q.x,q.y)}
                fun quad(x:Float,y:Float,u:Float,v:Float){val q=xy(x,y);val r=xy(u,v);p.quadraticTo(q.x,q.y,r.x,r.y)}
                if(sh){
                    move(2f,24-y);line(5f,24-y)
                    val a=xy(11f,24-y);val b=xy(13f,y);val c=xy(19f,y)
                    p.cubicTo(a.x,a.y,b.x,b.y,c.x,c.y);line(x,y)
                }else if(second){move(21f,12f);line(21f,14f);quad(21f,18.5f,16.5f,18.5f);line(x,y)}
                else{move(3f,12f);line(3f,10f);quad(3f,5.5f,7.5f,5.5f);line(x,y)}
                val tip=x+if(x==3f)4f else -4f
                path(tip,y-4,x,y,tip,y+4)
            }
        }
    }
    if(solid)drawPath(p,tint)else drawPath(p,tint,style=Stroke(1.8f*u,cap=StrokeCap.Round,join=StrokeJoin.Round))
}
