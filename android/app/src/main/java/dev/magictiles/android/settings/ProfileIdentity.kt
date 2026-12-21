package dev.magictiles.android.settings
import android.provider.Settings
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import org.json.JSONObject
import kotlin.math.*

@Composable internal fun ProfileIdentity(profile:JSONObject,avatarModifier:Modifier=Modifier){
    val k=skin();val ctx=LocalContext.current;val appearance=remember(profile){runCatching{JSONObject(profile.getString("appearance"))}.getOrDefault(JSONObject())}
    val palette=listOf(Color(0xff8bcbe7),Color(0xffa98cf2),Color(0xffeca1c6),Color(0xff9ad9af),Color(0xffebc58b),Color(0xffb6c5da))
    val seed=profile.optString("id").hashCode()
    fun color(key:String,fallback:Color)=runCatching{Color(android.graphics.Color.parseColor(appearance.getString(key)))}.getOrDefault(fallback)
    val main=color("primary",palette[Math.floorMod(seed,palette.size)]);val second=color("secondary",k.panel);val accent=color("particleColor",main)
    val density=appearance.optDouble("density",.35).coerceIn(0.0,1.0);val opacity=appearance.optDouble("opacity",.65).toFloat().coerceIn(0f,1f)
    val speed=appearance.optDouble("speed",.5).toFloat().coerceIn(0f,1f);val size=appearance.optDouble("size",.5).toFloat().coerceIn(0f,1f)
    val preset=appearance.optString("preset","Classic")
    val reduced=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    val moving=!reduced&&speed>0&&preset!="Off"&&density>0
    var time by remember{mutableFloatStateOf(0f)}
    LaunchedEffect(moving,speed){if(moving){var prev=0L;while(true){withFrameMillis{now->if(prev!=0L)time+=(now-prev).coerceIn(0,100)*.001f*speed;prev=now};kotlinx.coroutines.delay(30)}}}
    Box(Modifier.fillMaxWidth().height(170.dp).clip(RoundedCornerShape(k.radius)).background(Brush.linearGradient(listOf(main.copy(alpha=.45f),second.copy(alpha=.65f),k.base)))){
        if(preset!="Off"&&opacity>0)Canvas(Modifier.matchParentSize()){
            val rnd=java.util.Random(seed.toLong());val phase=time
            repeat((density*65).roundToInt()){i->val x0=rnd.nextFloat()*this.size.width;val y0=rnd.nextFloat()*this.size.height;val r=(1+rnd.nextFloat()*3)*(.55f+size*.9f)*this.density
                val x=(x0+sin(phase*(.22f+(i%3)*.1f)+i)*12f);val y=(y0-phase*(1+i%3)*3).mod(this.size.height.coerceAtLeast(1f))
                val c=accent.copy(alpha=(.15f+.6f*rnd.nextFloat())*opacity)
                when(if(preset=="Mixed"||preset=="Auto")listOf("Dust","Sparkles","Orbits","Confetti")[i%4]else preset){
                    "Orbits"->drawCircle(c,r+1,Offset(x,y),style=Stroke(.8f))
                    "Sparkles"->{drawLine(c,Offset(x-r,y),Offset(x+r,y),1.25f);drawLine(c,Offset(x,y-r),Offset(x,y+r),1.25f)}
                    "Confetti"->drawRect(c,Offset(x,y),Size(r,r*2))
                    else->drawCircle(c,r,Offset(x,y))
                }
            }
        }
        Row(Modifier.matchParentSize().padding(20.dp),verticalAlignment=Alignment.CenterVertically){Avatar(profile,82,avatarModifier);Spacer(Modifier.width(14.dp));Column{Text(profile.optString("nickname"),color=Color.White,fontWeight=FontWeight.Bold,fontSize=26.sp);Hint("@"+profile.optString("username"))}}
    }
}

