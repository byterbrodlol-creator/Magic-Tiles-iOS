package dev.magictiles.android.game

import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.util.LruCache
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.Coil
import coil.request.ImageRequest
import coil.request.SuccessResult
import dev.magictiles.android.library.LibraryPlaylist
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.*
import kotlin.math.*

private val playlistText=TextStyle(platformStyle=PlatformTextStyle(includeFontPadding=false))
private val danger=Color(0xFFFF6B6A)

@Composable internal fun GamePlaylistLibrary(store:LibraryStore,tracks:List<Track>,palette:GamePalette,spectrum:Boolean,close:()->Unit){
    val lists by remember(store){store.observePlaylists()}.collectAsState(emptyList())
    GamePlaylistSheet(lists,tracks,palette,spectrum,
        add={name->store.savePlaylist(name,emptyList())},
        setTrack={id,track,include->if(include)store.addToPlaylist(id,listOf(track)) else store.removeFromPlaylist(id,track)},
        delete=store::deletePlaylist,close=close)
}

/** The Game Settings sheet projects the same local playlist store as the music library, not a second catalog. */
@Composable internal fun GamePlaylistSheet(
    lists:List<LibraryPlaylist>,tracks:List<Track>,palette:GamePalette,spectrum:Boolean,
    add:suspend (String)->Long,setTrack:suspend (Long,String,Boolean)->Unit,delete:suspend (Long)->Unit,close:()->Unit,
    reduced:Boolean=rhythmReduced()
){
    val scope=rememberCoroutineScope()
    val onClose by rememberUpdatedState(close)
    val motion=remember{Animatable(if(reduced)0f else 1f)}
    val accent=if(spectrum)RhythmSpectrum.accent(palette.accent) else palette.accent
    var closing by remember{mutableStateOf(false)}
    var pending by remember{mutableStateOf(false)}
    var error by remember{mutableStateOf(false)}
    var name by rememberSaveable{mutableStateOf("")}
    var selected by rememberSaveable{mutableStateOf<Long?>(null)}
    var deleting by rememberSaveable{mutableStateOf<Long?>(null)}
    val detail=lists.firstOrNull{it.id==selected}
    val lookup=remember(tracks){tracks.associateBy{it.id}}
    val manageScroll=rememberLazyListState()
    fun perform(block:suspend ()->Unit){
        if(pending||closing)return
        pending=true;error=false
        scope.launch{
            try{block()}catch(e:CancellationException){throw e}
            catch(e:Exception){error=true}finally{pending=false}
        }
    }
    fun closeSheet(){
        if(closing||pending)return
        closing=true
        scope.launch{
            if(!reduced)motion.animateTo(1f,tween(220,easing=FastOutSlowInEasing))
            onClose()
        }
    }
    fun back(){
        if(deleting!=null)deleting=null
        else if(spectrum&&selected!=null)selected=null
        else closeSheet()
    }
    LaunchedEffect(reduced){if(reduced)motion.snapTo(0f)else motion.animateTo(0f,tween(310,easing=LinearOutSlowInEasing))}
    Dialog(onDismissRequest=::back,properties=DialogProperties(usePlatformDefaultWidth=false,dismissOnClickOutside=false)){
        Box(Modifier.fillMaxSize().padding(top=20.dp),contentAlignment=Alignment.BottomCenter){
            Column(Modifier.widthIn(max=620.dp).fillMaxSize().graphicsLayer{translationY=size.height*motion.value}
                .clip(RoundedCornerShape(topStart=24.dp,topEnd=24.dp))
                .background(if(spectrum)RhythmSpectrum.Base else palette.screen).testTag("game.playlists.sheet")){
                val dismissDrag by rememberUpdatedState(::closeSheet)
                val down=if(reduced)Modifier else Modifier.pointerInput(Unit){
                    var displacement=0f
                    detectVerticalDragGestures(onDragStart={displacement=0f},onDragEnd={
                        if(displacement>=52.dp.toPx())dismissDrag()
                    }){change,dy->change.consume();displacement=max(0f,displacement+dy)}
                }
                Box(Modifier.fillMaxWidth().height(16.dp).then(down),contentAlignment=Alignment.Center){
                    Box(Modifier.size(36.dp,5.dp).background(Color.White.copy(alpha=.30f),CircleShape))
                }
                if(spectrum){
                    Box(Modifier.weight(1f).fillMaxWidth().clipToBounds()){
                        LazyColumn(Modifier.fillMaxSize().then(if(detail==null)Modifier else Modifier.clearAndSetSemantics{}),
                            state=manageScroll,verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(16.dp)){
                            item{PlaylistHeader("PLAYLISTS",accent,::closeSheet)}
                            item{PlaylistBanner(palette){
                                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){
                                    PlaylistLabel(tr("MUSIC LIBRARY"),11,accent,FontWeight.Bold)
                                    PlaylistLabel(tr("YOUR PLAYLISTS."),26,weight=FontWeight.Black,italic=true)
                                    PlaylistLabel(playlistCount(lists.size),12,gameSettingsQuiet)
                                }
                                Box(Modifier.size(92.dp).background(RhythmSpectrum.Surface),contentAlignment=Alignment.Center){
                                    SettingsGlyph(GameSettingsGlyph.Library,accent,36.dp)
                                }
                            }}
                            item{PlaylistSection("NEW PLAYLIST",spectrum)}
                            item{PlaylistName(name,accent,spectrum){name=it}}
                            item{PlaylistAction("CREATE PLAYLIST",accent,enabled=name.isNotBlank()&&!pending){
                                perform{selected=add(name.trim());name=""}
                            }}
                            if(error)item{PlaylistError()}
                            item{PlaylistSection("MY PLAYLISTS",spectrum)}
                            items(lists,key={it.id}){list->
                                val art=remember(list.trackIds,lookup){list.trackIds.mapNotNull(lookup::get)}
                                Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface),verticalAlignment=Alignment.CenterVertically){
                                    Row(Modifier.weight(1f).heightIn(min=82.dp).rhythmTap(enabled=!pending,label=list.name){selected=list.id}.padding(10.dp),
                                        horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
                                        PlaylistSleeve(list,art,62.dp,palette)
                                        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                                            PlaylistLabel(list.name,17,weight=FontWeight.Black,italic=true,lines=2)
                                            PlaylistLabel(trackCount(list.trackIds.size),12,gameSettingsQuiet)
                                        }
                                        SettingsGlyph(GameSettingsGlyph.Forward,accent,16.dp)
                                    }
                                    Box(Modifier.size(44.dp,64.dp).rhythmTap(enabled=!pending,label=tr("Delete")+" "+list.name){deleting=list.id},
                                        contentAlignment=Alignment.Center){SettingsGlyph(GameSettingsGlyph.Trash,danger,18.dp)}
                                }
                            }
                            if(lists.isEmpty())item{PlaylistLabel(tr("No playlists yet."),12,gameSettingsQuiet)}
                        }
                        AnimatedPlaylistDetail(detail,accent,reduced){list->
                            val art=remember(list.trackIds,lookup){list.trackIds.mapNotNull(lookup::get)}
                            val membership=remember(list.trackIds){list.trackIds.toSet()}
                            LazyColumn(Modifier.fillMaxSize().testTag("game.playlists.detail"),verticalArrangement=Arrangement.spacedBy(8.dp),
                                contentPadding=PaddingValues(16.dp)){
                                item{PlaylistHeader("EDIT PLAYLIST",accent){selected=null}}
                                item{PlaylistBanner(palette){
                                    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){
                                        PlaylistLabel(tr("PLAYLIST"),11,accent,FontWeight.Bold)
                                        PlaylistLabel(list.name.uppercase(),26,weight=FontWeight.Black,italic=true,lines=3)
                                    }
                                    PlaylistSleeve(list,art,96.dp,palette)
                                }}
                                item{Column(Modifier.fillMaxWidth().background(RhythmSpectrum.Plate,RhythmSlant(0f,.12f)).padding(12.dp),
                                    verticalArrangement=Arrangement.spacedBy(4.dp)){
                                    PlaylistLabel(tr("TRACKS IN PLAYLIST"),9,Color(0xff454545),FontWeight.Black)
                                    PlaylistLabel(list.trackIds.size.toString(),26,RhythmSpectrum.Base,FontWeight.Black,italic=true)
                                }}
                                item{
                                    PlaylistSection("MUSIC LIBRARY",spectrum)
                                    PlaylistLabel(tr("Tap a track to add or remove it from this playlist."),12,gameSettingsQuiet)
                                }
                                if(error)item{PlaylistError()}
                                playlistTracks(tracks,membership,accent,spectrum,pending){track,include->
                                    perform{setTrack(list.id,track.id,include)}
                                }
                                item{PlaylistAction("DONE",accent){selected=null}}
                            }
                        }
                    }
                } else {
                    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically){
                        Spacer(Modifier.width(58.dp))
                        Box(Modifier.weight(1f),contentAlignment=Alignment.Center){PlaylistLabel(tr("Playlists"),17,weight=FontWeight.SemiBold)}
                        Box(Modifier.heightIn(min=44.dp).rhythmTap(label=tr("Done"),scale=1f,onClick=::closeSheet),
                            contentAlignment=Alignment.Center){PlaylistLabel(tr("Done"),17,accent,FontWeight.Medium)}
                    }
                    val membership=remember(detail?.trackIds){detail?.trackIds.orEmpty().toSet()}
                    LazyColumn(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(horizontal=16.dp,vertical=12.dp)){
                        item{PlaylistSection("New playlist",false)}
                        item{PlaylistName(name,accent,false){name=it}}
                        item{
                            val enabled=name.isNotBlank()&&!pending
                            Box(Modifier.fillMaxWidth().heightIn(min=44.dp).rhythmTap(enabled=enabled,scale=1f,label=tr("Create")){
                                perform{selected=add(name.trim());name=""}
                            }.background(gameLegacySettingsSurface,RoundedCornerShape(12.dp)).padding(horizontal=16.dp),contentAlignment=Alignment.CenterStart){
                                PlaylistLabel(tr("Create"),17,if(enabled)accent else gameSettingsQuiet)
                            }
                        }
                        if(error)item{PlaylistError()}
                        item{PlaylistSection("Playlists",false)}
                        items(lists,key={it.id}){list->
                            Row(Modifier.fillMaxWidth().background(gameLegacySettingsSurface,RoundedCornerShape(12.dp)),
                                verticalAlignment=Alignment.CenterVertically){
                                Row(Modifier.weight(1f).heightIn(min=44.dp).semantics{this.selected=selected==list.id}
                                    .rhythmTap(enabled=!pending,label=list.name,scale=1f){selected=list.id}.padding(horizontal=16.dp),
                                    horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
                                    PlaylistLabel(list.name,17,lines=2,modifier=Modifier.weight(1f))
                                    PlaylistLabel(list.trackIds.size.toString(),12,gameSettingsQuiet)
                                    if(selected==list.id)SettingsGlyph(GameSettingsGlyph.Check,accent,16.dp)
                                }
                                Box(Modifier.size(44.dp).rhythmTap(label=tr("Delete")+" "+list.name){deleting=list.id},contentAlignment=Alignment.Center){
                                    SettingsGlyph(GameSettingsGlyph.Trash,danger,17.dp)
                                }
                            }
                        }
                        if(detail!=null){
                            item{PlaylistLabel(detail.name+tr(" · tap to add or remove"),13,gameSettingsQuiet,modifier=Modifier.padding(top=10.dp))}
                            playlistTracks(tracks,membership,accent,false,pending){track,include->perform{setTrack(detail.id,track.id,include)}}
                        }
                    }
                }
            }
        }
        lists.firstOrNull{it.id==deleting}?.let{list->
            PlaylistDeleteConfirmation(list.name,cancel={deleting=null}){
                deleting=null
                perform{delete(list.id);if(selected==list.id)selected=null}
            }
        }
    }
}

@Composable private fun AnimatedPlaylistDetail(
    detail:LibraryPlaylist?,accent:Color,reduced:Boolean,content:@Composable (LibraryPlaylist)->Unit
){
    val travel=remember{Animatable(if(detail==null)0f else 1f)}
    var drawn by remember{mutableStateOf(detail)}
    SideEffect{if(detail!=null && drawn!=detail)drawn=detail}
    LaunchedEffect(detail?.id,reduced){
        val to=if(detail!=null)1f else 0f
        if(reduced)travel.snapTo(to) else travel.animateTo(to,tween(580,easing=LinearEasing))
        if(to==0f)drawn=null
    }
    val shown=detail?:drawn?:return
    val shades=remember(accent){listOf(.70f,.48f,.24f).map{RhythmSpectrum.mix(accent,RhythmSpectrum.Base,it)}}
    val stableVisible=detail!=null&&travel.value>=.999f
    Box(Modifier.fillMaxSize().then(if(stableVisible)Modifier else Modifier.clearAndSetSemantics{})
        .drawWithContent{
            val p=travel.value
            val w=size.width
            val edge=min(w*.06f,24.dp.toPx())
            val layers=if(p>=.999f)0 else 3
            repeat(layers){i->
                val offset=-(w+edge)*(1-RhythmSettingsPolicy.playlistLayer(p,i))
                if(offset>-(w+edge)){
                    val shape=playlistSweepPath(w+edge,size.height,edge)
                    translate(left=offset){drawPath(shape,shades[i])}
                }
            }
            val drift=1-RhythmSettingsPolicy.playlistLayer(p,3)
            val liveShape=playlistSweepPath(w,size.height,edge*drift)
            translate(left=-(w+edge)*drift){clipPath(liveShape){this@drawWithContent.drawContent()}}
        }.background(RhythmSpectrum.Base)){
        key(shown.id){content(shown)}
        if(!stableVisible)Box(Modifier.matchParentSize().pointerInput(Unit){
            awaitPointerEventScope{while(true)awaitPointerEvent().changes.forEach{it.consume()}}
        })
    }
}

private fun playlistSweepPath(w:Float,h:Float,edge:Float)=Path().apply{
    moveTo(0f,0f);lineTo(w,0f);lineTo(w-edge,h);lineTo(0f,h);close()
}
@Composable private fun PlaylistHeader(title:String,accent:Color,back:()->Unit){
    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        Box(Modifier.size(44.dp).rhythmTap(label=tr("Back"),onClick=back).background(RhythmSpectrum.Surface),contentAlignment=Alignment.Center){
            SettingsGlyph(GameSettingsGlyph.Back,accent,20.dp)
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)){
            PlaylistLabel("MAGIC TILES / SPECTRUM",11,gameSettingsQuiet,FontWeight.Bold,tracking=1.sp)
            PlaylistLabel(tr(title),28,weight=FontWeight.Black,italic=true,lines=2,modifier=Modifier.semantics{heading()})
        }
    }
}
@Composable private fun PlaylistBanner(palette:GamePalette,content:@Composable RowScope.()->Unit){
    Box(Modifier.fillMaxWidth().clipToBounds()){
        Canvas(Modifier.matchParentSize()){
            drawRect(Brush.horizontalGradient(listOf(RhythmSpectrum.Base,RhythmSpectrum.mix(palette.deep,Color.Black,.48f))))
            val stroke=1.5.dp.toPx()
            repeat(6){i->
                val x=size.width-.75.dp.toPx()-i*size.width*.11f
                drawLine(palette.accent.copy(alpha=.13f),Offset(x,0f),Offset(x-size.height*.62f,size.height),stroke,StrokeCap.Round)
            }
        }
        Row(Modifier.fillMaxWidth().padding(16.dp),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(12.dp),content=content)
    }
}
@Composable private fun PlaylistSection(title:String,spectrum:Boolean){
    PlaylistLabel(tr(title),if(spectrum)17 else 13,if(spectrum)Color.White else gameSettingsQuiet,FontWeight.Black,italic=spectrum,
        modifier=Modifier.padding(top=10.dp).semantics{heading()})
}
@Composable private fun PlaylistName(name:String,accent:Color,spectrum:Boolean,change:(String)->Unit){
    val title=tr("Playlist name")
    BasicTextField(name,{change(it.take(240))},Modifier.fillMaxWidth().testTag("game.playlists.name").semantics{contentDescription=title},
        singleLine=true,textStyle=playlistText.copy(color=Color.White,fontSize=17.sp),cursorBrush=SolidColor(accent),
        decorationBox={field->
            Box(Modifier.fillMaxWidth().heightIn(min=48.dp)
                .background(if(spectrum)RhythmSpectrum.Surface else gameLegacySettingsSurface,
                    if(spectrum)RectangleShape else RoundedCornerShape(12.dp)).padding(12.dp),contentAlignment=Alignment.CenterStart){
                if(name.isEmpty())PlaylistLabel(title,17,gameSettingsQuiet)
                field()
            }
        })
}
@Composable private fun PlaylistAction(title:String,accent:Color,enabled:Boolean=true,act:()->Unit){
    Row(Modifier.fillMaxWidth().heightIn(min=52.dp).rhythmTap(enabled=enabled,label=tr(title),onClick=act)
        .graphicsLayer{alpha=if(enabled)1f else .40f}.background(accent,RhythmSlant(0f,.29f)).padding(start=15.dp,end=21.dp),
        horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
        val ink=RhythmSpectrum.ink(accent)
        PlaylistLabel(tr(title),21,ink,FontWeight.Black,italic=true,modifier=Modifier.weight(1f))
        SettingsGlyph(GameSettingsGlyph.Arrow,ink,21.dp)
    }
}
private fun LazyListScope.playlistTracks(
    tracks:List<Track>,membership:Set<String>,accent:Color,spectrum:Boolean,pending:Boolean,toggle:(Track,Boolean)->Unit
){
    items(tracks,key={"track:"+it.id}){track->
        val included=track.id in membership
        Row(Modifier.fillMaxWidth().heightIn(min=if(spectrum)58.dp else 44.dp)
            .semantics{selected=included}.rhythmTap(enabled=!pending,label=track.title,scale=if(spectrum).965f else 1f){toggle(track,!included)}
            .then(if(!spectrum)Modifier.background(gameLegacySettingsSurface,RoundedCornerShape(12.dp)).padding(horizontal=16.dp) else Modifier)
            .padding(vertical=5.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
            if(spectrum)PlaylistCover(track,48.dp,accent)
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)){
                PlaylistLabel(track.title,15,weight=FontWeight.Bold,lines=1)
                PlaylistLabel(track.artist,12,gameSettingsQuiet,lines=1)
            }
            val shape=if(spectrum)RhythmSlant(0f,.13f) else CircleShape
            Box(Modifier.size(if(spectrum)30.dp else 24.dp)
                .background(if(included)accent else if(spectrum)RhythmSpectrum.Surface else Color.Transparent,shape)
                .then(if(!spectrum&&!included)Modifier.border(1.dp,accent,shape)else Modifier),contentAlignment=Alignment.Center){
                if(spectrum||included)SettingsGlyph(if(included)GameSettingsGlyph.Check else GameSettingsGlyph.Plus,
                    if(included)RhythmSpectrum.ink(accent) else accent,14.dp)
            }
        }
        if(spectrum)Box(Modifier.fillMaxWidth().height(Dp.Hairline).background(Color.White.copy(alpha=.22f)))
    }
}
@Composable private fun PlaylistDeleteConfirmation(name:String,cancel:()->Unit,confirm:()->Unit){
    Dialog(onDismissRequest=cancel){
        Column(Modifier.fillMaxWidth().widthIn(max=300.dp).clip(RoundedCornerShape(14.dp)).background(Color(0xff2c2c2e)),
            horizontalAlignment=Alignment.CenterHorizontally){
            Column(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=18.dp),horizontalAlignment=Alignment.CenterHorizontally,
                verticalArrangement=Arrangement.spacedBy(4.dp)){
                PlaylistLabel(tr("Delete playlist?"),17,weight=FontWeight.SemiBold,center=true)
                PlaylistLabel(tr("%@ will be removed. Songs stay in your library.").replace("%@",name),13,center=true)
            }
            Box(Modifier.fillMaxWidth().height(Dp.Hairline).background(Color.White.copy(alpha=.20f)))
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                Box(Modifier.weight(1f).heightIn(min=44.dp).rhythmTap(label=tr("Cancel"),scale=1f,onClick=cancel),
                    contentAlignment=Alignment.Center){PlaylistLabel(tr("Cancel"),17,Color(0xff74b5ff),FontWeight.SemiBold)}
                Box(Modifier.width(Dp.Hairline).height(44.dp).background(Color.White.copy(alpha=.20f)))
                Box(Modifier.weight(1f).heightIn(min=44.dp).rhythmTap(label=tr("Delete"),scale=1f,onClick=confirm),
                    contentAlignment=Alignment.Center){PlaylistLabel(tr("Delete"),17,danger)}
            }
        }
    }
}
@Composable private fun PlaylistError(){
    val title=if(LocalConfiguration.current.locales[0].language=="ru")"Не удалось сохранить плейлист." else "Couldn't save the playlist."
    PlaylistLabel(title,13,danger,modifier=Modifier.semantics{liveRegion=LiveRegionMode.Polite})
}
@Composable private fun PlaylistLabel(
    title:String,size:Int,color:Color=Color.White,weight:FontWeight=FontWeight.Normal,italic:Boolean=false,lines:Int=Int.MAX_VALUE,
    modifier:Modifier=Modifier,center:Boolean=false,tracking:TextUnit=TextUnit.Unspecified
){
    Text(title,modifier,color=color,fontSize=size.sp,fontWeight=weight,fontStyle=if(italic)FontStyle.Italic else FontStyle.Normal,
        maxLines=lines,overflow=TextOverflow.Ellipsis,style=playlistText,letterSpacing=tracking,
        textAlign=if(center)androidx.compose.ui.text.style.TextAlign.Center else null)
}
@Composable private fun trackCount(count:Int):String=countLabel(count,"track","tracks","трек","трека","треков")
@Composable private fun playlistCount(count:Int):String=countLabel(count,"playlist","playlists","плейлист","плейлиста","плейлистов")
@Composable private fun countLabel(count:Int,en:String,ens:String,one:String,few:String,many:String):String{
    val word=if(LocalConfiguration.current.locales[0].language=="ru"){
        if(count%100 in 11..14)many else when(count%10){1->one;in 2..4->few;else->many}
    }else if(count==1)en else ens
    return "$count $word"
}

private fun localArtwork(track:Track?):Uri?=track?.artworkUri?.let(Uri::parse)?.takeIf{it.scheme=="file"||it.scheme=="content"}

@Composable private fun PlaylistCover(track:Track?,side:Dp,accent:Color){
    val context=LocalContext.current
    val pixels=with(androidx.compose.ui.platform.LocalDensity.current){side.roundToPx().coerceAtLeast(2)}
    val path=localArtwork(track)
    val cover by key(path,pixels){produceState<Bitmap?>(null,path,pixels){
        value=path?.let{loadPlaylistCover(context,it,pixels)}
    }}
    Box(Modifier.size(side).clipToBounds().background(RhythmSpectrum.Surface).clearAndSetSemantics{},contentAlignment=Alignment.Center){
        val image=cover
        if(image==null)SettingsGlyph(GameSettingsGlyph.Library,accent,minOf(side*.42f,36.dp))
        else androidx.compose.foundation.Image(remember(image){BitmapPainter(image.asImageBitmap())},null,
            modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
    }
}

private suspend fun loadPlaylistCover(context:android.content.Context,uri:Uri,size:Int):Bitmap?{
    val loader=Coil.imageLoader(context)
    val result=loader.execute(ImageRequest.Builder(context).data(uri).size(size).allowHardware(false).build()) as? SuccessResult
    val drawable=result?.drawable ?: return null
    if(drawable is BitmapDrawable)return drawable.bitmap
    return withContext(Dispatchers.IO){
        val art=Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888)
        val aspect=drawable.intrinsicWidth.coerceAtLeast(1).toFloat()/drawable.intrinsicHeight.coerceAtLeast(1)
        val w=if(aspect>=1) ceil(size*aspect).toInt().coerceAtMost(size*16) else size
        val h=if(aspect<=1) ceil(size/aspect).toInt().coerceAtMost(size*16) else size
        drawable.setBounds((size-w)/2,(size-h)/2,(size+w)/2,(size+h)/2)
        drawable.draw(AndroidCanvas(art))
        art
    }
}

private data class PlaylistMosaicKey(val entries:List<Pair<String,Uri?>>,val accent:Int,val deep:Int,val panel:Int)
private val playlistMosaics=object:LruCache<PlaylistMosaicKey,Bitmap>(16*1024*1024){
    override fun sizeOf(key:PlaylistMosaicKey,value:Bitmap)=value.allocationByteCount
}
private val playlistMosaicPool=Dispatchers.IO.limitedParallelism(2)
@Composable private fun PlaylistSleeve(list:LibraryPlaylist,tracks:List<Track>,side:Dp,palette:GamePalette){
    val accent=RhythmSpectrum.accent(palette.accent)
    if(list.isAlbum||tracks.size<=1){PlaylistCover(tracks.firstOrNull(),side,accent);return}
    if(tracks.size<=4){
        val cell=(side-1.dp)/2
        Column(verticalArrangement=Arrangement.spacedBy(1.dp),modifier=Modifier.size(side).clearAndSetSemantics{}){
            repeat(2){row->
                Row(horizontalArrangement=Arrangement.spacedBy(1.dp)){
                    repeat(2){col->
                        val i=row*2+col
                        when{
                            tracks.size==2&&i==0->PlaylistCover(tracks[0],cell,accent)
                            tracks.size==2&&i==3->PlaylistCover(tracks[1],cell,accent)
                            tracks.size!=2&&i<tracks.size->PlaylistCover(tracks[i],cell,accent)
                            else->Box(Modifier.size(cell).background(if(tracks.size==2&&i==2)palette.deep else palette.accent))
                        }
                    }
                }
            }
        }
        return
    }
    val context=LocalContext.current
    val reduced=rhythmReduced()
    val cacheKey=remember(tracks,palette){PlaylistMosaicKey(tracks.map{it.id to localArtwork(it)},palette.accent.toArgb(),palette.deep.toArgb(),palette.panel.toArgb())}
    val art by key(cacheKey){produceState(playlistMosaics.get(cacheKey),cacheKey){
        if(value==null)value=withContext(playlistMosaicPool){
            playlistMosaics.get(cacheKey)?:createPlaylistMosaic(context,cacheKey).also{playlistMosaics.put(cacheKey,it)}
        }
    }}
    val blend by animateFloatAsState(if(art==null)0f else 1f,if(reduced)snap() else tween(250,easing=LinearOutSlowInEasing),label="playlist sleeve")
    Box(Modifier.size(side).clipToBounds().background(RhythmSpectrum.Surface).clearAndSetSemantics{},contentAlignment=Alignment.Center){
        if(blend<1f)SettingsGlyph(GameSettingsGlyph.Library,accent,minOf(side*.42f,36.dp))
        art?.let{androidx.compose.foundation.Image(BitmapPainter(it.asImageBitmap()),null,Modifier.fillMaxSize().graphicsLayer{alpha=blend},contentScale=ContentScale.Crop)}
    }
}

private suspend fun createPlaylistMosaic(context:android.content.Context,key:PlaylistMosaicKey):Bitmap{
    val side=384
    val n=ceil(sqrt(key.entries.size.toDouble())).toInt().coerceAtLeast(1)
    val cell=side.toFloat()/n
    val sample=max(2,ceil(2*cell).toInt())
    val art=Bitmap.createBitmap(side,side,Bitmap.Config.ARGB_8888)
    val canvas=AndroidCanvas(art).also{it.drawColor(key.panel)}
    val paint=Paint(Paint.FILTER_BITMAP_FLAG)
    repeat(n*n){i->
        currentCoroutineContext().ensureActive()
        val x=(i%n)*cell
        val y=(i/n)*cell
        val rect=RectF(x,y,x+cell,y+cell)
        val uri=key.entries.getOrNull(i)?.second
        val image=uri?.let{loadPlaylistCover(context,it,sample)}
        if(image==null){
            paint.color=if(i%2==0)key.accent else key.deep
            canvas.drawRect(rect,paint)
        }else{
            val factor=cell/min(image.width,image.height)
            val w=image.width*factor
            val h=image.height*factor
            val dst=RectF(rect.centerX()-w/2,rect.centerY()-h/2,rect.centerX()+w/2,rect.centerY()+h/2)
            canvas.save();canvas.clipRect(rect);canvas.drawBitmap(image,null,dst,paint);canvas.restore()
        }
    }
    return art
}
