package dev.magictiles.android.settings

import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

internal const val PROFILE_OPEN_MILLIS=380
internal const val PROFILE_CLOSE_MILLIS=320
internal data class ProfileAnchor(val x:Float,val y:Float,val width:Float,val height:Float=width) {
    val cx get()=x+width/2
    val cy get()=y+height/2
    fun visibleIn(w:Float,h:Float):Boolean=width>0f&&height>0f&&x<w&&y<h&&x+width>0f&&y+height>0f
}
internal data class ProfilePortalFrame(val bounds:ProfileAnchor,val corner:Float,val opacity:Float)
internal data class ProfileAvatarFlight(val cx:Float,val cy:Float,val side:Float)

internal fun profileOpenPosition(time:Float):Float=1f-(1f-time.coerceIn(0f,1f)).pow(2.1f)
internal fun profileElasticImpulse(time:Float):Float=.028f*sin(PI*time.coerceIn(0f,1f)).pow(2).toFloat()
internal fun profileEase(time:Float):Float=1f-(1f-time.coerceIn(0f,1f)).pow(3f)
internal fun profileOvershoot(time:Float,overshoot:Float=.16f):Float {
    val t=time.coerceIn(0f,1f)
    return if(t<.58f)(1f+overshoot)*weeklySmooth(t/.58f) else 1f+overshoot*(1-weeklySmooth((t-.58f)/.42f))
}
internal fun profilePortalFrame(source:ProfileAnchor?,width:Float,height:Float,position:Float):ProfilePortalFrame {
    val t=position.coerceIn(0f,1f)
    val d=(source?.width?:1f).coerceAtLeast(1f)
    val x=source?.cx?:width/2
    val y=source?.cy?:height/2
    val w=d+(width-d)*t
    val h=d+(height-d)*t
    val cx=x+(width/2-x)*t
    val cy=y+(height/2-y)*t
    return ProfilePortalFrame(ProfileAnchor(cx-w/2,cy-h/2,w,h),d/2*(1-t),weeklySmooth(t/.24f))
}
internal fun profileAvatarFlight(source:ProfileAnchor,target:ProfileAnchor,position:Float,elastic:Float):ProfileAvatarFlight{
    val t=position.coerceIn(0f,1f)
    return ProfileAvatarFlight(source.cx+(target.cx-source.cx)*t,source.cy+(target.cy-source.cy)*t,
        (source.width+(target.width-source.width)*t).coerceAtLeast(1f)*(1f+elastic.coerceAtLeast(0f)))
}
