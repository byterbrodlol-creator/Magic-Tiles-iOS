package dev.magictiles.android.library

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke

/** Original Android vectors for the reference's symbol roles; no platform icon assets are embedded. */
internal enum class AppleLibrarySymbol { Playlists,Artists,Albums,Songs,Favorites,Flac,Wave,Online,Chevron,DockLibrary }

@Composable internal fun AppleLibraryMark(symbol:AppleLibrarySymbol,ink:Color,modifier:Modifier=Modifier)=Canvas(modifier){
    val u=size.minDimension/24f
    val x0=(size.width-u*24)/2
    val y0=(size.height-u*24)/2
    fun at(x:Float,y:Float)=Offset(x0+x*u,y0+y*u)
    fun rule(x:Float,y:Float,x2:Float,y2:Float,width:Float=1.4f){drawLine(ink,at(x,y),at(x2,y2),width*u,StrokeCap.Round)}
    fun trace(outline:Float?,make:Path.((Float,Float)->Offset)->Unit){
        val p=Path().apply{make(::at)}
        if(outline==null)drawPath(p,ink) else drawPath(p,ink,style=Stroke(outline*u,cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
    fun poly(vararg coords:Float,close:Boolean=false,width:Float?=null)=trace(width){point->
        for(i in coords.indices step 2){val q=point(coords[i],coords[i+1]);if(i==0)moveTo(q.x,q.y)else lineTo(q.x,q.y)}
        if(close)this.close()
    }
    fun note(x:Float){
        trace(null){point->
            fun m(a:Float,b:Float){val q=point(x+a,b);moveTo(q.x,q.y)}
            fun l(a:Float,b:Float){val q=point(x+a,b);lineTo(q.x,q.y)}
            fun q(a:Float,b:Float,c:Float,d:Float){val p1=point(x+a,b);val p2=point(x+c,d);quadraticTo(p1.x,p1.y,p2.x,p2.y)}
            m(1.1f,16.3f);l(1.1f,4.6f);q(1.1f,3.8f,1.9f,3.6f);l(7.5f,2.2f)
            q(8.35f,2f,8.35f,2.9f);l(8.35f,6.45f);q(8.35f,7.15f,7.65f,7.3f);l(2.65f,8.6f)
            l(2.65f,17.4f);q(2.65f,21.6f,-.5f,21.95f);q(-3.7f,22.35f,-3.7f,19.65f)
            q(-3.7f,17f,1.1f,16.3f);close()
        }
    }
    fun rounded(x:Float,y:Float,w:Float,h:Float,r:Float,outline:Float?=null){
        if(outline==null)drawRoundRect(ink,at(x,y),Size(w*u,h*u),CornerRadius(r*u))
        else drawRoundRect(ink,at(x,y),Size(w*u,h*u),CornerRadius(r*u),style=Stroke(outline*u))
    }
    when(symbol){
        AppleLibrarySymbol.Playlists->{
            rule(2.5f,6.4f,11.3f,6.4f,1.25f);rule(2.5f,9.9f,11.3f,9.9f,1.25f)
            rule(2.5f,13.4f,11.3f,13.4f,1.25f);note(13.45f)
        }
        AppleLibrarySymbol.Artists->{
            // Diagonal microphone with separate cap and stand, rather than a vertical recording mic.
            rule(12.1f,15.2f,12.1f,21.4f,1.5f)
            poly(3.2f,20.2f,12.9f,8.5f,16.2f,11.8f,4.6f,21.3f,close=true,width=1.35f)
            rule(2.45f,21.5f,3.7f,20.2f,1.15f)
            trace(null){point->
                fun m(a:Float,b:Float){val q=point(a,b);moveTo(q.x,q.y)}
                fun l(a:Float,b:Float){val q=point(a,b);lineTo(q.x,q.y)}
                fun q(a:Float,b:Float,c:Float,d:Float){val p1=point(a,b);val p2=point(c,d);quadraticTo(p1.x,p1.y,p2.x,p2.y)}
                m(14.55f,3.8f);q(18.9f,.2f,21.15f,3.9f);q(23.05f,6.8f,19.95f,9.2f);close()
                m(13.75f,4.6f);l(19.15f,10f);q(17.55f,12.65f,14.55f,10.6f);q(11.25f,8.45f,13.75f,4.6f);close()
            }
        }
        AppleLibrarySymbol.Albums,AppleLibrarySymbol.DockLibrary->{
            val dock=symbol==AppleLibrarySymbol.DockLibrary
            // Separate stack layers stay visible when the ticket body is filled in the dock.
            rounded(7.4f,.35f,9.2f,1.15f,.57f)
            rounded(5.5f,2.6f,13f,1.55f,.76f)
            if(dock)rounded(3.4f,5.55f,17.2f,17.65f,3.05f)
            else rounded(4.15f,6.6f,15.7f,15.7f,2.2f,1.55f)
        }
        AppleLibrarySymbol.Songs->note(9.7f)
        AppleLibrarySymbol.Favorites->poly(12f,2.1f,14.55f,9.3f,22.3f,9.5f,16.12f,14.18f,
            18.42f,21.8f,12f,17.31f,5.58f,21.8f,7.88f,14.18f,1.7f,9.5f,9.45f,9.3f,close=true,width=1.45f)
        AppleLibrarySymbol.Flac->{
            val bars=listOf(4f to 3.2f,7.3f to 11f,10.6f to 19.15f,13.9f to 8.6f,17.2f to 14.3f,20.5f to 5.2f)
            bars.forEach{(x,h)->rule(x,12f-h/2,x,12f+h/2,1.45f)}
        }
        AppleLibrarySymbol.Wave->poly(2.55f,12.85f,7.2f,12.85f,9.6f,2.5f,12.83f,21.5f,
            15.9f,7.4f,17.28f,12.85f,21.35f,12.85f,width=1.38f)
        AppleLibrarySymbol.Online->{
            drawCircle(ink,9.3f*u,at(12f,12f),style=Stroke(1.34f*u))
            rule(2.9f,12f,21.1f,12f,1.2f);rule(12f,3.35f,12f,20.65f,1.2f)
            trace(1.2f){point->
                fun m(a:Float,b:Float){val q=point(a,b);moveTo(q.x,q.y)}
                fun q(a:Float,b:Float,c:Float,d:Float){val p1=point(a,b);val p2=point(c,d);quadraticTo(p1.x,p1.y,p2.x,p2.y)}
                m(12f,2.75f);q(3.25f,12f,12f,21.25f)
                m(12f,2.75f);q(20.75f,12f,12f,21.25f)
                m(5f,6.5f);q(12f,10.6f,19f,6.5f)
                m(5f,17.5f);q(12f,13.4f,19f,17.5f)
            }
        }
        AppleLibrarySymbol.Chevron->poly(10.3f,2.25f,20.4f,12f,10.3f,21.75f,width=2.9f)
    }
}
