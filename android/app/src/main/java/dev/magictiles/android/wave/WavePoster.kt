package dev.magictiles.android.wave

import android.provider.Settings
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.delay
import kotlin.math.*

/** Procedural Offset print. Decorative rings are artwork, never used as a playhead waveform. */
@Composable internal fun WavePoster(mood:Mood,dark:Boolean,active:Boolean,apple:Boolean,seed:String,modifier:Modifier){
    val ctx=LocalContext.current
    val reduced=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    val paper=when(mood){Mood.Joy->Color(0xffffcb32);Mood.Sad->Color(0xff94a7fc);Mood.Calm->Color(0xffa6e2bf);else->Color(0xffff532e)}
    val ink=when(mood){Mood.Joy->Color(0xff231810);Mood.Sad->Color(0xff161630);Mood.Calm->Color(0xff103d31);else->Color(0xff10100e)}
    val t=remember{mutableFloatStateOf(1.2f)}
    LaunchedEffect(active,reduced,seed){if(active&&!reduced&&seed.isEmpty()){val start=android.os.SystemClock.elapsedRealtime()
        while(true){t.floatValue=1.2f+((android.os.SystemClock.elapsedRealtime()-start)%600_000L)/1000f;delay(42)}}else t.floatValue=1.2f}
    val marks=remember(seed){val rand=java.util.Random(if(seed.isEmpty())0x4d7957617665L else seed.hashCode().toLong());List(22){i->floatArrayOf(
        if(i%2==0).035f+.25f*rand.nextFloat() else .72f+.245f*rand.nextFloat(),.1f+.79f*rand.nextFloat(),4.8f+5.2f*rand.nextFloat(),9*rand.nextFloat(),2.5f+2.8f*rand.nextFloat())}}
    Canvas(modifier){
        val bg=if(apple)ink else paper
        drawRect(color=if(dark)Color(bg.red*.32f,bg.green*.32f,bg.blue*.32f,1f) else bg)
        val shade=if(apple||dark)paper else ink
        val phase=t.floatValue*.30f;val side=min(size.width*.37f,size.height*.43f)
        val radius=side*(1+.022f*sin(phase*.8f));val origin=Offset(size.width*.51f,size.height*.49f)
        val rings=Path()
        for(i in 1..23){
            val v=i/23f;val twist=v*3.2f+.62f*sin(phase*.73f)
            for(j in 0 until 64){
                val a=(j*2*PI/64).toFloat();val r=radius*v*(.88f+.11f*cos(3*a+twist)+.028f*cos(2*a-phase+1.4f*v))
                val y=sin(a)*r;val x=cos(a)*r*1.13f+.075f*sin(phase+v)*y
                if(j==0)rings.moveTo(origin.x+x,origin.y+y)else rings.lineTo(origin.x+x,origin.y+y)
            };rings.close()
        }
        drawPath(rings,shade.copy(alpha=.86f),style=Stroke(max(.85f,side/66)))
        marks.forEach{m->val f=((t.floatValue+m[3])/m[2])%1;val e=max(0f,sin(((f*1.65f-.30f)*PI).toFloat())).let{it*it}
            if(e>.015f){val n=m[4]*(.8f+.2f*e)*density;drawRect(shade.copy(alpha=.31f*e),Offset(size.width*m[0],size.height*m[1]),Size(n,n))}}
    }
}
