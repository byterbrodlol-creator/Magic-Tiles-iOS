package dev.magictiles.android.library

import androidx.activity.compose.BackHandler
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import dev.magictiles.android.model.*
import dev.magictiles.android.player.rememberLocalAnalysisAvailable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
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
private val categories=listOf("Playlists" to Icons.AutoMirrored.Filled.QueueMusic,"Artists" to Icons.Filled.Mic,"Albums" to Icons.Filled.Album,"Songs" to Icons.Filled.MusicNote,
    "Favorites" to Icons.Filled.Star,"FLAC" to Icons.Filled.GraphicEq,"Wave" to Icons.Filled.Waves,"Online" to Icons.Filled.Language)
@Composable fun LibraryScreen(
    onPlay:(List<Track>,Int)->Unit,
    onSources:()->Unit,
    onEnqueue:(Track,Boolean)->Unit,
    currentTrackId:String?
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
    val prefs=remember(context){context.getSharedPreferences("library-ui",0)}
    var stack by rememberSaveable { mutableStateOf(arrayListOf<String>()) }
    val page=stack.lastOrNull()?:"Home"
    val section=pageKey(page)
    val selectedList=arg(page).toLongOrNull()?.let{id->lists.firstOrNull{it.id==id}}
    val selectedFolder=arg(page).toLongOrNull()?.let{id->folders.firstOrNull{it.id==id}}
    var sort by remember { mutableStateOf(runCatching{TrackSort.valueOf(prefs.getString("sort","Queue")!!)}.getOrDefault(TrackSort.Queue)) }
    var reverse by remember{mutableStateOf(prefs.getBoolean("reverse",false))}
    var query by rememberSaveable{mutableStateOf("")}
    var filter by rememberSaveable{mutableStateOf("Songs")}
    var dialog by remember{mutableStateOf<Pair<String,String>?>(null)}
    var source by rememberSaveable{mutableStateOf("All sources")}
    var chooseSource by remember{mutableStateOf(false)}
    var sorting by remember{mutableStateOf(false)}
    var notice by rememberSaveable{mutableStateOf("")}
    var importing by remember {mutableStateOf("")}
    val stateHolder=rememberSaveableStateHolder()
    fun closePage(){ if(stack.isNotEmpty()){stateHolder.removeState(stack.last());stack=ArrayList(stack.dropLast(1));query=""} }
    fun open(value:String){if(value=="Online")onSources() else{query="";stack=ArrayList(stack+value)}}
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
    val base=remember(tracks,byId,page,filter,favorites,selectedList,source,origins){val rows=when(current){
        "Favorites"->tracks.filter{it.id in favorites};"FLAC"->tracks.filter{it.uri.substringBefore('?').endsWith(".flac",true)}
        "Album"->tracks.filter{albumKey(it)==arg(page)};"Artist"->artistGroups[arg(page)].orEmpty();"List"->selectedList?.trackIds?.mapNotNull{byId[it]}.orEmpty();else->tracks
    }
        if(source=="All sources")rows else rows.filter{t->(origins[t.id]?.origin ?: when{
            t.uri.startsWith("content:") -> "Cloud"
            t.uri.startsWith("https:") -> "Online"
            else -> "Local"
        })==source}
    }
    val grouped = spectrum && page=="Home" && current=="Songs" && query.isBlank()
    var projection by remember(page,current) { mutableStateOf(emptyList<Track>() to emptyList<LibrarySongItem>()) }
    LaunchedEffect(base,query,sort,reverse,dates,grouped,lists) {
        projection=withContext(Dispatchers.Default) {
            val ordered=projectTracks(base,query,sort,reverse,dates)
            ordered to groupedSongRows(ordered,if(grouped)lists else emptyList())
        }
    }
    val (visible,songRows)=projection
    // Stable media ids, not row indices: album headers/groups do not remove tracks from playback.
    val queueIndex=remember(visible){visible.mapIndexed{i,t->t.id to i}.toMap()}
    val orderScope=section=="Songs"||(page=="Home"&&current=="Songs"&&spectrum)||(section=="List"&&selectedList?.isAlbum==false)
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
    Column(Modifier.fillMaxSize().padding(horizontal=16.dp)){
        Row(verticalAlignment=Alignment.CenterVertically,modifier=Modifier.fillMaxWidth().padding(top=8.dp)){
            if(stack.isNotEmpty())IconButton(onClick=::closePage){Icon(Icons.AutoMirrored.Filled.ArrowBack,l("Back"))}
            Text(if(spectrum)title.uppercase() else title,modifier=Modifier.weight(1f),maxLines=2,overflow=TextOverflow.Ellipsis,
                style=MaterialTheme.typography.headlineMedium,fontWeight=if(spectrum)FontWeight.Black else FontWeight.Bold,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal)
            if(page=="Home")IconButton(onClick={open("Search")}){Icon(Icons.Filled.Search,l("Search"))}
            if(trackPage && page!="Home")Box{
                IconButton(onClick={chooseSource=true}){Icon(Icons.Filled.FilterList,l("Filter by source"),tint=if(source=="All sources")MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.primary)}
                DropdownMenu(chooseSource,{chooseSource=false}){listOf("All sources","Local","Telegram","Archive","Online","Cloud").forEach{opt->
                    DropdownMenuItem(text={Text(l(opt))},trailingIcon={if(source==opt)Icon(Icons.Filled.Check,null)},onClick={source=opt;chooseSource=false})
                }}
            }
            if(trackPage)Box{IconButton(onClick={sorting=true}){Icon(Icons.Filled.Sort,l("Sort"))}
                DropdownMenu(expanded=sorting,onDismissRequest={sorting=false}){
                    TrackSort.entries.forEach{item->DropdownMenuItem(text={Text(l(if(item==TrackSort.Queue&&section=="List")"Playlist order" else item.label))},trailingIcon={if(item==sort)Icon(Icons.Filled.Check,null)},onClick={sort=item;prefs.edit().putString("sort",item.name).apply();sorting=false})}
                    if(sort!=TrackSort.Queue){HorizontalDivider();DropdownMenuItem(text={Text(l("Reverse order"))},trailingIcon={if(reverse)Icon(Icons.Filled.Check,null)},onClick={reverse=!reverse;prefs.edit().putBoolean("reverse",reverse).apply();sorting=false})}
                }}
            if(page=="Home"||page=="Songs")IconButton(enabled=importing.isEmpty(),onClick={picker.launch(arrayOf("audio/*","application/ogg","audio/flac"))}){Icon(Icons.Filled.FileOpen,l("Import audio"))}
            if(isDirectory)Box{var add by remember{mutableStateOf(false)};IconButton(onClick={add=true}){Icon(Icons.Filled.Add,l("Add"))}
                DropdownMenu(expanded=add,onDismissRequest={add=false}){listOf("New playlist","New folder").forEach{key->DropdownMenuItem(text={Text(l(key))},onClick={add=false;dialog=key to parentId?.toString().orEmpty()})}}}
        }
        if(importing.isNotBlank()){Text(importing,style=MaterialTheme.typography.labelSmall);LinearProgressIndicator(Modifier.fillMaxWidth())}
        if(notice.isNotEmpty()){LibRow(notice,icon=Icons.Filled.Info,onClick={notice=""},trailing={IconButton(onClick={notice=""}){Icon(Icons.Filled.Close,l("Close"))}})}
        if(spectrum&&page=="Home"){
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                listOf("Music library","Wave","Online").forEach{label->FilterChip(selected=label=="Music library",onClick={if(label!="Music library")open(label)},label={Text(l(label))})}
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                listOf("Songs","Favorites","Playlists","FLAC","Albums","Artists").forEach{label->
                    FilterChip(selected=label==filter,onClick={if(label=="Albums"||label=="Artists")open(label) else filter=label},label={Text(l(if(label=="Songs")"All" else label))})
                }
            }
        }
        if(section=="Search" || section=="Home"&&spectrum && trackPage)
            OutlinedTextField(value=query,onValueChange={query=it},modifier=Modifier.fillMaxWidth().padding(vertical=6.dp),placeholder={Text(l("Search track, artist or album"))},
                leadingIcon={Icon(Icons.Filled.Search,null)},singleLine=true)
        stateHolder.SaveableStateProvider(page){
            when{
                section=="Artist" -> ArtistProfile(arg(page),visible,onPlay,related={other->open("Artist:"+other)},onSources=onSources){track,index->
                    TrackRow(track,track.id in favorites,currentTrackId==track.id,play={onPlay(visible,index)},showArtist=false,spectrum=spectrum){key->action(track,key)}
                }
                section=="Wave" -> LibraryWave(tracks,favorites,onPlay,onSources)
                else -> {
                    val lazyState=rememberLazyListState()
                    val drag=remember(page,sort,source,query){LibraryOrderDrag()}
                    val dragModifier=libraryOrderGesture(lazyState,reorderSet,drag,::move)
                    LazyColumn(Modifier.fillMaxSize().then(dragModifier),state=lazyState,contentPadding=PaddingValues(bottom=32.dp)){
                    if(page=="Home"&&!spectrum) {
                        items(categories,key={it.first}){(label,icon)->LibRow(l(label),icon=icon,onClick={open(label)})}
                        if(albums.isNotEmpty()){item {Text(l("Recently Added"),Modifier.padding(top=22.dp,bottom=12.dp),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold)}
                            albumGrid(albums){row->open(row.playlistId?.let{"List:$it"}?:"Album:"+row.key)}}
                    } else if(section=="Albums"){
                        albumGrid(albums.sortedBy{it.title.lowercase()}){row->open(row.playlistId?.let{"List:$it"}?:"Album:"+row.key)}
                        if(albums.isEmpty())item {EmptyLibrary(l("No albums"),l("Albums appear when you import music."))}
                    } else if(section=="Artists"){
                        items(artistGroups.keys.sortedBy{it.lowercase()},key={it}){name->LibRow(name,art=artistGroups[name]?.firstOrNull(),onClick={open("Artist:$name")})}
                        if(artistGroups.isEmpty())item{EmptyLibrary(l("No artists"),l("Artists appear when you import music."))}
                    } else if(isDirectory) {
                        val dirs=folders.filter{it.parentId==parentId};val entries=lists.filter{it.folderId==parentId}
                        items(dirs,key={"folder:"+it.id}){folder->DirectoryRow(folder.name,null,Icons.Filled.Folder,{open("Folder:"+folder.id)}){op->dialog=op to "folder:"+folder.id}}
                        items(entries,key={"list:"+it.id}){list->DirectoryRow(list.name,"${list.trackIds.size} ${l("tracks")}",Icons.AutoMirrored.Filled.QueueMusic,{open("List:"+list.id)}){op->dialog=op to "list:"+list.id}}
                        if(entries.isEmpty()&&dirs.isEmpty())item{EmptyLibrary(l("No playlists"),l("Use + to create a playlist or folder."))}
                    } else if(trackPage){
                        if(section in listOf("Album","List") && visible.isNotEmpty()) item{
                            Column(Modifier.fillMaxWidth().padding(12.dp),horizontalAlignment=Alignment.CenterHorizontally){
                                Art(visible.firstOrNull(),Modifier.size(160.dp));Text(title,style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold,modifier=Modifier.padding(10.dp))
                                Button(onClick={onPlay(visible,0)},modifier=Modifier.fillMaxWidth()){Icon(Icons.Filled.PlayArrow,null);Text(l("Play"))}
                            }
                        }
                        if(visible.isEmpty())item{EmptyLibrary(l(if(query.isEmpty())"No tracks" else "No results"),l(if(query.isEmpty())"Import audio or find music online." else "Try another title, artist or album."))}
                        items(songRows,key={it.key}){row->
                            val t=row.track
                            val collection=row.collection
                            if(collection!=null){
                                LibRow(collection.name,l("Album")+" · "+collection.trackIds.size+" "+l("tracks"),art=t,
                                    onClick={open("List:"+collection.id)})
                            }else{
                                val position=reorderIndex[t.id]
                                TrackRow(t,t.id in favorites,currentTrackId==t.id,
                                    play={queueIndex[t.id]?.let{onPlay(visible,it)}},
                                    insidePlaylist=section=="List",grip=position!=null&&reorderable.size>1,
                                    canMoveUp=position!=null&&position>0,
                                    canMoveDown=position!=null&&position<reorderable.lastIndex,
                                    spectrum=spectrum,dragging=t.id==drag.from,dropTarget=t.id==drag.to,
                                    modifier=Modifier.animateItem(fadeInSpec=null,fadeOutSpec=null)
                                ){key->action(t,key)}
                            }
                        }
                    }
                    }
                }
            }
        }
    }
    dialog?.let{(action,id)->LibraryDialog(action,id,store,byId,lists,folders,selectedList,perform={block->perform(block)},close={dialog=null})}
}

@Composable private fun EmptyLibrary(title:String,detail:String) {
    Column(Modifier.fillMaxWidth().padding(horizontal=18.dp,vertical=30.dp),horizontalAlignment=Alignment.CenterHorizontally){
        Icon(Icons.Filled.LibraryMusic,null,Modifier.size(38.dp),tint=MaterialTheme.colorScheme.primary)
        Text(title,Modifier.padding(top=9.dp),style=MaterialTheme.typography.titleMedium)
        Text(detail,Modifier.padding(top=3.dp),color=MaterialTheme.colorScheme.onSurfaceVariant,style=MaterialTheme.typography.bodyMedium)
    }
}
private fun LazyListScope.albumGrid(rows:List<AlbumCard>,tap:(AlbumCard)->Unit){
    items(rows.chunked(2),key={it.first().key}){pair->
        Row(Modifier.fillMaxWidth().padding(vertical=6.dp),horizontalArrangement=Arrangement.spacedBy(14.dp)){
            for(row in pair) Column(Modifier.weight(1f).clickable{tap(row)}){
                Art(row.representative,Modifier.fillMaxWidth().aspectRatio(1f))
                Text(row.title,Modifier.padding(top=4.dp),maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.Medium)
                Text(row.representative.artist,style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
            if(pair.size==1)Spacer(Modifier.weight(1f))
        }
    }
}
@Composable private fun DirectoryRow(label:String,detail:String?,icon:ImageVector,open:()->Unit,action:(String)->Unit){
    val l=libraryLabels();var menu by remember{mutableStateOf(false)}
    LibRow(label,detail,icon,onClick=open,trailing={Box {IconButton(onClick={menu=true}){Icon(Icons.Filled.MoreHoriz,l("Options"))};DropdownMenu(menu,{menu=false}){
        listOf("Rename","Move","Delete").forEach{item->DropdownMenuItem(text={Text(l(item))},onClick={menu=false;action(item)})}
    }}})
}
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable private fun TrackRow(
    t:Track,favorite:Boolean,current:Boolean,play:()->Unit,insidePlaylist:Boolean=false,
    showArtist:Boolean=true,grip:Boolean=false,canMoveUp:Boolean=false,canMoveDown:Boolean=false,
    spectrum:Boolean=false,dragging:Boolean=false,dropTarget:Boolean=false,modifier:Modifier=Modifier,
    action:(String)->Unit
){
    val l=libraryLabels()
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
    val body:@Composable ()->Unit={
        Row(Modifier.fillMaxWidth().background(if(dropTarget) colors.primaryContainer else colors.surface)
            .heightIn(min=64.dp),verticalAlignment=Alignment.CenterVertically){
            if(grip)Box(Modifier.size(LibraryGripWidth),contentAlignment=Alignment.Center){
                // TalkBack reorders through the equivalent named actions or the visible menu.
                Icon(Icons.Default.DragHandle,null,tint=if(dragging)colors.primary else colors.onSurfaceVariant)
            }
            Row(Modifier.weight(1f).heightIn(min=64.dp).combinedClickable(onClick=play,
                onClickLabel=l("Play"),onLongClickLabel=l("Edit metadata"),
                onLongClick={currentAction("Edit metadata")}).semantics{
                    selected=current
                    customActions=textOps.map{key->CustomAccessibilityAction(l(key)){currentAction(key);true}}
                },horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
                Art(t,Modifier.size(48.dp),RoundedCornerShape(if(spectrum)0.dp else 9.dp))
                Column(Modifier.weight(1f)){
                    Text(t.title,maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.SemiBold,
                        color=if(current)colors.primary else colors.onSurface)
                    Text(t.artist,style=MaterialTheme.typography.bodySmall,color=colors.onSurfaceVariant,
                        maxLines=1,overflow=TextOverflow.Ellipsis)
                }
                if(favorite)Icon(Icons.Default.Star,l("Favorites"),Modifier.size(15.dp),tint=colors.primary)
                Text("%d:%02d".format(t.durationMs/60000,t.durationMs/1000%60),style=MaterialTheme.typography.labelSmall)
            }
            Box {
                IconButton(onClick={menu=true}){Icon(Icons.Default.MoreHoriz,l("Options"))}
                DropdownMenu(expanded=menu,onDismissRequest={menu=false}){
                    choices.forEach{item->
                        DropdownMenuItem(text={Text(l(if(item=="Favorite"&&favorite)"Unfavorite" else item))},
                            onClick={menu=false;currentAction(item)})
                    }
                }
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
    HorizontalDivider(color=colors.outlineVariant.copy(alpha=.4f))
    }
}
