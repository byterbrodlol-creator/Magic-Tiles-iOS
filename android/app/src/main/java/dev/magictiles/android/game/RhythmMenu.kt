package dev.magictiles.android.game

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.*
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.*

@Composable internal fun SpectrumRhythmMenu(
    tracks:List<Track>, song:GameSelection?, loading:Track?, progress:Float, difficulty:Difficulty,
    palette:GamePalette, status:String?, onMusic:(()->Unit)?, onImport:()->Unit, onChoose:(Track)->Unit,
    onDifficulty:(Difficulty)->Unit,onPlay:()->Unit,onCancel:()->Unit,onMultiplayer:()->Unit,
    onAnalysis:()->Unit,onStudio:()->Unit,onResults:(String)->Unit,onCover:(Boolean)->Unit
) {
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val store=remember(ctx){LibraryStore.get(ctx)}
    val fav by remember(store){store.observeFavorites()}.collectAsState(emptySet())
    val playlists by remember(store){store.observePlaylists()}.collectAsState(emptyList())
    val origins by remember(store){store.observeOrigins()}.collectAsState(emptyMap())
    val account=remember(ctx){AccountClient.get(ctx)};val profile by account.profile.collectAsState()
    val owner=profile?.optString("id")?.takeIf{it.isNotBlank()}
    val history by remember(ctx,owner){GameProgress.get(ctx).history(owner)}.collectAsState(emptyList())
    val attempts=remember(history){history.filterNot{it.custom}.groupBy{it.fingerprint}}
    val accent=RhythmSpectrum.accent(palette.accent)
    val shown=loading?:song?.track
    val number=tracks.indexOfFirst{it.id==shown?.id}.let{if(it<0)"—" else "%02d".format(Locale.ROOT,it+1)}
    val reduced=rhythmReduced()
    val notes=rhythmChartPreview(song,difficulty)
    val best=attempts[shown?.id].orEmpty()
    var query by rememberSaveable{mutableStateOf("")};var filter by rememberSaveable{mutableStateOf("All")}
    var source by rememberSaveable{mutableStateOf("")};var sort by rememberSaveable{mutableStateOf("Recent")}
    var sortOpen by remember{mutableStateOf(false)};var sourceOpen by remember{mutableStateOf(false)}
    val visible=remember(tracks,query,filter,source,sort,attempts,fav,playlists,origins,song){
        val q=query.trim()
        val found=tracks.filter{t->
            (q.isEmpty()||listOf(t.title,t.artist,t.album).any{it.contains(q,ignoreCase=true)}) &&
            (source.isEmpty()||(origins[t.id]?.origin?:"Local")==source) && when(filter){
                "Completed"->attempts[t.id].orEmpty().any{it.completed};"New"->attempts[t.id].orEmpty().none{it.completed}
                "Favorites"->t.id in fav;"All"->true;else->playlists.firstOrNull{"playlist:${it.id}"==filter}?.trackIds?.contains(t.id)==true
            }
        }
        when(sort){"Title"->found.sortedBy{it.title.lowercase()};"Artist"->found.sortedBy{it.artist.lowercase()}
            "Best"->found.sortedByDescending{t->attempts[t.id]?.maxOfOrNull{it.score}?:0}
            "BPM"->found.sortedByDescending{t->if(t.id==song?.track?.id)song.analysis.bpm?:0.0 else 0.0}
            "Duration"->found.sortedByDescending{it.durationMs};else->found}
    }
    var showArt by remember{mutableStateOf(false)}
    val flight=remember{Animatable(0f)}
    var origin by remember{mutableStateOf(Rect.Zero)}
    var container by remember{mutableStateOf(Rect.Zero)}
    var full by remember{mutableStateOf(false)}
    fun toggleArt(next:Boolean){
        if(next && (shown==null||origin.isEmpty))return
        full=next
        if(next){showArt=true;onCover(true)}
    }
    LaunchedEffect(full,showArt,reduced){
        if(!showArt)return@LaunchedEffect
        if(reduced)flight.snapTo(if(full)1f else 0f)
        else flight.animateTo(if(full)1f else 0f,tween(if(full)380 else 180,easing=if(full)LinearEasing else FastOutSlowInEasing))
        if(!full){showArt=false;onCover(false)}
    }
    val closeCover by rememberUpdatedState(onCover)
    DisposableEffect(Unit){onDispose{closeCover(false)}}
    BackHandler(showArt){toggleArt(false)}
    Box(Modifier.fillMaxSize().background(RhythmSpectrum.Base).onGloballyPositioned{container=it.boundsInRoot()}){
        LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(start=16.dp,end=16.dp,top=16.dp,bottom=28.dp)){
            item("spectrum-header"){
                if(onMusic!=null)TextButton(onMusic){Icon(Icons.Default.MusicNote,"Open music");Text(tr("Music"),color=Color.White)}
                RhythmHeading("RHYTHM","MAGIC TILES / SPECTRUM"){
                    Box(Modifier.size(44.dp).rhythmTap(loading==null,tr("Import music"),onClick=onImport),contentAlignment=Alignment.Center){
                        Icon(Icons.Default.Add,null,Modifier.size(24.dp),tint=Color.White)
                    }
                }
                Spacer(Modifier.height(12.dp))
                RhythmHero(shown,number,palette,accent,showArt,{origin=it},{toggleArt(true)})
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Plate,RhythmSlant(.04f,.04f)).padding(9.dp),horizontalArrangement=Arrangement.spacedBy(5.dp)){
                    RhythmMetric("BPM",if(loading!=null)"—" else song?.analysis?.bpm?.roundToInt()?.toString()?:"—",Modifier.weight(1f))
                    RhythmMetric("BEST",if(loading!=null)"—" else (best.filter{it.difficulty.equals(difficulty.title,true)}.maxOfOrNull{it.score}?:0).toString(),Modifier.weight(1f))
                    RhythmMetric("TILES",if(loading!=null)"—" else notes.size.toString(),Modifier.weight(1f))
                }
                Column(Modifier.padding(top=10.dp,bottom=12.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
                    if(shown!=null)RhythmMedals(best)
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                        Text(tr("DIFFICULTY"),fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.2.sp,color=RhythmSpectrum.Quiet)
                        Text(tr("%lld%% speed").replace("%lld",(difficulty.speed/.55*100).roundToInt().toString()).replace("%%","%"),fontSize=11.sp,color=RhythmSpectrum.Quiet)
                    }
                    RhythmSegments(Difficulty.entries.map{it.title},difficulty.ordinal,accent,enabled=loading==null){onDifficulty(Difficulty.entries[it])}
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                        if(loading==null)RhythmSweep(accent,"PLAY",notes.isNotEmpty(),song?.track?.id,onPlay,Modifier.weight(1f))
                        else RhythmAnalyzing(progress,accent,Modifier.weight(1f))
                        Box(Modifier.size(52.dp).border(1.dp,Color.White.copy(alpha=.25f)).rhythmTap(true,tr(if(loading==null)"Multiplayer" else "Cancel analysis"),onClick=if(loading==null)onMultiplayer else onCancel),contentAlignment=Alignment.Center){
                            Icon(if(loading==null)Icons.Default.Group else Icons.Default.Close,null,Modifier.size(24.dp),tint=Color.White)
                        }
                    }
                    val available=loading==null&&song!=null
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                        RhythmAction("Analysis",Icons.Default.GraphicEq,available,onAnalysis,Modifier.weight(1f))
                        RhythmAction("Studio",Icons.Default.Edit,available,onStudio,Modifier.weight(1f))
                        RhythmAction("Results",Icons.Default.BarChart,available,{song?.let{onResults(it.track.id)}},Modifier.weight(1f))
                    }
                    if(loading==null && (status!=null||shown==null))Text(tr(status?:"MP3, WAV, M4A"),fontSize=12.sp,color=RhythmSpectrum.Quiet)
                }
            }
            item("tracklist-tools"){
                Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        Text(tr("TRACKLIST"),Modifier.weight(1f),fontSize=22.sp,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,color=Color.White)
                        val sources=remember(origins){(listOf("Local")+origins.values.map{it.origin}).distinct()}
                        Box{
                            Box(Modifier.size(44.dp).rhythmTap(label=tr("Filter") ){sourceOpen=true},contentAlignment=Alignment.Center){Icon(Icons.Default.FilterList,null,tint=accent)}
                            DropdownMenu(sourceOpen,{sourceOpen=false}){(listOf("")+sources).forEach{item->DropdownMenuItem(text={Text(tr(item.ifBlank{"All sources"}))},onClick={source=item;sourceOpen=false})}}
                        }
                        Box{
                            Row(Modifier.height(44.dp).rhythmTap(label=tr("Sort")){sortOpen=true},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                                Icon(Icons.Default.SwapVert,null,Modifier.size(16.dp),tint=accent);Text(tr(sort),fontSize=12.sp,fontWeight=FontWeight.Bold,color=accent)
                            }
                            DropdownMenu(sortOpen,{sortOpen=false}){listOf("Recent","Title","Artist","Best","BPM","Duration").forEach{item->DropdownMenuItem(text={Text(tr(item))},onClick={sort=item;sortOpen=false})}}
                        }
                    }
                    val hint=tr("Search songs, artists, albums")
                    Row(Modifier.fillMaxWidth().height(44.dp).background(RhythmSpectrum.Surface).padding(start=12.dp),verticalAlignment=Alignment.CenterVertically){
                        Icon(Icons.Default.Search,null,Modifier.size(19.dp),tint=RhythmSpectrum.Quiet);Spacer(Modifier.width(8.dp))
                        BasicTextField(query,{query=it},Modifier.weight(1f),singleLine=true,textStyle=TextStyle(color=Color.White,fontSize=14.sp),cursorBrush=SolidColor(accent),
                            decorationBox={field->Box{if(query.isEmpty())Text(hint,color=RhythmSpectrum.Quiet,fontSize=14.sp);field()}})
                        if(query.isNotEmpty())Box(Modifier.size(44.dp).rhythmTap(label=tr("Clear")){query=""},contentAlignment=Alignment.Center){Icon(Icons.Default.Close,null,Modifier.size(17.dp),tint=RhythmSpectrum.Quiet)}
                    }
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal=2.dp),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                        (listOf("All","Completed","New","Favorites").map{it to tr(it)}+playlists.filterNot{it.isAlbum}.map{"playlist:${it.id}" to it.name}).forEach{(key,title)->
                            val active=key==filter
                            Box(Modifier.height(44.dp).rhythmTap{filter=key}.padding(horizontal=3.dp,vertical=5.dp)
                                .background(if(active)accent else Color.Transparent,RhythmSlant(.15f,.15f)).padding(horizontal=9.dp),contentAlignment=Alignment.Center){
                                Text(title,color=if(active)RhythmSpectrum.ink(accent) else RhythmSpectrum.Quiet,fontSize=12.sp,fontWeight=FontWeight.Bold,maxLines=1)
                            }
                        }
                    }
                    Text(tr(if(visible.size==1)"%lld track" else "%lld tracks").replace("%lld",visible.size.toString()),fontSize=11.sp,color=RhythmSpectrum.Quiet)
                    if(visible.isEmpty())Text(tr("No matching tracks. Import music to get started."),fontSize=14.sp,color=RhythmSpectrum.Quiet)
                    Spacer(Modifier.height(8.dp))
                }
            }
            itemsIndexed(visible,key={_,t->t.id}){index,t->
                RhythmTrack(t,index+1,t.id==shown?.id,t.id in fav,loading==null,accent,attempts[t.id].orEmpty(),
                    {onChoose(t)},{scope.launch{store.toggleFavorite(t.id)}},{onResults(t.id)})
            }
            item("local-data") {Text(tr("Audio and records are saved on this device."),Modifier.padding(top=12.dp),fontSize=11.sp,color=RhythmSpectrum.Quiet)}
        }
        if(showArt && shown!=null){
            val p=flight.value;val density=LocalDensity.current
            val edge=min(container.width-with(density){32.dp.toPx()},with(density){350.dp.toPx()}).coerceAtLeast(1f)
            val target=Offset((container.width-edge)/2,(container.height-edge)/2)
            val start=origin.topLeft-container.topLeft
            val x=(start.x+(target.x-start.x)*p).roundToInt();val y=(start.y+(target.y-start.y)*p).roundToInt()
            val w=with(density){(origin.width+(edge-origin.width)*p).toDp()}
            Box(Modifier.matchParentSize().background(palette.screen.copy(alpha=p*.96f)).rhythmTap(label=tr("Close artwork"),scale=1f){toggleArt(false)})
            Box(Modifier.offset{IntOffset(x,y)}.size(w)) {RhythmArt(shown,accent,Modifier.fillMaxSize(),pulse=false)}
            Box(Modifier.align(Alignment.TopEnd).padding(16.dp).size(44.dp).graphicsLayer{alpha=p}.rhythmTap(label=tr("Close")){toggleArt(false)},contentAlignment=Alignment.Center){Icon(Icons.Default.Close,null,tint=Color.White)}
        }
    }
}

@Composable private fun RhythmHero(t:Track?,number:String,palette:GamePalette,accent:Color,hideArt:Boolean,onBounds:(Rect)->Unit,onOpen:()->Unit){
    val reduced=rhythmReduced();val stripe=remember{Animatable(RhythmSpectrum.stripeTotalMs.toFloat())}
    LaunchedEffect(t?.id,reduced){if(reduced)stripe.snapTo(RhythmSpectrum.stripeTotalMs.toFloat())else{
        stripe.snapTo(0f);stripe.animateTo(RhythmSpectrum.stripeTotalMs.toFloat(),tween(RhythmSpectrum.stripeTotalMs,easing=LinearEasing))}}
    val dark=RhythmSpectrum.mix(palette.deep,Color.Black,.48f)
    Box(Modifier.fillMaxWidth().height(RhythmSpectrum.heroHeight.dp).clip(RectangleShape)
        .background(Brush.linearGradient(listOf(RhythmSpectrum.Base,dark))).border(1.dp,Color.White.copy(alpha=.13f))){
        Canvas(Modifier.matchParentSize()){
            repeat(6){i->val p=RhythmSpectrum.Motion.transform(RhythmSpectrum.layer(stripe.value,i,RhythmSpectrum.stripeMs,RhythmSpectrum.stripeDelayMs))
                val x=size.width*(.75f-i*.11f);val base=Offset(x+size.height*.62f,size.height)
                drawLine(accent.copy(alpha=.13f*p),base,base+(Offset(x,0f)-base)*p,1.5.dp.toPx())}
        }
        Text(number,Modifier.align(Alignment.BottomEnd).offset(x=4.dp,y=26.dp),fontSize=120.sp,lineHeight=120.sp,color=Color.White.copy(alpha=.06f),fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,maxLines=1)
        Row(Modifier.fillMaxSize().padding(14.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(8.dp)){
                Text(tr("TRACK / ")+number,color=accent,fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.3.sp)
                Text((t?.title?:tr("Choose your song")).uppercase(),color=Color.White,fontSize=26.sp,lineHeight=27.sp,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,maxLines=3,overflow=TextOverflow.Ellipsis)
                Text(t?.let{it.artist+" · "+rhythmTime(it.durationMs)}?:tr("Import or select a song"),color=RhythmSpectrum.Quiet,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
            Box(Modifier.size(RhythmSpectrum.coverSize.dp).onGloballyPositioned{onBounds(it.boundsInRoot())}.graphicsLayer{alpha=if(hideArt)0f else 1f}.rhythmTap(t!=null&&!hideArt,tr("Expand artwork"),onClick=onOpen)){
                RhythmArt(t,accent,Modifier.fillMaxSize())
                if(t!=null)Icon(Icons.Default.OpenInFull,null,Modifier.align(Alignment.BottomEnd).padding(5.dp).background(Color.Black.copy(alpha=.7f)).padding(6.dp).size(13.dp),tint=Color.White)
            }
        }
    }
}
@Composable private fun RhythmArt(t:Track?,accent:Color,modifier:Modifier,pulse:Boolean=true){
    val reduce=rhythmReduced();val zoom=remember{Animatable(1f)}
    LaunchedEffect(t?.id,pulse,reduce){if(pulse&&!reduce&&t!=null){zoom.snapTo(1f);zoom.animateTo(1.065f,tween(80));zoom.animateTo(1f,spring(.63f,RhythmSpectrum.stiffness(.20)))}else zoom.snapTo(1f)}
    Box(modifier.graphicsLayer{scaleX=zoom.value;scaleY=zoom.value}.border(2.dp,accent).padding(3.dp).background(RhythmSpectrum.mix(accent,Color.Black,.88f)),contentAlignment=Alignment.Center){
        Icon(Icons.Default.MusicNote,null,Modifier.size(24.dp),tint=accent)
        if(t?.artworkUri!=null)AsyncImage(t.artworkUri,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
    }
}
@Composable internal fun RhythmMetric(title:String,value:String,modifier:Modifier=Modifier){
    Row(modifier,verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(7.dp)){
        Box(Modifier.width(2.dp).height(35.dp).background(Color.Black.copy(alpha=.85f)))
        Column(verticalArrangement=Arrangement.spacedBy(3.dp)){
            Text(tr(title),color=Color.Black,fontSize=11.sp,letterSpacing=.5.sp,fontWeight=FontWeight.Bold,maxLines=1)
            Text(value,color=Color.Black,fontSize=24.sp,lineHeight=25.sp,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,maxLines=1)
        }
    }
}
@Composable private fun RhythmMedals(rows:List<AttemptRow>){
    val stars=rows.maxOfOrNull{it.stars}?:0;val crowns=rows.maxOfOrNull{it.crowns}?:0
    Row(Modifier.fillMaxWidth().heightIn(min=24.dp),verticalAlignment=Alignment.CenterVertically){
        Text(tr("BEST MEDALS"),Modifier.weight(1f),color=RhythmSpectrum.Quiet,fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.2.sp)
        Text("★".repeat(stars.coerceIn(0,3))+"☆".repeat((3-stars).coerceIn(0,3))+"   "+"♛".repeat(crowns.coerceIn(0,3))+"♕".repeat((3-crowns).coerceIn(0,3)),color=Color(0xFFF9C75E),fontSize=20.sp)
    }
}
@Composable private fun RhythmAnalyzing(progress:Float,accent:Color,modifier:Modifier){
    val bar by animateFloatAsState(progress.coerceIn(0f,1f),tween(160),label="Chart analysis")
    val shape=RhythmSlant(0f,.29f)
    Box(modifier.height(52.dp).clip(shape).background(RhythmSpectrum.Surface)){
        Box(Modifier.fillMaxHeight().fillMaxWidth(bar).background(accent.copy(alpha=.35f)))
        Row(Modifier.fillMaxSize().padding(start=15.dp,end=21.dp),verticalAlignment=Alignment.CenterVertically){
            Text(tr("Analyzing"),Modifier.weight(1f),fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,fontSize=21.sp,color=Color.White,maxLines=1,overflow=TextOverflow.Ellipsis)
            Text("${(progress.coerceIn(0f,1f)*100).roundToInt()}%",color=Color.White,fontSize=12.sp)
        }
    }
}
@Composable private fun RhythmAction(label:String,image:androidx.compose.ui.graphics.vector.ImageVector,enabled:Boolean,onClick:()->Unit,modifier:Modifier){
    Row(modifier.height(44.dp).rhythmTap(enabled,tr(label),onClick=onClick),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.Center){
        val ink=Color.White.copy(alpha=if(enabled).7f else .28f)
        Icon(image,null,Modifier.size(18.dp),tint=ink);Spacer(Modifier.width(5.dp))
        Text(tr(label),color=ink,fontSize=12.sp,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
    }
}
@Composable private fun RhythmTrack(t:Track,index:Int,selected:Boolean,favorite:Boolean,enabled:Boolean,accent:Color,history:List<AttemptRow>,choose:()->Unit,favor:()->Unit,stats:()->Unit){
    Row(Modifier.fillMaxWidth().padding(bottom=6.dp).heightIn(min=66.dp).background(if(selected)RhythmSpectrum.mix(RhythmSpectrum.Surface,accent,.12f) else RhythmSpectrum.Surface)
        .then(if(selected)Modifier.border(1.dp,accent.copy(alpha=.55f)) else Modifier),verticalAlignment=Alignment.CenterVertically){
        Row(Modifier.weight(1f).heightIn(min=66.dp).rhythmTap(enabled,tr("Select track")+": "+t.title,onClick=choose).padding(horizontal=10.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(9.dp)){
            Text("%02d".format(Locale.ROOT,index),color=accent,fontWeight=FontWeight.Bold,fontSize=11.sp,maxLines=1)
            RhythmArt(t,accent,Modifier.size(42.dp),pulse=false)
            Column(Modifier.weight(1f)){
                Text(t.title,color=Color.White,fontWeight=FontWeight.Bold,fontSize=14.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(t.artist+" · "+rhythmTime(t.durationMs),color=RhythmSpectrum.Quiet,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
        }
        if(history.isNotEmpty()) Box(Modifier.size(44.dp).rhythmTap(label=tr("Results"),onClick=stats),contentAlignment=Alignment.Center){Icon(Icons.Default.BarChart,null,Modifier.size(18.dp),tint=accent)}
        Box(Modifier.size(44.dp).rhythmTap(label=tr(if(favorite)"Remove from favorites" else "Add to favorites"),onClick=favor),contentAlignment=Alignment.Center){Icon(if(favorite)Icons.Default.Star else Icons.Default.StarBorder,null,Modifier.size(20.dp),tint=accent)}
    }
}
private fun rhythmTime(ms:Long):String {val sec=ms.coerceAtLeast(0)/1000;return "%d:%02d".format(Locale.ROOT,sec/60,sec%60)}

@Composable internal fun RhythmProfile(tracks:List<Track>,palette:GamePalette,spectrum:Boolean,onAccount:()->Unit,onResults:()->Unit){
    val ctx=LocalContext.current;val account=remember(ctx){AccountClient.get(ctx)};val profile by account.profile.collectAsState()
    val owner=profile?.optString("id")?.takeIf{it.isNotBlank()}
    val attempts by remember(ctx,owner){GameProgress.get(ctx).history(owner)}.collectAsState(emptyList())
    val accent=RhythmSpectrum.accent(palette.accent)
    LazyColumn(Modifier.fillMaxSize().background(if(spectrum)RhythmSpectrum.Base else palette.screen),contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
        item{RhythmHeading("PROFILE",if(spectrum)"MAGIC TILES / SPECTRUM" else "MAGIC TILES")}
        item{
            val p=profile
            if(p==null)Row(Modifier.fillMaxWidth().heightIn(min=130.dp).rhythmTap(label=tr("Sign in or create account"),onClick=onAccount).background(RhythmSpectrum.Surface).padding(18.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                Icon(Icons.Default.AccountCircle,null,Modifier.size(30.dp),tint=Color.White)
                Text(tr("Sign in or create account"),Modifier.weight(1f),fontSize=17.sp,fontWeight=FontWeight.Bold,color=Color.White)
                Icon(Icons.Default.ArrowForward,null,Modifier.size(20.dp),tint=Color.White)
            }else Row(Modifier.fillMaxWidth().heightIn(min=200.dp).rhythmTap(label=tr("Preview public profile"),onClick=onAccount)
                .background(Brush.linearGradient(listOf(palette.deep,palette.screen))).border(1.dp,Color.White.copy(alpha=.20f)).padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(8.dp)){
                    Text(tr("PLAYER PROFILE"),fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.2.sp,color=Color.White)
                    Text(p.optString("nickname"),fontSize=28.sp,fontWeight=FontWeight.W800,color=Color.White,maxLines=2,overflow=TextOverflow.Ellipsis)
                    Text("@"+p.optString("username"),fontSize=12.sp,color=Color.White.copy(alpha=.8f))
                    Text(tr("View as others  ↗"),fontSize=12.sp,fontWeight=FontWeight.Bold,color=Color.White)
                }
                Box(Modifier.size(96.dp).border(2.dp,accent,androidx.compose.foundation.shape.CircleShape),contentAlignment=Alignment.Center){Avatar(p,88)}
            }
        }
        item{Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Plate).padding(9.dp),horizontalArrangement=Arrangement.spacedBy(5.dp)){
            RhythmMetric("TRACKS",tracks.size.toString(),Modifier.weight(1f));RhythmMetric("COMPLETED",attempts.filter{it.completed&&!it.custom}.distinctBy{it.fingerprint}.size.toString(),Modifier.weight(1f))
        }}
        item{RhythmProfileRow("Statistics",Icons.Default.BarChart,onResults)}
        item{RhythmProfileRow("View and edit profile",Icons.Default.AccountCircle,onAccount)}
    }
}
@Composable private fun RhythmProfileRow(label:String,icon:androidx.compose.ui.graphics.vector.ImageVector,onClick:()->Unit){
    Row(Modifier.fillMaxWidth().rhythmTap(label=tr(label),onClick=onClick).background(RhythmSpectrum.Surface).padding(14.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(7.dp)){
        Icon(icon,null,tint=Color.White);Text(tr(label),color=Color.White,fontWeight=FontWeight.Bold)
    }
}
@Composable internal fun RhythmAnalysisPage(song:GameSelection,difficulty:Difficulty,onBack:()->Unit){
    BackHandler(onBack=onBack)
    val notes=rhythmChartPreview(song,difficulty)
    LazyColumn(Modifier.fillMaxSize().background(RhythmSpectrum.Base),contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(14.dp)){
        item{RhythmHeading("ANALYSIS REPORT","MAGIC TILES / SPECTRUM"){
            Box(Modifier.size(44.dp).rhythmTap(label=tr("Close"),onClick=onBack),contentAlignment=Alignment.Center){Icon(Icons.Default.Close,null,tint=Color.White)}
        }}
        item{Text(song.track.title,color=Color.White,fontSize=24.sp,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic)}
        item{Text(tr(difficulty.title)+" · "+song.engine,color=RhythmSpectrum.Quiet,fontSize=12.sp)}
        item{Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Plate,RhythmSlant(.04f,.04f)).padding(9.dp)){
            RhythmMetric("BPM",song.analysis.bpm?.roundToInt()?.toString()?:"—",Modifier.weight(1f))
            RhythmMetric("TILES",notes.size.toString(),Modifier.weight(1f))
            RhythmMetric("Attacks",song.analysis.attacks.size.toString(),Modifier.weight(1f))
        }}
        if(notes.isNotEmpty())item{
            val bins=remember(notes,song.analysis.duration){IntArray(64).also{b->notes.forEach{n->b[(n.time/song.analysis.duration.coerceAtLeast(.01)*64).toInt().coerceIn(0,63)]++}}}
            Canvas(Modifier.fillMaxWidth().height(100.dp).background(RhythmSpectrum.Surface).padding(8.dp)){
                val width=size.width/bins.size;val max=bins.max().coerceAtLeast(1)
                bins.forEachIndexed{i,n->drawLine(RhythmSpectrum.Quiet,Offset(width*(i+.5f),size.height),Offset(width*(i+.5f),size.height*(1-n.toFloat()/max)),maxOf(1f,width*.55f))}
            }
        }
    }
}

@Composable private fun rhythmChartPreview(song:GameSelection?,difficulty:Difficulty):List<Tile>{
    // Reset when the selection changes. The worker's result belongs to this exact selection.
    var notes by remember(song,difficulty){mutableStateOf<List<Tile>>(emptyList())}
    LaunchedEffect(song,difficulty){
        if(song!=null)notes=kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default){
            song.custom?:song.phonon?.chart(difficulty)?:AdaptiveChart.generate(song.analysis.attacks,song.analysis.duration,difficulty)
        }
    }
    return notes
}
