package dev.magictiles.android.library

import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBackIos
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import java.util.Locale

@Composable internal fun ArtistLibraryHero(name:String,portrait:String?,genre:String,offset:()->Int,onPlay:(()->Unit)?) {
    val spectrum=LocalAppearance.current==Appearance.Spectrum
    val paper=if(spectrum)librarySpectrumBase else Color.Black
    val accent=libraryAccent()
    val l=libraryLabels()
    val reduced=libraryReducedMotion()
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val heroHeight=LibraryGeometry.artistHeroWidth(maxWidth.value,spectrum).dp
        Box(Modifier.fillMaxWidth().height(heroHeight).clipToBounds()
            .background(Brush.linearGradient(listOf(librarySpectrumSurface,accent.copy(alpha=.45f)))),
            contentAlignment=Alignment.BottomStart){
            if(portrait!=null)AsyncImage(model=portrait,contentDescription=null,contentScale=ContentScale.Crop,
                modifier=Modifier.matchParentSize().graphicsLayer{translationY=if(reduced)0f else offset()*.28f})
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                0f to Color.Transparent,.50f to Color.Black.copy(alpha=if(spectrum).15f else .24f),1f to paper)))
            Row(Modifier.fillMaxWidth().padding(if(spectrum)16.dp else 20.dp),
                verticalAlignment=Alignment.Bottom,horizontalArrangement=Arrangement.spacedBy(14.dp)){
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(if(spectrum)10.dp else 6.dp)){
                    if(spectrum)Text(l("ARTIST PROFILE"),fontWeight=FontWeight.Bold,fontSize=11.sp,letterSpacing=1.7.sp,color=accent)
                    ArtistHeroTitle(name,spectrum,reduced)
                    if(genre.isNotBlank())Text(genre,color=Color.White.copy(alpha=.62f),fontSize=15.sp)
                }
                if(!spectrum&&onPlay!=null)IconButton(onClick=onPlay,modifier=Modifier.size(50.dp).clip(CircleShape).background(Color.White)){
                    Icon(Icons.Filled.PlayArrow,l("Play"),Modifier.size(22.dp),tint=Color.Black)
                }
            }
        }
    }
}
@Composable private fun ArtistHeroTitle(name:String,spectrum:Boolean,reduced:Boolean){
    var entered by remember(name){mutableStateOf(reduced||!spectrum)}
    LaunchedEffect(name,reduced){if(!reduced&&spectrum)withFrameNanos{};entered=true}
    val ink=Color(.96f,.96f,.93f)
    val caps=name.uppercase(Locale.getDefault())
    val words=caps.split(' ').filter{it.isNotBlank()}
    val rise=with(LocalDensity.current){17.dp.toPx()}
    val semantics=Modifier.clearAndSetSemantics{contentDescription=name;heading()}
    if(spectrum&&words.size in 1..2&&name.length<=18){
        Column(semantics,verticalArrangement=Arrangement.spacedBy((-6).dp)){
            words.forEachIndexed{line,word->
                Row(horizontalArrangement=Arrangement.spacedBy((-1).dp)){
                    word.forEachIndexed{i,c->
                        val delay=130+29*(i+if(line==0)0 else words.first().length)
                        val p by animateFloatAsState(if(entered||reduced)1f else 0f,
                            if(reduced)snap() else tween(340,delayMillis=delay,easing=libraryCurve),label="artist letter")
                        Text(c.toString(),Modifier.graphicsLayer{translationY=(1-p)*rise;alpha=p},
                            color=ink,fontSize=54.sp,lineHeight=58.sp,fontWeight=FontWeight.Black,fontStyle=FontStyle.Italic)
                    }
                }
            }
        }
    }else{
        val p by animateFloatAsState(if(entered||reduced)1f else 0f,
            if(reduced||!spectrum)snap() else tween(340,delayMillis=130,easing=libraryCurve),label="artist name")
        Text(if(spectrum)caps else name,semantics.graphicsLayer{translationY=(1-p)*rise;alpha=p},
            fontSize=if(spectrum)54.sp else 34.sp,lineHeight=if(spectrum)58.sp else 41.sp,
            fontWeight=if(spectrum)FontWeight.Black else FontWeight.Bold,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,
            maxLines=if(spectrum)4 else 3,color=ink,letterSpacing=0.sp,overflow=TextOverflow.Ellipsis)
    }
}

@Composable internal fun ArtistBack(onBack:()->Unit,modifier:Modifier=Modifier){
    IconButton(onClick=onBack,modifier=modifier.size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha=.55f))){
        Icon(Icons.AutoMirrored.Filled.ArrowBackIos,libraryLabels()("Back"),Modifier.size(16.dp),tint=Color.White)
    }
}

/** Full content-height album route. Requests and confirmations are owned by the caller. */
@Composable internal fun ArtistAlbumPage(close:()->Unit,canDismiss:Boolean=true,content:@Composable ColumnScope.()->Unit){
    val paper=if(LocalAppearance.current==Appearance.Spectrum)librarySpectrumBase else Color.Black
    Dialog(onDismissRequest={if(canDismiss)close()},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)){
        Column(Modifier.fillMaxSize().background(paper).systemBarsPadding()){
            Box(Modifier.fillMaxWidth().height(48.dp).padding(start=12.dp),contentAlignment=Alignment.CenterStart){
                if(canDismiss)ArtistBack(close)
            }
            content()
        }
    }
}
@Composable internal fun ArtistAlbumVisualTitle(title:String,artist:String,artworkUri:String?=null){
    val accent=libraryAccent();val spectrum=LocalAppearance.current==Appearance.Spectrum
    Row(Modifier.fillMaxWidth().heightIn(min=68.dp),verticalAlignment=Alignment.CenterVertically,
        horizontalArrangement=Arrangement.spacedBy(12.dp)){
        Box(Modifier.size(68.dp).background(librarySpectrumSurface),contentAlignment=Alignment.Center){
            if(artworkUri!=null)AsyncImage(model=artworkUri,contentDescription=null,contentScale=ContentScale.Crop,modifier=Modifier.fillMaxSize())
            else Icon(Icons.Filled.MusicNote,null,Modifier.size(21.dp),tint=accent.copy(alpha=.48f))
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            Text(title,fontSize=22.sp,lineHeight=27.sp,fontWeight=FontWeight.Bold,
                fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,maxLines=3,overflow=TextOverflow.Ellipsis,color=Color.White)
            Text(artist,fontSize=15.sp,color=Color.White.copy(alpha=.60f),maxLines=1,overflow=TextOverflow.Ellipsis)
        }
    }
}
@Composable internal fun ArtistGetAll(enabled:Boolean,onClick:()->Unit,label:String=libraryLabels()("Artist album get all")){
    val accent=libraryAccent();val spectrum=LocalAppearance.current==Appearance.Spectrum
    val ink=libraryInk(accent)
    Row(Modifier.fillMaxWidth().heightIn(min=52.dp).clip(LibrarySlant(0f,.26f))
        .background(if(enabled)accent else accent.copy(alpha=.4f)).clickable(enabled=enabled,role=Role.Button,onClick=onClick)
        .padding(horizontal=15.dp),horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
        Text(label.uppercase(Locale.getDefault()),Modifier.weight(1f),fontSize=15.sp,lineHeight=19.sp,letterSpacing=0.sp,
            fontWeight=FontWeight.Bold,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,color=ink)
        Icon(Icons.Default.Download,null,Modifier.size(20.dp),tint=ink)
    }
}
