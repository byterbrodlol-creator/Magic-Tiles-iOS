package dev.magictiles.android.player

import kotlin.math.*

/** Mirrors the authored geometry in MusicAppearance and OfflineSeekGeometry. Values are dp. */
internal object PlayerVisualGeometry {
    const val APPLE_CONTENT_MAX=540f
    const val APPLE_COMPACT_HEIGHT=670f
    const val APPLE_HEADER=56f
    const val APPLE_RAIL_HIT=44f
    const val APPLE_RAIL_IDLE=7f
    const val APPLE_RAIL_DRAG=12f
    const val SPECTRUM_WAVE_BINS=104
    const val SPECTRUM_PAD=6f

    data class Stage(val headerTop:Float,val artworkHeight:Float,val coverSide:Float)
    fun appleStage(width:Float,height:Float,compact:Boolean):Stage{
        val bottom=max(0f,height-APPLE_HEADER-(if(compact)6f else 16f))
        val art=max(0f,bottom-(if(compact)14f else 26f))
        return Stage(bottom,art,max(1f,min(width-64f,art)))
    }
    fun spectrumCover(width:Float,vinyl:Boolean)=max(1f,min(if(vinyl)250f else 260f,width*(if(vinyl).62f else .66f)))
    fun disclosure(travel:Float):Boolean?=when{
        !travel.isFinite()->null
        travel< -18f->true
        travel>18f->false
        else->null
    }
    fun fraction(position:Float,pad:Float,width:Float):Float=
        if(!position.isFinite() || !width.isFinite() || width<=0f)0f else ((position-pad)/width).coerceIn(0f,1f)
    fun spectrumBar(peak:Float,height:Float,morph:Float,centered:Boolean):Pair<Float,Float>{
        val closed=(height-3f)/2
        val wave=max(3f,peak.coerceIn(0f,1f)*(height-4f))
        val y=if(centered)(height-wave)/2 else height-wave
        val t=morph.coerceIn(0f,1f)
        return closed*(1-t)+y*t to 3f*(1-t)+wave*t
    }
}

internal enum class RailAxis { Pending,Horizontal,Vertical }

/** One pointer and one classified gesture. Vertical moves never commit an Apple seek. */
internal class PlayerRailGesture(private val x:Float,private val y:Float,private val fullWidth:Float,
                                  private val pad:Float,progress:Float,private val apple:Boolean,
                                  private val horizontalOnly:Boolean) {
    var axis=RailAxis.Pending;private set
    private val width=(fullWidth-2*pad).coerceAtLeast(1f)
    private val grab=(x-progress*width-pad).takeIf{apple && abs(it)<=10f} ?: 0f
    fun update(nextX:Float,nextY:Float):RailAxis{
        if(axis!=RailAxis.Pending)return axis
        val dx=abs(nextX-x);val dy=abs(nextY-y)
        if(max(dx,dy)>=(if(apple)6f else 7f)){
            axis=if(horizontalOnly && dy>dx*(if(apple)1.4f else 1f))RailAxis.Vertical else RailAxis.Horizontal
        }
        return axis
    }
    fun preview(at:Float):Float?=when{
        axis==RailAxis.Vertical->null
        at<=pad->0f
        at>=fullWidth-pad->1f
        else->PlayerVisualGeometry.fraction(at-grab,pad,width)
    }
    fun commit(at:Float):Float?=when(axis){
        RailAxis.Vertical->null
        RailAxis.Horizontal->preview(at)
        RailAxis.Pending->PlayerVisualGeometry.fraction(at,pad,width)
    }
}
