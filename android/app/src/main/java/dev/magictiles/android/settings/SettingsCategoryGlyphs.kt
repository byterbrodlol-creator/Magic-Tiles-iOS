package dev.magictiles.android.settings

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.unit.Dp

/** Spectrum V19 marks ported on their 24-point grid; Apple glyphs are app-drawn equivalents. */
@Composable internal fun SettingsCategoryGlyph(key:String,color:Color,target:Dp,apple:Boolean=false){
    val path=remember(key,apple){settingsCategoryPath(key,apple)}
    Canvas(Modifier.size(target)){
        val factor=size.minDimension/24f
        scale(factor,factor,Offset.Zero){
            if(apple&&key in setOf("lyrics","timer","audio","lockScreen","cloud","telegram"))
                drawPath(path,color)
            else drawPath(path,color,style=Stroke(if(key=="right")1.6f else 1.8f,
                cap=if(apple)StrokeCap.Round else StrokeCap.Butt,join=if(apple)StrokeJoin.Round else StrokeJoin.Miter))
        }
    }
}
private fun settingsCategoryPath(key:String,apple:Boolean)=Path().apply{
    fun shape(vararg xy:Int){
        xy.toList().chunked(2).forEachIndexed{i,p->if(i==0)moveTo(p[0].toFloat(),p[1].toFloat())else lineTo(p[0].toFloat(),p[1].toFloat())}
        close()
    }
    if(apple){when(key){
        "lyrics"->{addRoundRect(RoundRect(Rect(2f,3f,22f,18f),CornerRadius(3f)));shape(6,17,6,22,12,17)
            fillType=PathFillType.EvenOdd;addRect(Rect(7f,8f,10f,12f));addRect(Rect(13f,8f,16f,12f));return@apply}
        "timer"->{moveTo(13f,2f);cubicTo(5f,1f,1f,8f,3f,15f);cubicTo(5f,22f,15f,25f,22f,17f)
            cubicTo(14f,18f,9f,10f,13f,2f);close();return@apply}
        "audio"->{shape(3,9,7,9,13,4,13,20,7,15,3,15);shape(15,8,18,8,20,12,18,16,15,16,17,12)
            shape(19,5,21,5,24,12,21,19,19,19,22,12);return@apply}
        "launch"->{addArc(Rect(3f,4f,21f,22f),-55f,290f);moveTo(12f,2f);lineTo(12f,12f);return@apply}
        "lockScreen"->{addRoundRect(RoundRect(Rect(4f,10f,20f,22f),CornerRadius(2f)));moveTo(6f,10f)
            lineTo(6f,7f);cubicTo(6f,-.5f,18f,-.5f,18f,7f);lineTo(18f,10f);lineTo(15f,10f);lineTo(15f,7f)
            cubicTo(15f,3f,9f,3f,9f,7f);lineTo(9f,10f);close();return@apply}
        "cloud"->{moveTo(5f,20f);cubicTo(-1f,20f,0f,9f,7f,9f);cubicTo(9f,.5f,19f,2f,20f,11f)
            cubicTo(26f,13f,24f,20f,19f,20f);close();return@apply}
        "telegram"->{shape(1,10,23,2,17,22,10,16,6,20,7,13);fillType=PathFillType.EvenOdd
            shape(8,13,20,5,10,15);return@apply}
        "help"->{addOval(Rect(2f,2f,22f,22f));moveTo(8f,9f);cubicTo(8f,4f,17f,5f,16f,10f)
            cubicTo(15f,12f,12f,12f,12f,15f);moveTo(12f,18f);lineTo(12.1f,18f);return@apply}
    }}
    when(key){
        "lockScreen"->{addRoundRect(RoundRect(Rect(5f,1f,19f,23f),CornerRadius(3f)));moveTo(9f,19f);lineTo(15f,19f);moveTo(8f,7f);lineTo(16f,7f)
            lineTo(16f,14f);lineTo(8f,14f);close()}
        "telegram"->{moveTo(2f,10f);lineTo(22f,3f);lineTo(17f,21f);lineTo(10f,15f);lineTo(6f,19f)
            lineTo(7f,12f);close();moveTo(7f,12f);lineTo(22f,3f);moveTo(10f,15f)
            lineTo(22f,3f)}
        "launch"->{moveTo(3f,4f);lineTo(21f,4f);lineTo(21f,20f);lineTo(3f,20f);close()
            moveTo(9f,8f);lineTo(16f,12f);lineTo(9f,16f);close()}
        "appearance"->{moveTo(3f,5f);lineTo(8f,2f);lineTo(16f,2f);lineTo(22f,8f);lineTo(22f,13f)
            lineTo(17f,16f);lineTo(13f,16f);lineTo(11f,21f);lineTo(6f,21f);lineTo(2f,16f)
            lineTo(2f,9f);close();moveTo(7f,7f);lineTo(8f,7f);moveTo(13f,6f)
            lineTo(14f,6f);moveTo(17f,10f);lineTo(18f,10f);moveTo(6f,13f);lineTo(7f,13f)}
        "lyrics"->{moveTo(3f,3f);lineTo(9f,3f);lineTo(9f,9f);lineTo(5f,9f);lineTo(3f,12f)
            moveTo(13f,3f);lineTo(19f,3f);lineTo(19f,9f);lineTo(15f,9f);lineTo(13f,12f)
            moveTo(3f,16f);lineTo(21f,16f);moveTo(3f,21f);lineTo(17f,21f)}
        "audio"->{moveTo(3f,9f);lineTo(7f,9f);lineTo(13f,4f);lineTo(13f,20f);lineTo(7f,15f)
            lineTo(3f,15f);close();moveTo(16f,8f);lineTo(19f,12f);lineTo(16f,16f)
            moveTo(19f,4f);lineTo(23f,12f);lineTo(19f,20f)}
        "performance"->{moveTo(3f,20f);lineTo(3f,10f);lineTo(8f,4f);lineTo(16f,4f);lineTo(21f,10f)
            lineTo(21f,20f);close();moveTo(12f,13f);lineTo(17f,8f);moveTo(6f,12f)
            lineTo(7f,12f);moveTo(12f,7f);lineTo(12f,8f);moveTo(17f,16f);lineTo(18f,16f)}
        "timer"->{moveTo(8f,2f);lineTo(16f,2f);moveTo(12f,2f);lineTo(12f,5f);moveTo(12f,5f)
            lineTo(20f,9f);lineTo(20f,19f);lineTo(12f,22f);lineTo(4f,18f);lineTo(4f,9f)
            close();moveTo(12f,8f);lineTo(12f,14f);lineTo(16f,16f)}
        "help"->{moveTo(4f,5f);lineTo(8f,2f);lineTo(16f,2f);lineTo(20f,6f);lineTo(20f,10f)
            lineTo(12f,15f);lineTo(12f,19f);moveTo(12f,21f);lineTo(13f,21f)}
        "right"->{moveTo(9f,4f);lineTo(17f,12f);lineTo(9f,20f)}
        "back"->{moveTo(15f,4f);lineTo(7f,12f);lineTo(15f,20f)}
        "crossfade"->{moveTo(2f,6f);lineTo(8f,6f);moveTo(13f,6f);lineTo(22f,6f);addOval(Rect(8f,4f,13f,8f))
            moveTo(2f,12f);lineTo(15f,12f);moveTo(20f,12f);lineTo(22f,12f);addOval(Rect(15f,10f,20f,14f))
            moveTo(2f,18f);lineTo(8f,18f);moveTo(13f,18f);lineTo(22f,18f);addOval(Rect(8f,16f,13f,20f))}
        "cloud"->{moveTo(6f,19f);cubicTo(-1f,19f,1f,9f,7f,10f);cubicTo(8f,2f,18f,2f,19f,11f)
            cubicTo(25f,11f,25f,19f,19f,19f);close()}
        "language"->{addOval(Rect(2f,2f,22f,22f));addOval(Rect(7f,2f,17f,22f));moveTo(2f,12f);lineTo(22f,12f)}
        "check"->{moveTo(4f,12f);lineTo(9f,17f);lineTo(20f,6f)}
    }
}
