package dev.magictiles.android.sources.online

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Track
import coil.compose.AsyncImage
import kotlinx.coroutines.*
import okhttp3.HttpUrl

private fun lang(ru:Boolean,en:String,russian:String)=if(ru)russian else en
private fun Context.visitCatalog(url:String):Boolean = runCatching{
    startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}.isSuccess

@Stable private class CatalogPageState<T> {
    var rows by mutableStateOf<List<T>>(emptyList())
    var loadedQuery by mutableStateOf("")
    var next by mutableStateOf<Int?>(null)
    var error by mutableStateOf<String?>(null)
    var loading by mutableStateOf(false)
    var loaded by mutableStateOf(false)
    var generation=0L
    var job:Job?=null
    fun cancel(){generation++;job?.cancel();job=null;loading=false}
    fun load(scope:CoroutineScope,query:String,page:Int,key:(T)->String,fetch:suspend(String,Int)->SearchPage<T>){
        val id=++generation
        job?.cancel();loading=true;error=null
        if(page==1){rows=emptyList();next=null;loadedQuery=query;loaded=false}
        job=scope.launch{
            try {
                val result=fetch(query,page)
                if(generation==id){
                    val update=CatalogPaging.merge(rows,result,page,key)
                    rows=update.items
                    next=update.next
                    loaded=true
                }
            }catch(e:CancellationException){throw e}
            catch(e:Exception){if(generation==id)error=(e as? CatalogFailure)?.message ?: "Could not reach this provider."}
            finally{if(generation==id)loading=false}
        }
    }
}

@Composable
internal fun OnlineMusicPanel(onPlay:(List<Track>,Int)->Unit) {
    val ctx=LocalContext.current
    val ru=LocalConfiguration.current.locales[0].language=="ru"
    val scope=rememberCoroutineScope()
    val audius=remember{CatalogPageState<CatalogTrack>()}
    val archive=remember{CatalogPageState<ArchiveRelease>()}
    val catalog=remember{CatalogMedia.catalog}
    var tab by rememberSaveable{mutableIntStateOf(0)}
    var audiusQuery by rememberSaveable{mutableStateOf("")}
    var archiveQuery by rememberSaveable{mutableStateOf("")}
    var release by remember{mutableStateOf<ArchiveRelease?>(null)}
    var recordings by remember{mutableStateOf<List<CatalogTrack>>(emptyList())}
    var releaseLoading by remember{mutableStateOf(false)}
    var releaseFailure by remember{mutableStateOf<String?>(null)}
    var detailJob by remember{mutableStateOf<Job?>(null)}
    var detailGeneration by remember{mutableLongStateOf(0L)}
    var detailCancelled by remember{mutableStateOf(false)}
    var transfer by remember{mutableStateOf<Job?>(null)}
    var active by remember{mutableStateOf(false)}
    var progress by remember{mutableStateOf<Float?>(null)}
    var status by remember{mutableStateOf("")}
    var importTrack by remember{mutableStateOf<CatalogTrack?>(null)}
    var confirmAlbum by remember{mutableStateOf(false)}
    val animated=animateFloatAsState(progress?:0f,label="catalog download")
    fun act(block:suspend ()->Unit){
        if(active)return
        active=true;progress=null;status=""
        transfer=scope.launch{
            try{block()}catch(e:CancellationException){status=lang(ru,"Cancelled","Отменено");throw e}
            catch(e:Exception){status=(e as? CatalogFailure)?.message?:lang(ru,"Audio could not be opened or saved.","Не удалось открыть или сохранить аудио.")}
            finally{active=false;progress=null}
        }
    }
    fun display(row:ArchiveRelease){
        val selected=++detailGeneration
        detailJob?.cancel();release=row;releaseFailure=null;releaseLoading=true;detailCancelled=false;recordings=emptyList()
        detailJob=scope.launch{
            try {
                val result=catalog.archiveTracks(row.id)
                if(detailGeneration==selected)recordings=result
            } catch(e:CancellationException){throw e}
            catch(e:Exception){if(detailGeneration==selected)releaseFailure=(e as? CatalogFailure)?.message?:lang(ru,"Could not open this release.","Не удалось открыть релиз.")}
            finally{if(detailGeneration==selected)releaseLoading=false}
        }
    }
    fun cancelRelease(){detailGeneration++;detailJob?.cancel();detailJob=null;releaseLoading=false;detailCancelled=true}
    fun closeRelease(){cancelRelease();release=null;recordings=emptyList();releaseFailure=null;detailCancelled=false}
    fun open(url:HttpUrl?){
        if(url!=null&&!ctx.visitCatalog(url.toString()))status=lang(ru,"No browser available.","Не удалось открыть браузер.")
    }
    fun search(){
        if(tab==0)audius.load(scope,audiusQuery,1,CatalogTrack::id,catalog::audiusSearch)
        else if(tab==1){closeRelease();archive.load(scope,archiveQuery,1,ArchiveRelease::id,catalog::archiveSearch)}
    }
    val current=release
    BackHandler(enabled=current!=null&&tab==1,onBack=::closeRelease)
    Column(Modifier.fillMaxSize()){
        TabRow(selectedTabIndex=tab){
            listOf("Audius","Internet Archive","JioSaavn").forEachIndexed{i,name->Tab(selected=tab==i,onClick={tab=i},text={Text(name,maxLines=1)})}
        }
        if(active) {
            if(progress==null)LinearProgressIndicator(Modifier.fillMaxWidth())else LinearProgressIndicator(progress={animated.value},Modifier.fillMaxWidth())
            TextButton(onClick={transfer?.cancel()}){Text(lang(ru,"Cancel transfer","Отменить загрузку"))}
        }
        if(status.isNotBlank())Text(status,style=MaterialTheme.typography.bodySmall,modifier=Modifier.padding(vertical=4.dp))
        if(tab==2){
            Text(lang(ru,"Listen through the official JioSaavn app or site. No in-app catalog, stream or download is available for this service.",
                "Откройте официальный сайт или приложение JioSaavn. Поиск, прослушивание и загрузка внутри Magic Tiles недоступны."),modifier=Modifier.padding(vertical=16.dp))
            Button(onClick={if(!ctx.visitCatalog("https://www.jiosaavn.com/"))status=lang(ru,"No browser available.","Не удалось открыть браузер.")}){
                Text(lang(ru,"Open official JioSaavn","Открыть JioSaavn"))
            }
            return@Column
        }
        if(tab==0||current==null) {
            val value=if(tab==0)audiusQuery else archiveQuery
            Row(Modifier.fillMaxWidth().padding(vertical=8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                OutlinedTextField(value,{if(tab==0)audiusQuery=it.take(160) else archiveQuery=it.take(160)},
                    modifier=Modifier.weight(1f),label={Text(lang(ru,"Track or artist","Трек или исполнитель"))},singleLine=true,
                    keyboardOptions=KeyboardOptions(imeAction=ImeAction.Search),keyboardActions=KeyboardActions(onSearch={if(value.isNotBlank())search()}))
                TextButton(enabled=value.isNotBlank(),onClick=::search){Text(lang(ru,"Search","Найти"))}
            }
        }
        LazyColumn(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(8.dp),contentPadding=PaddingValues(bottom=32.dp)){
            when {
                tab==0->{
                    if(audius.loading)item {
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                        TextButton(onClick=audius::cancel){Text(lang(ru,"Cancel Audius search","Отменить поиск Audius"))}
                    }
                    audius.error?.let{failure->item{Text(failure);TextButton(onClick={audius.load(scope,audius.loadedQuery,audius.next?:1,CatalogTrack::id,catalog::audiusSearch)}){
                        Text(lang(ru,"Retry Audius","Повторить поиск Audius"))
                    }}}
                    if(audius.loaded && audius.rows.isEmpty()&&audius.next==null)item{Text(lang(ru,"No matching Audius tracks.","В Audius ничего не найдено."))}
                    items(audius.rows,key=CatalogTrack::id){row->TrackCard(row,ru,active,{act{onPlay(listOf(CatalogMedia.play(ctx,row)),0)}},{importTrack=row},{open(it)})}
                    if(!audius.loading && audius.error==null)audius.next?.let{page->item{TextButton(onClick={audius.load(scope,audius.loadedQuery,page,CatalogTrack::id,catalog::audiusSearch)}){
                        Text(lang(ru,"More Audius tracks","Ещё треки Audius"))
                    }}}
                }
                current==null->{
                    if(archive.loading)item {
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                        TextButton(onClick=archive::cancel){Text(lang(ru,"Cancel Internet Archive search","Отменить поиск Internet Archive"))}
                    }
                    archive.error?.let{failure->item{Text(failure);TextButton(onClick={archive.load(scope,archive.loadedQuery,archive.next?:1,ArchiveRelease::id,catalog::archiveSearch)}){
                        Text(lang(ru,"Retry Internet Archive","Повторить поиск Internet Archive"))
                    }}}
                    if(archive.loaded&&archive.rows.isEmpty()&&archive.next==null)item{Text(lang(ru,"No matching archive releases.","В архиве ничего не найдено."))}
                    items(archive.rows,key=ArchiveRelease::id){row->OutlinedCard(onClick={display(row)},modifier=Modifier.fillMaxWidth()){
                        Row(Modifier.padding(12.dp),horizontalArrangement=Arrangement.spacedBy(10.dp)){
                            CatalogPoster(PublicCatalog.ARCHIVE,row.artwork)
                            Column {Text(row.title,maxLines=2,overflow=TextOverflow.Ellipsis)
                                if(row.artist.isNotBlank())Text(row.artist,style=MaterialTheme.typography.bodySmall)}
                        }
                    }}
                    if(!archive.loading&&archive.error==null)archive.next?.let{page->item{
                        TextButton(onClick={archive.load(scope,archive.loadedQuery,page,ArchiveRelease::id,catalog::archiveSearch)}){
                            Text(lang(ru,"More releases","Ещё релизы"))
                        }
                    }}
                }
                else->{
                    item{
                        TextButton(onClick=::closeRelease){Text(lang(ru,"Back to results","К результатам"))}
                        Text(current.title,style=MaterialTheme.typography.titleLarge)
                        TextButton(onClick={open(current.details)}){Text(lang(ru,"Open official release","Открыть страницу релиза"))}
                        val count=recordings.count{it.rights.importAudio}
                        if(count in 2..50)OutlinedButton(enabled=!active,onClick={confirmAlbum=true}){
                            Text(lang(ru,"Save $count permitted recordings","Сохранить разрешённые записи ($count)"))
                        }
                    }
                    if(releaseLoading)item {
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                        TextButton(onClick=::cancelRelease){Text(lang(ru,"Cancel release lookup","Отменить загрузку релиза"))}
                    }
                    if(detailCancelled)item{TextButton(onClick={display(current)}){Text(lang(ru,"Load release","Загрузить релиз"))}}
                    releaseFailure?.let{failure->item{Text(failure);TextButton(onClick={display(current)}){Text(lang(ru,"Retry release","Повторить загрузку релиза"))}}}
                    if(!releaseLoading&&!detailCancelled&&releaseFailure==null&&recordings.isEmpty())item{Text(lang(ru,"No public audio was listed; use the official release page.",
                        "Открытых аудиофайлов не найдено. Проверьте страницу релиза."))}
                    items(recordings,key={it.file?:it.id}){row->TrackCard(row,ru,active,{act{onPlay(listOf(CatalogMedia.play(ctx,row)),0)}},{importTrack=row},{open(it)})}
                }
            }
        }
    }
    importTrack?.let{row->
        AlertDialog(onDismissRequest={importTrack=null},title={Text(lang(ru,"Save permitted audio?","Сохранить аудио?"))},text={Column{
            Text(row.title)
            Text(lang(ru,"This saves a local copy for listening. The publisher's terms still apply.",
                "Будет сохранена локальная копия для прослушивания. Условия правообладателя действуют."))
            row.rights.license?.let{TextButton(onClick={open(it)}){Text(lang(ru,"Read license","Условия лицензии"))}}
        }},confirmButton={TextButton(onClick={importTrack=null;act{
            val song=CatalogMedia.import(ctx,row){progress=it}
            status=lang(ru,"Saved to library: ${song.title}","Сохранено в медиатеку: ${song.title}")
        }}){Text(lang(ru,"Save","Сохранить"))}},dismissButton={TextButton(onClick={importTrack=null}){Text(lang(ru,"Cancel","Отмена"))}})
    }
    if(confirmAlbum&&current!=null){
        val offered=recordings.filter{it.rights.importAudio}
        AlertDialog(onDismissRequest={confirmAlbum=false},title={Text(lang(ru,"Save public recordings?","Сохранить открытые записи?"))},
            text={Text(lang(ru,"Only recordings with compatible reuse rights will be saved. If interrupted, completed imports stay in the library.",
                "Будут сохранены только записи с совместимыми правами. Если прервать загрузку, готовые записи останутся в медиатеке."))},
            confirmButton={TextButton(onClick={confirmAlbum=false;act{
                val count=CatalogMedia.importAlbum(ctx,current,offered){i,n,f->
                    status=lang(ru,"Saving ${i+1} of $n","Сохраняется ${i+1} из $n")
                    progress=f?.let{(i+it)/n}
                }
                status=lang(ru,"Saved $count recordings","Сохранено записей: $count")
            }}){Text(lang(ru,"Save","Сохранить"))}},
            dismissButton={TextButton(onClick={confirmAlbum=false}){Text(lang(ru,"Cancel","Отмена"))}})
    }
}
@Composable private fun CatalogPoster(provider:PublicCatalog,url:HttpUrl?){
    var bytes by remember(provider, url) { mutableStateOf<ByteArray?>(null) }
    LaunchedEffect(provider, url) {
        bytes = url?.let { CatalogMedia.poster(provider, it) }
    }
    bytes?.let{AsyncImage(model=it,contentDescription=null,modifier=Modifier.size(42.dp).clip(RoundedCornerShape(8.dp)),contentScale=ContentScale.Crop)}
}
@OptIn(ExperimentalLayoutApi::class)
@Composable private fun TrackCard(row:CatalogTrack,ru:Boolean,busy:Boolean,onPlay:()->Unit,onImport:()->Unit,onOpen:(HttpUrl?)->Unit){
    OutlinedCard(Modifier.fillMaxWidth()){
        Column(Modifier.padding(horizontal=12.dp,vertical=8.dp)){
            Row(horizontalArrangement=Arrangement.spacedBy(10.dp)){
                CatalogPoster(row.provider,row.artwork)
                Column{
                    Text(row.title,maxLines=2,overflow=TextOverflow.Ellipsis)
                    if(row.artist.isNotBlank())Text(row.artist,style=MaterialTheme.typography.bodySmall,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
            }
            if(!row.rights.playback&&!row.rights.importAudio)Text(lang(ru,"Listen on the official page","Слушать на официальном сайте"),style=MaterialTheme.typography.bodySmall)
            FlowRow(horizontalArrangement=Arrangement.spacedBy(3.dp)){
                if(row.rights.playback)TextButton(onClick=onPlay,enabled=!busy){Text(lang(ru,"Play","Играть"))}
                if(row.rights.importAudio)TextButton(onClick=onImport,enabled=!busy){Text(lang(ru,"Save","Сохранить"))}
                if(row.details!=null)TextButton(onClick={onOpen(row.details)}){Text(lang(ru,"Source","Источник"))}
                if(row.rights.license!=null)TextButton(onClick={onOpen(row.rights.license)}){Text(lang(ru,"License","Лицензия"))}
            }
        }
    }
}
