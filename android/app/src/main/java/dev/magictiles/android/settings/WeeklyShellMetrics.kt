package dev.magictiles.android.settings

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.pow

internal fun weeklySmooth(u:Float):Float=u.coerceIn(0f,1f).let{it*it*(3f-2f*it)}

internal data class WeeklyShellGeometry(
    val width:Float,val inset:Float,val padding:Float,val start:Float,val span:Float,
    val handleY:Float,val reportY:Float,val reportClip:Float,val fade:Float,val headerFade:Float,val landscape:Boolean,
)
internal fun weeklyShellGeometry(width:Float,height:Float,bannerBottom:Float,progress:Float,apple:Boolean):WeeklyShellGeometry {
    val landscape=height<=510f && width>=540f
    val area=width.coerceAtMost(if(landscape)900f else 510f)
    val pad=when{landscape->14f;area<=370f->13f;apple->18f;else->16f}
    val start=minOf(bannerBottom-1f,height-70f).coerceAtLeast(0f)
    val span=maxOf(1f,height-45f-start)
    val u=progress.coerceIn(0f,1f)
    val fade=weeklySmooth((u-.1f)/.9f)
    val edge=start+span*u
    val y=start+(64f-start)*fade
    val mask=minOf(height-64f,edge-y+51f*fade.pow(5)).coerceAtLeast(0f)
    return WeeklyShellGeometry(area,(width-area)*.5f,pad,start,span,edge,y,mask,fade,
        ((fade-.65f)/.35f).coerceIn(0f,1f),landscape)
}


internal data class WeeklyAnchoredChrome(val handleX:Float,val maskInset:Float)

/** Native WeeklyReveal uses the real overview bounds; tablets/split view need not center the banner. */
internal fun weeklyAnchoredChrome(windowWidth:Float,bannerLeft:Float,bannerRight:Float,
    reportInset:Float,fade:Float):WeeklyAnchoredChrome {
    val bannerCenter=(bannerLeft+bannerRight)*.5f
    return WeeklyAnchoredChrome(bannerCenter*(1f-fade)+windowWidth*.5f*fade-74f,
        (bannerLeft-reportInset).coerceAtLeast(0f)*(1f-fade))
}

internal data class WeeklyTabMetrics(
    val width:Float,val height:Float,val y:Float,val topRadius:Float,val bottomRadius:Float,
    val taper:Float,val titleY:Float,val titleAlpha:Float,val gripWidth:Float,val gripY:Float,
    val plateAlpha:Float,val shade:Float,val shadowAlpha:Float,
)
internal fun weeklyTabMetrics(progress:Float,apple:Boolean,glass:Boolean):WeeklyTabMetrics {
    val t=weeklySmooth(progress)
    val openWidth=if(apple)132f else 148f
    val width=openWidth+((if(apple)96f else 74f)-openWidth)*t
    val h=45f-23f*t
    val cap=h*.5f
    val top=cap*t
    val initialBottom=if(glass)26f else if(apple)20f else 0f
    return WeeklyTabMetrics(width,h,17f*t,top,minOf(h-top,initialBottom*(1f-t)+cap*t),
        if(apple)0f else width*.12f*(1f-t),7f+7f*t,(1f-t/.62f).coerceAtLeast(0f),
        35f-2f*t,32f-6f*t,1f-.09f*t,if(glass).94f+.06f*t else 1f,if(glass).22f else .22f*t)
}

/** The Swift WeeklyPull equation, with its zero-velocity retarget and missed-frame clamp. */
internal class WeeklyShellSpring(start:Float,open:Boolean,glass:Boolean) {
    val target=if(open)1f else 0f
    private val displacement=start.toDouble()-target
    internal val nominalSeconds=if(open)if(glass).46 else .38 else .25
    private val omega=7.6/(nominalSeconds*(.56+.44*abs(displacement)))
    private var elapsed=0.0
    fun frame(seconds:Double):Float {
        elapsed+=seconds.coerceIn(0.0,.06)
        val remaining=displacement*(1+omega*elapsed)*exp(-omega*elapsed)
        return if(abs(remaining)<.001)target else (target+remaining).toFloat()
    }
}
