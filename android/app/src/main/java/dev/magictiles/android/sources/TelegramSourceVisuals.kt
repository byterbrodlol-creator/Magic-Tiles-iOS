package dev.magictiles.android.sources

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.*
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.settings.tr

/** Native 320×124 artwork normalized to its frame, drawn from the Swift vector dimensions. */
@Composable internal fun TelegramConnectionArt(phase:String){
    val accent=sourceAccent()
    val reduced=sourceReduced()
    val progress=when(phase){"Phone"->.13f;"Code","Email","Email code"->.36f;"Password"->.54f;"Ready"->.66f;else->0f}
    val stage by animateFloatAsState(progress,if(reduced)snap()else spring(.78f,stiffness(.65)),label="Login artwork offset")
    val glyph=when(phase){"Code","Email code"->SourceGlyph.CODE;"Password"->SourceGlyph.LOCK
        "Email"->SourceGlyph.PERSON;"Ready"->SourceGlyph.CHECK;else->SourceGlyph.PLANE}
    BoxWithConstraints(Modifier.fillMaxWidth().height(124.dp).clipToBounds()
        .background(sourceMix(accent,SourceBase,.96f)).testTag("telegram.connection.art"),contentAlignment=Alignment.Center){
        val ratio=(maxWidth/320.dp).coerceAtLeast(1f)
        Canvas(Modifier.matchParentSize()){
            val scale=maxOf(size.width/320f,size.height/124f)
            val left=(size.width-320f*scale)*.5f
            val top=(size.height-124f*scale)*.5f
            fun point(x:Float,y:Float)=Offset(left+x*scale,top+y*scale)
            fun strip(x:Float,w:Float)=Path().apply{
                moveTo(point(x,124f).x,point(x,124f).y);lineTo(point(x+75,0f).x,point(x+75,0f).y)
                lineTo(point(x+75+w,0f).x,point(x+75+w,0f).y);lineTo(point(x+w,124f).x,point(x+w,124f).y);close()
            }
            for(i in -5..4){
                val far=i*170f+stage*126f
                val near=i*116f+stage*252f
                drawPath(strip(far+10,95f),accent.copy(alpha=.025f))
                drawLine(accent.copy(alpha=.08f),point(far,124f),point(far+75,0f),1.dp.toPx())
                drawPath(strip(near+42,44f),Brush.horizontalGradient(listOf(accent.copy(alpha=.19f),accent.copy(alpha=.02f))))
                drawPath(strip(near+98,8f),accent.copy(alpha=.09f))
                drawLine(accent.copy(alpha=.17f),point(near+68,124f),point(near+143,0f),1.dp.toPx())
            }
            val brackets=listOf(listOf(120 to 24,107 to 24,107 to 100,120 to 100),
                listOf(200 to 24,213 to 24,213 to 100,200 to 100),listOf(26 to 12,12 to 12,12 to 26),
                listOf(294 to 112,308 to 112,308 to 98))
            for(bracket in brackets)for((a,b)in bracket.zipWithNext())drawLine(accent.copy(alpha=.4f),
                point(a.first.toFloat(),a.second.toFloat()),point(b.first.toFloat(),b.second.toFloat()),1.dp.toPx())
        }
        Box(Modifier.size(68.dp*ratio).background(sourceMix(accent,SourceBase,.92f))
            .border(1.dp,accent.copy(alpha=.65f)).padding(6.dp*ratio).border(1.dp,accent.copy(alpha=.18f)),
            contentAlignment=Alignment.Center){
            listOf(SourceGlyph.PLANE,SourceGlyph.CODE,SourceGlyph.LOCK,SourceGlyph.PERSON,SourceGlyph.CHECK).forEach{item->
                val active=item==glyph
                val opacity by animateFloatAsState(if(active)1f else 0f,if(reduced)snap()else spring(.78f,stiffness(.38)),label="Login icon")
                SourceIcon(item,accent,42.dp*ratio,Modifier.graphicsLayer{alpha=opacity;translationY=if(reduced)0f else 5.dp.toPx()*ratio*(1-opacity)})
            }
        }
    }
}

@Composable internal fun TelegramSourceField(label:String,value:String,keyboard:KeyboardType=KeyboardType.Text,
    secret:Boolean=false,enabled:Boolean=true,canReveal:Boolean=false,change:(String)->Unit){
    val hint=tr(label)
    val accent=sourceAccent()
    var reveal by remember{mutableStateOf(false)}
    val revealHint=tr("Telegram toggle password")
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(8.dp)){
        SourceLabel(hint.uppercase(),10,color=SourceOfflineMuted,weight=FontWeight.Black,tracking=.5f)
        BasicTextField(value,change,singleLine=true,enabled=enabled,modifier=Modifier.fillMaxWidth().semantics{contentDescription=hint},
            textStyle=TextStyle(color=SourceOfflineText,fontSize=16.sp,platformStyle=PlatformTextStyle(includeFontPadding=false)),
            keyboardOptions=KeyboardOptions(keyboardType=keyboard),cursorBrush=SolidColor(accent),
            visualTransformation=if(secret&&!reveal)PasswordVisualTransformation()else VisualTransformation.None,
            decorationBox={field->
                Box(sourcePanel(Modifier.fillMaxWidth(),10).heightIn(min=52.dp)){
                    Row(Modifier.align(Alignment.CenterStart).fillMaxWidth().padding(start=13.dp),
                        verticalAlignment=Alignment.CenterVertically){
                        Box(Modifier.weight(1f)){
                            if(value.isEmpty())SourceLabel(hint,16,color=SourceOfflineMuted,lines=1)
                            field()
                        }
                        if(canReveal)SourcePress(Modifier.semantics{contentDescription=revealHint},onClick={reveal=!reveal}){
                            Box(Modifier.size(44.dp),contentAlignment=Alignment.Center){SourceIcon(SourceGlyph.EYE,accent)}
                        }
                    }
                    Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(1.dp).background(Color.White.copy(alpha=.12f)))
                }
            })
    }
}

@Composable internal fun TelegramCollectionHeader(card:TgCard,saved:Int?){
    val appearance=LocalAppearance.current
    val accent=sourceAccent()
    val size=if(appearance==Appearance.Spectrum)82.dp else if(appearance==Appearance.IOS26)88.dp else 78.dp
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
        val shape=RoundedCornerShape(if(appearance==Appearance.IOS26)14.dp else if(appearance==Appearance.IOS18)9.dp else 0.dp)
        Box(Modifier.size(size).clip(shape).background(sourceMix(accent,SourceSurface,.9f)),contentAlignment=Alignment.Center){
            SourceIcon(if(card.kind=="album")SourceGlyph.RECORD else SourceGlyph.NOTE,accent,30.dp)
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            val kind=tr(if(card.kind=="album")"Album" else "Playlist")
            SourceLabel(if(appearance==Appearance.Spectrum)kind.uppercase()else kind,12,color=accent,weight=FontWeight.Black,tracking=1.3f)
            SourceLabel(card.name,17,weight=FontWeight.Bold,lines=3)
            SourceLabel(if(saved==null)listOfNotNull(card.artist.takeIf{it.isNotBlank()},"${card.total} "+tr("Tracks")).joinToString(" · ")
                else tr("Saved")+" "+saved+" / "+card.total,12,color=SourceOfflineMuted,lines=1)
        }
    }
}

@Composable internal fun TelegramSourceAction(label:String,enabled:Boolean,collection:Boolean=false,onClick:()->Unit){
    val appearance=LocalAppearance.current
    val accent=sourceAccent()
    val apple=appearance!=Appearance.Spectrum
    val ink=if(apple)Color.White else sourceInk(accent)
    SourcePress(Modifier.fillMaxWidth(),enabled=enabled,menu=true,onClick=onClick){
        Box(Modifier.fillMaxWidth().heightIn(min=(if(!collection)52 else if(apple)46 else 51).dp)
            .graphicsLayer{alpha=if(enabled)1f else .42f},contentAlignment=Alignment.Center){
            if(apple){
                Box(Modifier.matchParentSize().background(accent,RoundedCornerShape((if(appearance==Appearance.IOS26)28 else 11).dp)))
            }else Canvas(Modifier.matchParentSize()){drawPath(sourceSlant(size.width,size.height,0f,.26f),accent)}
            if(apple&&collection)SourceLabel(label,16,color=ink,weight=FontWeight.SemiBold,lines=1)
            else Row(Modifier.fillMaxWidth().padding(horizontal=(if(collection)17 else 16).dp),
                verticalAlignment=Alignment.CenterVertically){
                SourceLabel(if(collection)label.uppercase()else label,16,Modifier.weight(1f),ink,FontWeight.Black,1,italic=!collection)
                SourceIcon(SourceGlyph.ARROW,ink,20.dp,if(collection)Modifier.rotate(-45f) else Modifier)
            }
        }
    }
}
