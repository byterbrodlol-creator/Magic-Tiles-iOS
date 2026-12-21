package dev.magictiles.android.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlayCircleOutline
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track

internal data class ArtistActions(val play:Boolean,val preview:Boolean,val download:Boolean,val store:Boolean)
internal fun artistActions(hasLocal:Boolean,hasPreview:Boolean,hasStore:Boolean,album:Boolean):ArtistActions =
    if(album)ArtistActions(false,hasPreview,true,false)
    else ArtistActions(hasLocal,!hasLocal&&hasPreview,!hasLocal,hasStore)

/** Separate, real actions: a promotional preview is not a request for a download. */
@Composable internal fun ArtistCatalogActionRow(
    song:ArtistSong,local:Track?,album:Boolean=false,transferInProgress:Boolean=false,
    play:()->Unit,preview:()->Unit,download:()->Unit,openStore:()->Unit
){
    val l=libraryLabels()
    val spectrum=LocalAppearance.current==Appearance.Spectrum
    val accent=libraryAccent()
    val actions=artistActions(local!=null,song.sample!=null,song.store!=null,album)
    val coverSize=if(album)46.dp else 48.dp
    Row(Modifier.fillMaxWidth().heightIn(min=if(album)46.dp else 54.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
        Art(local,Modifier.size(coverSize),RoundedCornerShape(if(spectrum)0.dp else 6.dp))
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            Text(song.title,color=Color.White,fontSize=15.sp,lineHeight=19.sp,fontWeight=FontWeight.Bold,
                maxLines=2,overflow=TextOverflow.Ellipsis)
            if(actions.store)TextButton(onClick=openStore,modifier=Modifier.heightIn(min=44.dp),
                contentPadding=PaddingValues(0.dp)){
                Text("Apple Music ↗",color=accent,fontSize=12.sp,maxLines=1)
            }
        }
        if(actions.play)IconButton(onClick=play,modifier=Modifier.size(44.dp).testTag("artist-local-play")){
            Icon(Icons.Default.PlayArrow,l("Play"),Modifier.size(23.dp),tint=Color.White)
        }
        if(actions.preview)IconButton(onClick=preview,modifier=Modifier.size(44.dp).testTag("artist-preview")){
            Icon(if(album)Icons.Default.PlayCircleOutline else Icons.Default.PlayArrow,
                l("Artist play preview"),Modifier.size(23.dp),tint=Color.White)
        }
        if(actions.download)IconButton(onClick=download,enabled=!transferInProgress,
            modifier=Modifier.size(44.dp).testTag("artist-song-download")){
            Icon(Icons.Default.Download,l("Artist download"),Modifier.size(21.dp),tint=if(transferInProgress)Color.White.copy(alpha=.35f) else Color.White)
        }
    }
    if(!spectrum&&!album)HorizontalDivider(Modifier.padding(start=64.dp),color=Color.White.copy(alpha=.16f))
}
