package dev.magictiles.android.library

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.LinearEasing
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import dev.magictiles.android.model.*
import dev.magictiles.android.player.observeAppleDockScroll
import dev.magictiles.android.player.rememberLocalAnalysisAvailable
import dev.magictiles.android.settings.HistoryStore
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable internal fun Art(track:Track?,modifier:Modifier=Modifier,shape:Shape=RoundedCornerShape(9.dp)) {
    val c=MaterialTheme.colorScheme
    Box(modifier.clip(shape).background(Brush.linearGradient(listOf(c.primary.copy(alpha=.34f),c.surfaceVariant))),contentAlignment=Alignment.Center){
        Icon(Icons.Filled.MusicNote,null,tint=c.onSurfaceVariant)
        track?.artworkUri?.let{AsyncImage(model=it,contentDescription=null,modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Crop)}
    }
}
@Composable internal fun LibRow(label:String,sub:String?=null,icon:ImageVector?=null,art:Track?=null,onClick:()->Unit,
                                  trailing:@Composable (()->Unit)?=null) {
    Row(Modifier.fillMaxWidth().clickable(onClick=onClick).heightIn(min=52.dp).padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        if(art!=null) Art(art,Modifier.size(48.dp),CircleShape) else if(icon!=null) Icon(icon,null,modifier=Modifier.size(27.dp),tint=MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f)){Text(label,maxLines=2,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.titleMedium)
            if(!sub.isNullOrEmpty())Text(sub,maxLines=1,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)}
        if(trailing!=null) trailing() else Icon(Icons.Filled.ChevronRight,null,tint=MaterialTheme.colorScheme.onSurfaceVariant)
    }
    HorizontalDivider(color=MaterialTheme.colorScheme.outlineVariant.copy(alpha=.45f))
}
private fun pageKey(page:String)=page.substringBefore(':')
private fun arg(page:String)=page.substringAfter(':',"")
private val categories=listOf("Playlists" to AppleLibrarySymbol.Playlists,"Artists" to AppleLibrarySymbol.Artists,
    "Albums" to AppleLibrarySymbol.Albums,"Songs" to AppleLibrarySymbol.Songs,"Favorites" to AppleLibrarySymbol.Favorites,
    "FLAC" to AppleLibrarySymbol.Flac,"Wave" to AppleLibrarySymbol.Wave,"Online" to AppleLibrarySymbol.Online)
@Composable fun LibraryScreen(
    onPlay:(List<Track>,Int)->Unit,
    onSources:()->Unit,
    onEnqueue:(Track,Boolean)->Unit,
    currentTrackId:String?,
    classicDockInset:Dp=0.dp,
    onSelectSpectrumTrack:((List<Track>,Int)->Unit)?=null
) {
    val context=LocalContext.current
    val store=remember(context){LibraryStore.get(context)}
    val scope=rememberCoroutineScope()
    val tracks by remember(store){store.observeTracks()}.collectAsState(initial=emptyList())
    val favorites by remember(store){store.observeFavorites()}.collectAsState(initial=emptySet())
    val lists by remember(store){store.observePlaylists()}.collectAsState(initial=emptyList())
    val folders by remember(store){store.observeFolders()}.collectAsState(initial=emptyList())
    val origins by remember(store){store.observeOrigins()}.collectAsState(initial=emptyMap())
    val dates by remember(store){store.observeAdded()}.collectAsState(initial=emptyMap())
    val l=libraryLabels()
    val spectrum=LocalAppearance.current==Appearance.Spectrum
    val selectSong=if(spectrum)onSelectSpectrumTrack else null
    val prefs=remember(context){context.getSharedPreferences("library-ui",0)}
    var stack by rememberSaveable { mutableStateOf(arrayListOf<String>()) }
    val destination=stack.lastOrNull()?:"Home"
    val wavePage=spectrum&&destination=="Wave"
    // The underlying Music list keeps its real selection, query and scroll during source travel.
    val page=if(wavePage)"Home" else destination
    val section=pageKey(page)
    val selectedList=arg(page).toLongOrNull()?.let{id->lists.firstOrNull{it.id==id}}
    val selectedFolder=arg(page).toLongOrNull()?.let{id->folders.firstOrNull{it.id==id}}
    var sort by remember { mutableStateOf(runCatching{TrackSort.valueOf(prefs.getString("sort","Queue")!!)}.getOrDefault(TrackSort.Queue)) }
    var reverse by remember{mutableStateOf(prefs.getBoolean("reverse",false))}
    var query by rememberSaveable{mutableStateOf("")}
    var filter by rememberSaveable{mutableStateOf("Songs")}
    var dialog by remember{mutableStateOf<Pair<String,String>?>(null)}
    var source by rememberSaveable{mutableStateOf("All sources")}
    val recentScope=source=="Cloud recently played"
    val history=remember(context){HistoryStore.get(context)}
    var recentFingerprints by remember(recentScope){mutableStateOf(emptyList<String>())}
    LaunchedEffect(history,recentScope){
        if(recentScope)history.recentRevision.collectLatest{recentFingerprints=history.recentLibraryFingerprints()}
    }
    var chooseSource by remember{mutableStateOf(false)}
    var sorting by remember{mutableStateOf(false)}
    var notice by rememberSaveable{mutableStateOf("")}
    var importing by remember {mutableStateOf("")}
    val stateHolder=rememberSaveableStateHolder()
    fun closePage(){
        if(stack.isNotEmpty()){
            val leavingSpectrumWave=spectrum&&stack.last()=="Wave"
            stateHolder.removeState(stack.last());stack=ArrayList(stack.dropLast(1))
            if(!leavingSpectrumWave)query=""
        }
    }
    fun open(value:String){
        if(value=="Online")onSources() else{
            if(!(spectrum&&value=="Wave"&&page=="Home"))query=""
            if(value.startsWith("List:"))source="All sources"
            stack=ArrayList(stack+value)
        }
    }
    BackHandler(stack.isNotEmpty()){closePage()}
    fun perform(block:suspend ()->Unit){scope.launch{try{block()}catch(e:CancellationException){throw e}catch(e:Exception){notice=e.localizedMessage?:l("Something went wrong")}}}
    val picker=rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()){ uris->
        if(uris.isNotEmpty())perform{
            var succeeded=0;val errors=mutableListOf<String>()
            try{uris.forEachIndexed{i,uri->
                importing="${l("Importing")} ${i+1}/${uris.size}"
                try{store.importFile(uri);succeeded++}catch(e:CancellationException){throw e}catch(e:Exception){errors+=e.localizedMessage?:l("Could not import audio")}
            }}finally{importing=""}
            notice=if(errors.isEmpty())"${l("Imported")}: $succeeded" else "${l("Imported")}: $succeeded / ${uris.size}. ${errors.first()}"
        }
    }
    val byId=remember(tracks){tracks.associateBy{it.id}}
    var albums by remember { mutableStateOf(emptyList<AlbumCard>()) }
    LaunchedEffect(tracks,lists,dates) {
        albums = withContext(Dispatchers.Default) { groupedAlbums(tracks,lists,dates) }
    }
    val artistGroups=remember(tracks){tracks.groupBy{it.artist}}
    val title=when(section){"Home"->l("Music library");"List"->selectedList?.name?:l("Playlists");"Folder"->selectedFolder?.name?:l("Playlists");"Album"->albums.firstOrNull{it.key==arg(page)}?.title?:l("Albums");"Artist"->arg(page);else->l(section)}
    val trackPage=section in listOf("Songs","Search","Favorites","FLAC","Album","Artist","List") || spectrum&&section=="Home"&&filter!="Playlists"
    val current=if(section=="Home")filter else section
    val base=remember(tracks,byId,page,filter,favorites,selectedList,source,origins,recentFingerprints){val rows=when(current){
        "Favorites"->tracks.filter{it.id in favorites};"FLAC"->tracks.filter{it.uri.substringBefore('?').endsWith(".flac",true)}
        "Album"->tracks.filter{albumKey(it)==arg(page)};"Artist"->artistGroups[arg(page)].orEmpty();"List"->selectedList?.trackIds?.mapNotNull{byId[it]}.orEmpty();else->tracks
    }
        if(recentScope)recentLibraryRows(rows,recentFingerprints) else if(source=="All sources")rows else rows.filter{t->(origins[t.id]?.origin ?: when{
            t.uri.startsWith("content:") -> "Cloud"
            t.uri.startsWith("https:") -> "Online"
            else -> "Local"
        })==source}
    }
    val grouped = (spectrum&&page=="Home"&&current=="Songs"&&query.isBlank()) ||
        (!spectrum&&section=="Songs"&&(sort==TrackSort.Added||recentScope))
    var projection by remember(page,current) { mutableStateOf(emptyList<Track>() to emptyList<LibrarySongItem>()) }
    // A new destination owns a new projection even if its tracks compare equal to the old list.
    LaunchedEffect(page,current,base,query,sort,reverse,dates,grouped,lists) {
        projection=withContext(Dispatchers.Default) {
            val ordered=projectTracks(base,query,sort,reverse,dates)
            ordered to groupedSongRows(ordered,if(grouped)lists else emptyList())
        }
    }
    val (visible,songRows)=projection
    // Stable media ids, not row indices: album headers/groups do not remove tracks from playback.
    val queueIndex=remember(visible){visible.mapIndexed{i,t->t.id to i}.toMap()}
    val orderScope=!recentScope&&(section=="Songs"||(page=="Home"&&current=="Songs"&&spectrum)||(section=="List"&&selectedList?.isAlbum==false))
    val reorderable=remember(sort,orderScope,songRows) {
        if(sort==TrackSort.Queue&&orderScope)songRows.filter{it.collection==null}.map{it.track.id} else emptyList()
    }
    val reorderSet=remember(reorderable){reorderable.toSet()}
    val reorderIndex=remember(reorderable){reorderable.withIndex().associate{it.value to it.index}}
    val orderList=selectedList?.id?.takeIf{section=="List"}
    fun move(id:String,target:String){perform{store.moveVisibleTrack(id,target,reorderSet,orderList)}}
    fun action(t:Track,key:String){
        when(key){
            "Favorite"->perform{store.toggleFavorite(t.id)}
            "Offline play next"->onEnqueue(t,true)
            "Offline add to queue"->onEnqueue(t,false)
            "Artist"->if(section!="Artist")open("Artist:"+t.artist)
            "Album"->open("Album:"+albumKey(t))
            "Remove from playlist"->selectedList?.let{list->perform{store.removeFromPlaylist(list.id,t.id)}}
            "Move up","Move down"->reorderIndex[t.id]?.let{
                reorderable.getOrNull(it+if(key=="Move up")-1 else 1)?.let{target->move(t.id,target)}
            }
            else->dialog=key to t.id
        }
    }
    val isDirectory=section=="Playlists" || section=="Folder" || spectrum&&section=="Home"&&filter=="Playlists"
    val parentId=if(section=="Folder")arg(page).toLongOrNull() else null
    val musicPrefs=remember(context){context.getSharedPreferences("magic.settings",0)}
    var vinyl by remember(musicPrefs){mutableStateOf(musicPrefs.getBoolean("vinylStyle",true))}
    DisposableEffect(musicPrefs){
        val watch=android.content.SharedPreferences.OnSharedPreferenceChangeListener{_,key->
            if(key=="vinylStyle")vinyl=musicPrefs.getBoolean(key,true)
        }
        musicPrefs.registerOnSharedPreferenceChangeListener(watch)
        onDispose{musicPrefs.unregisterOnSharedPreferenceChangeListener(watch)}
    }
    CompositionLocalProvider(LocalLibraryVinyl provides (spectrum&&vinyl&&section!="Artist")) {
    val paper=libraryPaper()
    val accent=libraryAccent()
    val look=LocalAppearance.current
    val reduced=libraryReducedMotion()
    val spectrumSource=spectrum&&page=="Home"
    val collectionPage=section=="Album"||section=="List"
    BoxWithConstraints(Modifier.fillMaxSize().background(paper)) {
    val libraryWidth=maxWidth
    // Classic Home draws its natural scroll content underneath the sampled material.
    // This is bottom scroll clearance, not a change to the window or click geometry.
    val underlappingHome=page=="Home"&&!spectrum
    // Native observes the Library home and its scrollable song lists, not Wave,
    // directory grids, or a separately presented artist profile.
    val liquidSongScroll=look==Appearance.IOS26&&(page=="Home"||section in listOf("Songs","Search","Favorites","FLAC","Album","List"))
    val scrollDockClearance=underlappingHome||liquidSongScroll
    Column(Modifier.fillMaxSize().padding(bottom=if(scrollDockClearance)0.dp else classicDockInset)){
        if(page=="Home"&&!spectrum) AppleLibraryHomeHeader(
            title,showImport=tracks.isEmpty(),search={open("Search")},importAudio={picker.launch(arrayOf("audio/*","application/ogg","audio/flac"))}
        ) else if(section!="Artist")Row(verticalAlignment=Alignment.CenterVertically,
            modifier=Modifier.fillMaxWidth().heightIn(min=if(spectrum)55.dp else if(page=="Home")58.dp else 44.dp)
                .padding(horizontal=if(spectrum)12.dp else 20.dp)){
            if(stack.isNotEmpty()&&!wavePage)IconButton(onClick=::closePage,modifier=Modifier.size(44.dp)){
                Icon(Icons.AutoMirrored.Filled.ArrowBack,l("Back"),tint=Color.White,modifier=Modifier.size(20.dp))
            }
            val large=!spectrum&&page=="Home"
            val label=if(spectrumSource)l("MUSIC LIBRARY") else title
            Text(if(!spectrum&&collectionPage&&visible.isNotEmpty())"" else label,
                modifier=Modifier.weight(1f).semantics{heading()}.graphicsLayer{
                    if(wavePage){scaleX=.82f;scaleY=.82f;transformOrigin=TransformOrigin(0f,.5f)}
                },maxLines=1,overflow=TextOverflow.Ellipsis,color=Color.White,letterSpacing=0.sp,
                fontSize=if(spectrum)32.sp else if(large)34.sp else 17.sp,
                lineHeight=if(spectrum||large)40.sp else 22.sp,
                fontWeight=if(spectrum)FontWeight.Black else FontWeight.Bold,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal)
            if(page=="Home"&&!spectrum)IconButton(onClick={open("Search")},modifier=Modifier.size(44.dp)){
                Icon(Icons.Filled.Search,l("Search"),tint=Color.White,modifier=Modifier.size(21.dp))
            }
            if(trackPage&&!wavePage&&(page!="Home"||spectrum))Box{
                IconButton(onClick={chooseSource=true},modifier=Modifier.size(44.dp)){Icon(Icons.Filled.FilterList,l("Filter by source"),modifier=Modifier.size(22.dp),tint=if(spectrum||source!="All sources")accent else Color.White)}
                DropdownMenu(chooseSource,{chooseSource=false}){listOf("All sources","Local","Telegram","Archive","Online","Cloud","Cloud recently played").forEach{opt->
                    DropdownMenuItem(text={Text(l(opt))},trailingIcon={if(source==opt)Icon(Icons.Filled.Check,null)},onClick={source=opt;chooseSource=false})
                }
                    if(spectrum&&page=="Home"){
                        HorizontalDivider()
                        listOf("Albums","Artists").forEach{item->
                            DropdownMenuItem(text={Text(l(item))},onClick={chooseSource=false;open(item)})
                        }
                        DropdownMenuItem(text={Text(l("Import audio"))},enabled=importing.isEmpty(),onClick={
                            chooseSource=false;picker.launch(arrayOf("audio/*","application/ogg","audio/flac"))
                        })
                    }
                }
            }
            if(trackPage&&!wavePage)Box{IconButton(onClick={sorting=true},modifier=Modifier.size(44.dp)){
                Icon(Icons.Filled.Sort,l("Sort"),modifier=Modifier.size(20.dp),tint=if(spectrum)accent else Color.White)
            }
                DropdownMenu(expanded=sorting,onDismissRequest={sorting=false}){
                    TrackSort.entries.forEach{item->DropdownMenuItem(text={Text(l(if(item==TrackSort.Queue&&section=="List")"Playlist order" else item.label))},trailingIcon={if(item==sort)Icon(Icons.Filled.Check,null)},onClick={sort=item;prefs.edit().putString("sort",item.name).apply();sorting=false})}
                    if(sort!=TrackSort.Queue){HorizontalDivider();DropdownMenuItem(text={Text(l("Reverse order"))},trailingIcon={if(reverse)Icon(Icons.Filled.Check,null)},onClick={reverse=!reverse;prefs.edit().putBoolean("reverse",reverse).apply();sorting=false})}
                }}
            if(!wavePage&&(page=="Home"&&tracks.isEmpty()||page=="Songs"))IconButton(enabled=importing.isEmpty(),modifier=Modifier.size(44.dp),
                onClick={picker.launch(arrayOf("audio/*","application/ogg","audio/flac"))}){
                Icon(Icons.Filled.FileOpen,l("Import audio"),modifier=Modifier.size(20.dp),tint=if(spectrum)accent else Color.White)
            }
            if(isDirectory)Box{var add by remember{mutableStateOf(false)};IconButton(onClick={add=true}){Icon(Icons.Filled.Add,l("Add"))}
                DropdownMenu(expanded=add,onDismissRequest={add=false}){listOf("New playlist","New folder").forEach{key->DropdownMenuItem(text={Text(l(key))},onClick={add=false;dialog=key to parentId?.toString().orEmpty()})}}}
        }
        if(spectrumSource)SpectrumLibrarySources(if(wavePage)1 else 0,onSelect={index->when(index){
            0->if(wavePage)closePage()
            1->if(!wavePage)open("Wave")
            2->{if(wavePage)closePage();onSources()}
        }})
        if(importing.isNotBlank()){
            Text(importing,Modifier.padding(horizontal=16.dp,vertical=4.dp),fontSize=12.sp,color=Color.White)
            LibraryTransferRail(modifier=Modifier.padding(horizontal=16.dp))
        }
        if(section=="Search"&&!spectrum)
            OutlinedTextField(value=query,onValueChange={query=it},modifier=Modifier.fillMaxWidth().padding(horizontal=20.dp,vertical=6.dp),
                placeholder={Text(l("Search track, artist or album"))},
                leadingIcon={Icon(Icons.Filled.Search,null)},singleLine=true)
        val standard:@Composable ()->Unit={
        stateHolder.SaveableStateProvider(page){
            when{
                section=="Artist" -> ArtistProfile(arg(page),visible,onPlay,related={other->open("Artist:"+other)},onSources=onSources,onBack=::closePage){track,index->
                    TrackRow(track,track.id in favorites,currentTrackId==track.id,play={onPlay(visible,index)},
                        number=index+1,showArtist=false,spectrum=spectrum){key->action(track,key)}
                }
                section=="Wave" -> Box(Modifier.fillMaxSize().padding(horizontal=16.dp)){
                    LibraryWave(tracks,favorites,onPlay,onSources)
                }
                else -> {
                    val lazyState=rememberLazyListState()
                    val drag=remember(page,sort,source,query){LibraryOrderDrag()}
                    val inset=if(spectrum)16.dp else 20.dp
                    val dragModifier=libraryOrderGesture(lazyState,reorderSet,drag,inset,trailing=!spectrum,onMove=::move)
                    LazyColumn(Modifier.fillMaxSize().then(dragModifier).observeAppleDockScroll(lazyState,page,liquidSongScroll),state=lazyState,
                        contentPadding=PaddingValues(start=inset,end=inset,top=if(spectrum&&page=="Home")18.dp else 0.dp,
                            bottom=if(liquidSongScroll&&!underlappingHome)(classicDockInset+10.dp) else
                                20.dp+(if(underlappingHome)classicDockInset else 0.dp))){
                    if(spectrum&&page=="Home"){
                        item("library-search"){
                            SpectrumSearch(query){query=it}
                            Spacer(Modifier.height(12.dp))
                        }
                        item("library-filters"){
                            SpectrumLibraryFilters(filter){filter=it}
                            Spacer(Modifier.height(12.dp))
                        }
                    }
                    if(page=="Home"&&!spectrum) {
                        items(categories,key={it.first}){(label,icon)->AppleLibraryCategory(l(label),icon){open(label)}}
                        if(albums.isNotEmpty()){item {
                            Text(l("Recently Added"),Modifier.padding(top=24.dp,bottom=14.dp),fontSize=22.sp,letterSpacing=0.sp,fontWeight=FontWeight.Bold,color=Color.White)
                        }
                            albumGrid(albums,libraryWidth-inset*2,look){row->open(row.playlistId?.let{"List:$it"}?:"Album:"+row.key)}}
                    } else if(section=="Albums"){
                        item("album-grid-inset"){Spacer(Modifier.height(20.dp))}
                        albumGrid(albums.sortedBy{it.title.lowercase()},libraryWidth-inset*2,look){row->open(row.playlistId?.let{"List:$it"}?:"Album:"+row.key)}
                        if(albums.isEmpty())item {EmptyLibrary(l("No albums"),l("Albums appear when you import music."))}
                    } else if(section=="Artists"){
                        items(artistGroups.keys.sortedBy{it.lowercase()},key={it}){name->AppleLibraryArtist(name,artistGroups[name]?.firstOrNull()){open("Artist:$name")}}
                        if(artistGroups.isEmpty())item{EmptyLibrary(l("No artists"),l("Artists appear when you import music."))}
                    } else if(isDirectory) {
                        val dirs=folders.filter{it.parentId==parentId};val entries=lists.filter{it.folderId==parentId}
                        items(dirs,key={"folder:"+it.id}){folder->DirectoryRow(folder.name,null,Icons.Filled.Folder,{open("Folder:"+folder.id)}){op->dialog=op to "folder:"+folder.id}}
                        items(entries,key={"list:"+it.id}){list->DirectoryRow(list.name,"${list.trackIds.size} ${l("tracks")}",Icons.AutoMirrored.Filled.QueueMusic,{open("List:"+list.id)}){op->dialog=op to "list:"+list.id}}
                        if(entries.isEmpty()&&dirs.isEmpty())item{EmptyLibrary(l("No playlists"),l("Use + to create a playlist or folder."))}
                    } else if(trackPage){
                        if(section in listOf("Album","List") && visible.isNotEmpty()) item{
                            LibraryCollectionHeader(title,visible.firstOrNull(),look){onPlay(visible,0)}
                        }
                        if(visible.isEmpty())item{EmptyLibrary(l(if(query.isEmpty())"No tracks" else "No results"),l(if(query.isEmpty())"Import audio or find music online." else "Try another title, artist or album."))}
                        itemsIndexed(songRows,key={_,row->row.key}){index,row->
                            val t=row.track
                            val collection=row.collection
                            if(collection!=null){
                                DownloadedLibraryAlbum(collection.name,l("Album")+" · "+collection.trackIds.size+" "+l("tracks"),t,look){
                                    open("List:"+collection.id)
                                }
                            }else{
                                val position=reorderIndex[t.id]
                                TrackRow(t,t.id in favorites,currentTrackId==t.id,
                                    play={queueIndex[t.id]?.let{index->
                                        (selectSong ?: onPlay)(visible,index)
                                    }},
                                    number=index+1,insidePlaylist=section=="List",grip=position!=null&&reorderable.size>1,
                                    canMoveUp=position!=null&&position>0,
                                    canMoveDown=position!=null&&position<reorderable.lastIndex,
                                    spectrum=spectrum,selectionOnly=selectSong!=null,dragging=t.id==drag.from,dropTarget=t.id==drag.to,
                                    archive=origins[t.id]?.origin=="Archive",cloud=origins[t.id]?.origin=="Cloud",
                                    modifier=Modifier.animateItem(fadeInSpec=null,fadeOutSpec=null,
                                        placementSpec=tween(180,easing=libraryEaseOut))
                                ){key->action(t,key)}
                            }
                        }
                    }
                    }
                }
            }
        }
        }
        if(spectrumSource)SpectrumWaveTransition(wavePage,reduced,standard){active->
            LibraryWave(tracks,favorites,onPlay,{if(active){closePage();onSources()}},paneActive=active)
        }else standard()
    }
    if(notice.isNotEmpty()) Surface(
        color=if(spectrum)librarySpectrumSurface else Color(0xFF1C1C1E),
        shape=RoundedCornerShape(if(spectrum)0.dp else 12.dp),
        modifier=Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(16.dp)
    ){
        Row(verticalAlignment=Alignment.CenterVertically,modifier=Modifier.padding(start=12.dp)){
            Text(notice,Modifier.weight(1f).padding(vertical=6.dp),color=Color.White,fontSize=13.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
            IconButton(onClick={notice=""},modifier=Modifier.size(44.dp)){Icon(Icons.Filled.Close,l("Close"),tint=Color.White,modifier=Modifier.size(18.dp))}
        }
    }
    }
    dialog?.let{(action,id)->LibraryDialog(action,id,store,byId,lists,folders,selectedList,perform={block->perform(block)},close={dialog=null})}
    }
}

@Composable private fun EmptyLibrary(title:String,detail:String) {
    // The pinned OfflinePlayerLibrary renders a leading caption, not an illustrated empty state.
    Text(if(title==libraryLabels()("No tracks"))libraryLabels()("No results") else title,
        Modifier.fillMaxWidth().padding(vertical=16.dp),color=Color.White.copy(alpha=.6f),fontSize=15.sp)
}

private fun LazyListScope.albumGrid(rows:List<AlbumCard>,width:Dp,look:Appearance,tap:(AlbumCard)->Unit){
    val cols=LibraryGeometry.appleColumns(width.value)
    val cover=LibraryGeometry.appleColumnWidth(width.value,cols).dp
    val radius=if(look==Appearance.IOS26)13.dp else if(look==Appearance.Spectrum)0.dp else 7.dp
    items(rows.chunked(cols),key={it.first().key}){row->
        Row(Modifier.fillMaxWidth().padding(bottom=LibraryGeometry.appleGridRowGap.dp),
            horizontalArrangement=Arrangement.spacedBy(LibraryGeometry.appleGridGap.dp)){
            for(album in row)Column(Modifier.width(cover).clickable{tap(album)},verticalArrangement=Arrangement.spacedBy(3.dp)){
                Art(album.representative,Modifier.fillMaxWidth().aspectRatio(1f),RoundedCornerShape(radius))
                Spacer(Modifier.height(1.dp))
                Text(album.title,maxLines=1,overflow=TextOverflow.Ellipsis,color=Color.White,fontSize=15.sp,letterSpacing=0.sp)
                Text(album.representative.artist,fontSize=15.sp,letterSpacing=0.sp,color=Color.White.copy(alpha=.6f),maxLines=1,overflow=TextOverflow.Ellipsis)
            }
        }
    }
}
@Composable private fun AppleLibraryHomeHeader(title:String,showImport:Boolean,search:()->Unit,importAudio:()->Unit){
    val l=libraryLabels()
    Column(Modifier.fillMaxWidth()){
        Row(Modifier.fillMaxWidth().height(44.dp).padding(horizontal=16.dp),
            horizontalArrangement=Arrangement.spacedBy(8.dp,Alignment.End),verticalAlignment=Alignment.CenterVertically){
            if(showImport)IconButton(onClick=importAudio,modifier=Modifier.size(44.dp)){
                Icon(Icons.Default.FileOpen,l("Import audio"),Modifier.size(20.dp),tint=Color.White)
            }
            IconButton(onClick=search,modifier=Modifier.size(44.dp).clip(CircleShape)
                .background(Color(0xFF191919)).border(1.dp,Color.White.copy(alpha=.12f),CircleShape)){
                Icon(Icons.Default.Search,l("Search"),Modifier.size(23.dp),tint=Color.White)
            }
        }
        Box(Modifier.fillMaxWidth().heightIn(min=62.dp).padding(horizontal=16.dp),contentAlignment=Alignment.CenterStart){
            Text(title,color=Color.White,fontSize=34.sp,lineHeight=41.sp,fontWeight=FontWeight.Bold,
                maxLines=1,overflow=TextOverflow.Ellipsis,letterSpacing=0.sp,modifier=Modifier.semantics{heading()})
        }
    }
}
@Composable private fun AppleLibraryCategory(label:String,icon:AppleLibrarySymbol,open:()->Unit){
    val pixel=with(LocalDensity.current){1f.toDp()}
    Box(Modifier.fillMaxWidth().heightIn(min=LibraryGeometry.appleCategory.dp).clickable(onClick=open)){
        Row(Modifier.fillMaxWidth().align(Alignment.Center),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(14.dp)){
            Box(Modifier.width(28.dp),contentAlignment=Alignment.Center){AppleLibraryMark(icon,libraryAppleAccent,Modifier.size(25.dp))}
            Text(label,Modifier.weight(1f),fontSize=20.sp,lineHeight=25.sp,letterSpacing=0.sp,color=Color.White,maxLines=1,overflow=TextOverflow.Ellipsis)
            AppleLibraryMark(AppleLibrarySymbol.Chevron,Color.White.copy(alpha=.26f),Modifier.size(13.dp))
        }
        HorizontalDivider(Modifier.align(Alignment.BottomCenter).padding(start=42.dp),thickness=pixel,color=Color.White.copy(alpha=.20f))
    }
}
@Composable private fun AppleLibraryArtist(name:String,track:Track?,open:()->Unit){
    Row(Modifier.fillMaxWidth().heightIn(min=54.dp).clickable(onClick=open),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(14.dp)){
        Art(track,Modifier.size(48.dp),CircleShape)
        Text(name,Modifier.weight(1f),fontSize=17.sp,color=Color.White,maxLines=2,overflow=TextOverflow.Ellipsis)
        Icon(Icons.Filled.ChevronRight,null,Modifier.size(13.dp),tint=Color.White.copy(alpha=.32f))
    }
    HorizontalDivider(Modifier.padding(start=62.dp),color=Color.White.copy(alpha=.16f))
}
@Composable private fun LibraryCollectionHeader(title:String,track:Track?,look:Appearance,play:()->Unit){
    val spectrum=look==Appearance.Spectrum;val accent=libraryAccent()
    val shape=if(spectrum)RoundedCornerShape(0.dp)else RoundedCornerShape(12.dp)
    Column(Modifier.fillMaxWidth().padding(vertical=20.dp),horizontalAlignment=Alignment.CenterHorizontally,
        verticalArrangement=Arrangement.spacedBy(12.dp)){
        Art(track,Modifier.size(188.dp).shadow(16.dp,shape,clip=false),shape)
        Text(title,fontSize=22.sp,lineHeight=27.sp,fontWeight=FontWeight.Bold,color=Color.White,letterSpacing=0.sp,
            textAlign=androidx.compose.ui.text.style.TextAlign.Center)
        Row(Modifier.fillMaxWidth().heightIn(min=44.dp).clip(shape)
            .background(if(spectrum)librarySpectrumSurface else if(look==Appearance.IOS26)Color.White.copy(alpha=.20f) else Color(0xFF1C1C1E))
            .clickable(onClick=play,role=Role.Button),horizontalArrangement=Arrangement.spacedBy(8.dp,Alignment.CenterHorizontally),
            verticalAlignment=Alignment.CenterVertically){
            Icon(Icons.Filled.PlayArrow,null,Modifier.size(18.dp),tint=accent)
            Text(libraryLabels()("Play"),fontSize=17.sp,fontWeight=FontWeight.SemiBold,color=accent)
        }
    }
}
@Composable private fun DownloadedLibraryAlbum(name:String,detail:String,track:Track,look:Appearance,open:()->Unit){
    val spectrum=look==Appearance.Spectrum
    Row(Modifier.fillMaxWidth().heightIn(min=64.dp).clickable(onClick=open),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        Art(track,Modifier.size(46.dp),RoundedCornerShape(if(spectrum)0.dp else 7.dp))
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            Text(name,fontSize=if(spectrum)15.sp else 17.sp,fontWeight=if(spectrum)FontWeight.Bold else FontWeight.Normal,
                color=Color.White,maxLines=1,overflow=TextOverflow.Ellipsis)
            Text(detail,fontSize=12.sp,color=Color.White.copy(alpha=.6f),maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        Icon(Icons.Filled.ChevronRight,null,Modifier.size(13.dp),tint=Color.White.copy(alpha=.6f))
    }
    HorizontalDivider(color=Color.White.copy(alpha=.16f))
}
@Composable private fun DirectoryRow(label:String,detail:String?,icon:ImageVector,open:()->Unit,action:(String)->Unit){
    val l=libraryLabels();var menu by remember{mutableStateOf(false)}
    LibRow(label,detail,icon,onClick=open,trailing={Box {IconButton(onClick={menu=true}){Icon(Icons.Filled.MoreHoriz,l("Options"))};DropdownMenu(menu,{menu=false}){
        listOf("Rename","Move","Delete").forEach{item->DropdownMenuItem(text={Text(l(item))},onClick={menu=false;action(item)})}
    }}})
}
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable private fun TrackRow(
    t:Track,favorite:Boolean,current:Boolean,play:()->Unit,number:Int,insidePlaylist:Boolean=false,
    showArtist:Boolean=true,grip:Boolean=false,canMoveUp:Boolean=false,canMoveDown:Boolean=false,
    spectrum:Boolean=false,selectionOnly:Boolean=false,dragging:Boolean=false,dropTarget:Boolean=false,archive:Boolean=false,cloud:Boolean=false,modifier:Modifier=Modifier,
    action:(String)->Unit
){
    val l=libraryLabels()
    val clickLabel=if(selectionOnly)null else l("Play")
    if(!showArtist){
        val accent=libraryAccent()
        Row(Modifier.fillMaxWidth().heightIn(min=52.dp).combinedClickable(onClick=play,onLongClick={action("Edit metadata")},
            onClickLabel=clickLabel,onLongClickLabel=l("Edit metadata")).semantics{
                selected=current
                customActions=listOf("Favorite","Offline play next","Offline add to queue","Add to playlist","Edit metadata").map{key->
                    CustomAccessibilityAction(l(key)){action(key);true}
                }
            },verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
            Art(t,Modifier.padding(3.dp).size(46.dp)
                .then(if(current&&spectrum)Modifier.border(2.dp,accent) else Modifier),
                RoundedCornerShape(if(spectrum)0.dp else 7.dp))
            Text(t.title,Modifier.weight(1f),fontSize=17.sp,lineHeight=22.sp,fontWeight=FontWeight.SemiBold,
                color=Color(.96f,.96f,.93f),maxLines=3,overflow=TextOverflow.Ellipsis)
            Text("%d:%02d".format(t.durationMs/60000,t.durationMs/1000%60),fontSize=12.sp,
                color=Color(.96f,.96f,.93f),fontFamily=androidx.compose.ui.text.font.FontFamily.Monospace)
        }
        return
    }
    val context=LocalContext.current
    var links by remember(t.id,archive){mutableStateOf<ArchiveLibraryLinks?>(null)}
    LaunchedEffect(t.id,archive){if(archive)links=LibraryStore.get(context).archiveLinks(t.id)}
    var linkError by remember(t.id){mutableStateOf(false)}
    fun openLink(url:String){
        runCatching{context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW,android.net.Uri.parse(url)))}
            .onFailure{linkError=true}
    }
    val pinControl=if(cloud)rememberLibraryPinControl(t) else null
    val colors=MaterialTheme.colorScheme
    val currentAction by rememberUpdatedState(action)
    var menu by remember(t.id){mutableStateOf(false)}
    val fadeAvailable=rememberLocalAnalysisAvailable(t,menu && t.durationMs>0)
    val choices=buildList {
        add("Favorite");add("Offline play next");add("Offline add to queue");add("Add to playlist");add("Edit metadata")
        if(t.durationMs>0 && fadeAvailable)add("Smart Crossfade")
        if(showArtist)add("Artist")
        add("Album")
        if(insidePlaylist)add("Remove from playlist")
        if(canMoveUp)add("Move up")
        if(canMoveDown)add("Move down")
        add("Delete song")
    }
    val textOps=buildList {
        add("Offline play next");add("Offline add to queue");add("Add to playlist")
        if(canMoveUp)add("Move up")
        if(canMoveDown)add("Move down")
    }
    val paper=libraryPaper()
    val accent=libraryAccent()
    val reduced=libraryReducedMotion()
    val height=if(spectrum)LibraryGeometry.spectrumRow.dp else LibraryGeometry.appleRow.dp
    val interaction=remember{MutableInteractionSource()}
    val pressed by interaction.collectIsPressedAsState()
    val hold=remember{Animatable(0f)}
    LaunchedEffect(pressed,spectrum,reduced){
        if(!spectrum||reduced){hold.snapTo(0f);return@LaunchedEffect}
        if(pressed){delay(450);hold.animateTo(1f,tween(2550,easing=LinearEasing))}
        else hold.animateTo(0f,tween(100,easing=libraryEaseOut))
    }
    val view=LocalViewConfiguration.current
    val songHold=remember(view,spectrum){object:ViewConfiguration by view{
        override val longPressTimeoutMillis=if(spectrum)3000L else view.longPressTimeoutMillis
    }}
    val body:@Composable ()->Unit={
        Box{
            Row(Modifier.fillMaxWidth().background(
                if(dropTarget) accent.copy(alpha=.22f) else if(spectrum)libraryOverlay(paper,accent,if(current).14f else .035f) else paper)
                .heightIn(min=height).padding(horizontal=if(spectrum)4.dp else 0.dp),
                verticalAlignment=Alignment.CenterVertically){
                CompositionLocalProvider(LocalViewConfiguration provides songHold) {
                    Row(Modifier.weight(1f).heightIn(min=height).combinedClickable(
                        interactionSource=interaction,indication=null,onClick=play,onClickLabel=clickLabel,
                        onLongClickLabel=l("Edit metadata"),onLongClick={currentAction("Edit metadata")}
                    ).semantics{
                        selected=current
                        customActions=textOps.map{key->CustomAccessibilityAction(l(key)){currentAction(key);true}}
                    },horizontalArrangement=Arrangement.spacedBy(if(spectrum)10.dp else 12.dp),
                        verticalAlignment=Alignment.CenterVertically){
                        if(spectrum)Text(number.toString().padStart(2,'0'),Modifier.width(22.dp),
                            color=Color.White.copy(alpha=.6f),fontSize=11.sp,fontWeight=FontWeight.Black,fontStyle=FontStyle.Italic,maxLines=1)
                        Box(Modifier.size(if(spectrum)49.dp else 46.dp),contentAlignment=Alignment.Center){
                            val shape=RoundedCornerShape(if(spectrum)0.dp else 6.dp)
                            if(spectrum&&current)Box(Modifier.matchParentSize().background(accent).padding(2.dp).background(Color.White))
                            Art(t,Modifier.size(if(spectrum)43.dp else 46.dp),shape)
                            if(!spectrum&&current)Box(Modifier.matchParentSize().clip(shape).background(Color.Black.copy(alpha=.46f)),
                                contentAlignment=Alignment.Center){
                                Icon(Icons.Default.GraphicEq,null,Modifier.size(19.dp),tint=Color.White)
                            }
                        }
                        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(if(spectrum)4.dp else 2.dp)){
                            Text(t.title,maxLines=1,overflow=TextOverflow.Ellipsis,fontSize=if(spectrum)14.sp else 17.sp,
                                letterSpacing=0.sp,fontWeight=if(spectrum)FontWeight.SemiBold else FontWeight.Normal,
                                color=if(spectrum&&current)accent else Color.White)
                            val elapsed="%d:%02d".format(t.durationMs/60000,t.durationMs/1000%60)
                            val provider=if(cloud&&spectrum)l("Cloud song")+" · " else ""
                            Text(provider+(if(spectrum)t.artist+" · "+elapsed else t.artist),maxLines=1,overflow=TextOverflow.Ellipsis,
                                color=Color.White.copy(alpha=.60f),fontSize=if(spectrum)12.sp else 15.sp,letterSpacing=0.sp)
                        }
                        if(!spectrum&&favorite)Icon(Icons.Default.Star,l("Favorites"),Modifier.size(12.dp),tint=accent)
                    }
                }
                if(!spectrum&&grip)Box(Modifier.size(44.dp),contentAlignment=Alignment.Center){
                    Icon(Icons.Default.DragHandle,null,Modifier.size(19.dp),tint=Color.White.copy(alpha=.6f))
                }
                Box {
                    if(spectrum){
                        val label=l(if(favorite)"Unfavorite" else "Favorite")
                        Box(Modifier.size(44.dp).combinedClickable(indication=null,interactionSource=remember{MutableInteractionSource()},
                            onClickLabel=label,onClick={currentAction("Favorite")},onLongClickLabel=l("Options"),onLongClick={menu=true})
                            .semantics{contentDescription=label},contentAlignment=Alignment.Center){
                            SpectrumLibraryHeart(favorite,if(favorite)accent else Color.White.copy(alpha=.55f))
                        }
                    }else IconButton(onClick={menu=true},modifier=Modifier.size(44.dp)){
                        Icon(Icons.Default.MoreHoriz,l("Options"),Modifier.size(18.dp),tint=Color.White)
                    }
                    DropdownMenu(expanded=menu,onDismissRequest={menu=false}){
                        choices.forEach{item->
                            if(item=="Delete song")pinControl?.action?.let{action->
                                DropdownMenuItem(text={Text(l(action.label))},enabled=pinControl.enabled,
                                    onClick={menu=false;pinControl.activate()})
                            }
                            if(item=="Delete song") links?.let{links->
                                DropdownMenuItem(text={Text(l("Online open source"))},onClick={menu=false;openLink(links.source)})
                                DropdownMenuItem(text={Text(l("Archive license"))},onClick={menu=false;openLink(links.license)})
                            }
                            DropdownMenuItem(text={Text(l(if(item=="Favorite"&&favorite)"Unfavorite" else item))},
                                onClick={menu=false;currentAction(item)})
                        }
                    }
                }
            }
            if(pinControl?.active==true)LibraryTransferRail(modifier=Modifier.align(Alignment.BottomCenter))
            else if(spectrum)Canvas(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp)){
                drawRect(accent,size=androidx.compose.ui.geometry.Size(size.width*hold.value,size.height))
            }
        }
    }
    Column(modifier) {
    if(spectrum){
        val swipe=rememberSwipeToDismissBoxState(confirmValueChange={direction->
            when(direction){
                SwipeToDismissBoxValue.StartToEnd->currentAction("Add to playlist")
                SwipeToDismissBoxValue.EndToStart->currentAction("Delete song") // always opens confirmation
                SwipeToDismissBoxValue.Settled->Unit
            }
            false
        })
        SwipeToDismissBox(state=swipe, gesturesEnabled=!dragging&& !dropTarget && !menu,
            backgroundContent={
                val add=swipe.dismissDirection==SwipeToDismissBoxValue.StartToEnd
                Box(Modifier.fillMaxSize().background(if(add)colors.primaryContainer else colors.errorContainer).padding(horizontal=20.dp),
                    contentAlignment=if(add)Alignment.CenterStart else Alignment.CenterEnd){
                    Icon(if(add)Icons.AutoMirrored.Filled.QueueMusic else Icons.Default.Delete,null,
                        tint=if(add)colors.onPrimaryContainer else colors.onErrorContainer)
                }
            }){body()}
    } else body()
    HorizontalDivider(Modifier.padding(start=if(spectrum)0.dp else 58.dp),color=Color.White.copy(alpha=if(spectrum).08f else .16f))
    }
    if(pinControl?.failed==true)AlertDialog(onDismissRequest=pinControl.dismissError,title={Text(l("Could not update this offline copy."))},
        confirmButton={TextButton(onClick=pinControl.dismissError){Text(l("Close"))}})
    if(linkError)AlertDialog(onDismissRequest={linkError=false},title={Text(l("Could not open link"))},
        confirmButton={TextButton(onClick={linkError=false}){Text(l("Close"))}})
}
