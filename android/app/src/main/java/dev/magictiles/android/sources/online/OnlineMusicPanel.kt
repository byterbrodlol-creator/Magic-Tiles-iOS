package dev.magictiles.android.sources.online

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.settings.tr
import dev.magictiles.android.sources.*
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
internal fun OnlineMusicPanel(onTelegram:(()->Unit)?=null,onArchiveQueue:((Track,Boolean)->Unit)?=null,
    onPlay:(List<Track>,Int)->Unit) {
    val ctx=LocalContext.current
    val ru=LocalConfiguration.current.locales[0].language=="ru"
    val scope=rememberCoroutineScope()
    val audius=remember{CatalogPageState<CatalogTrack>()}
    val archive=remember{CatalogPageState<ArchiveRelease>()}
    val catalog=remember{CatalogMedia.catalog}
    var tab by rememberSaveable{mutableIntStateOf(1)}
    var audiusQuery by rememberSaveable{mutableStateOf("")}
    var archiveQuery by rememberSaveable{mutableStateOf("")}
    var release by remember{mutableStateOf<ArchiveRelease?>(null)}
    val detailsCache=remember{mutableStateMapOf<String,List<CatalogTrack>>()}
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
    var retryImport by remember{mutableStateOf<CatalogImportRequest?>(null)}
    var transferTitle by remember{mutableStateOf("")}
    fun act(block:suspend ()->Unit){
        if(active)return
        active=true;progress=null;status="";retryImport=null;transferTitle=""
        transfer=scope.launch{
            try{block()}catch(e:CancellationException){status=lang(ru,"Cancelled","Отменено");throw e}
            catch(e:Exception){status=(e as? CatalogFailure)?.message?:lang(ru,"Audio could not be opened or saved.","Не удалось открыть или сохранить аудио.")}
            finally{active=false;progress=null}
        }
    }
    fun startImport(request:CatalogImportRequest){
        act{
            transferTitle=request.recording.title
            try {
                val song=request.complete({row->CatalogMedia.import(ctx,row){progress=it}},onArchiveQueue)
                status=when(request.placement){
                    CatalogImportPlacement.Library->lang(ru,"Saved to library: ${song.title}","Сохранено в медиатеку: ${song.title}")
                    CatalogImportPlacement.Queue->lang(ru,"Added to queue","Добавлено в очередь")
                    CatalogImportPlacement.Next->lang(ru,"Added to play next","Добавлено следующим")
                }
            }catch(e:CancellationException){retryImport=request;throw e}
            catch(e:Exception){retryImport=request;throw e}
        }
    }
    fun display(row:ArchiveRelease){
        val selected=++detailGeneration
        detailJob?.cancel();release=row;releaseFailure=null;releaseLoading=false;detailCancelled=false;recordings=emptyList()
        detailsCache[row.id]?.let{recordings=it;return}
        releaseLoading=true
        detailJob=scope.launch{
            try {
                val result=catalog.archiveTracks(row.id)
                if(detailGeneration==selected){recordings=result;detailsCache[row.id]=result}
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
        else if(tab==1){closeRelease();detailsCache.clear();archive.load(scope,archiveQuery,1,ArchiveRelease::id,catalog::archiveSearch)}
    }
    val current=release
    val accent=sourceAccent()
    val apple=LocalAppearance.current!=Appearance.Spectrum
    BackHandler(enabled=current!=null&&tab==1,onBack=::closeRelease)
    BackHandler(enabled=tab!=1){tab=1}
    Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(SourceGeometry.onlineGap.dp)){
        if(tab==1){
            SourceLabel(tr("Music source").uppercase(),10,color=Color.White.copy(alpha=.52f),weight=FontWeight.Black,tracking=1.3f)
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(SourceGeometry.providerGap.dp)){
                OnlineProviderTile(tr("Archive filter"),tr("Open music catalog"),SourceGlyph.RECORD,true,accent,Modifier.weight(1f)){}
                if(onTelegram!=null)OnlineProviderTile("Telegram",tr("Telegram online catalog"),SourceGlyph.PLANE,false,accent,Modifier.weight(1f),onTelegram)
            }
        }else SourcePress(onClick={tab=1}){Box(Modifier.heightIn(min=44.dp),contentAlignment=Alignment.CenterStart){
            SourceLabel("‹  "+lang(ru,"Archive","Архив"),13,color=accent,weight=FontWeight.SemiBold)
        }}
        if(active||status.isNotBlank()){
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(if(apple)14.dp else 0.dp)).background(SourceOfflineSurface)
                .heightIn(min=56.dp).padding(horizontal=8.dp),horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                    if(transferTitle.isNotBlank())SourceLabel(transferTitle,13,color=SourceOfflineText,weight=FontWeight.Bold,lines=1)
                    SourceLabel(status.ifBlank{lang(ru,"Downloading","Загрузка")},12,color=SourceOfflineText,lines=2)
                    if(active)SourceTransferRail(accent,progress)
                }
                if(active)OnlineTextAction(lang(ru,"Cancel transfer","Отменить"),accent){transfer?.cancel()}
                else retryImport?.let{attempt->OnlineTextAction(tr("Archive retry"),accent){startImport(attempt)}}
            }
        }
        if(tab==2){
            SourceLabel(lang(ru,"Listen through the official JioSaavn app or site. No in-app catalog, stream or download is available for this service.",
                "Откройте официальный сайт или приложение JioSaavn. Поиск, прослушивание и загрузка внутри Magic Tiles недоступны."),13,color=SourceOfflineMuted)
            OnlineTextAction(lang(ru,"Open official JioSaavn","Открыть JioSaavn"),accent){
                if(!ctx.visitCatalog("https://www.jiosaavn.com/"))status=lang(ru,"No browser available.","Не удалось открыть браузер.")
            }
            return@Column
        }
        val value=if(tab==0)audiusQuery else archiveQuery
        val label=if(tab==1)tr("Search track, artist or album") else lang(ru,"Track or artist","Трек или исполнитель")
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
            SourceField(value,{if(tab==0)audiusQuery=it.take(160) else archiveQuery=it.take(160)},label,
                Modifier.weight(1f),action={if(value.isNotBlank())search()},options=KeyboardOptions(imeAction=ImeAction.Search))
            val searchLabel=tr("Search")
            SourcePress(Modifier.semantics{contentDescription=searchLabel},enabled=value.isNotBlank(),onClick=::search){
                Box(Modifier.size(44.dp).clip(RoundedCornerShape(if(apple)22.dp else 0.dp)).background(accent),contentAlignment=Alignment.Center){
                    SourceIcon(SourceGlyph.SEARCH,sourceInk(accent))
                }
            }
        }
        LazyColumn(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(0.dp),contentPadding=PaddingValues(bottom=32.dp)){
            if(tab==0){
                if(audius.loading)item {
                    SourceTransferRail(accent,null)
                    OnlineTextAction(lang(ru,"Cancel Audius search","Отменить поиск Audius"),accent,onClick=audius::cancel)
                }
                audius.error?.let{failure->item{
                    SourceLabel(failure,12,color=SourceOfflineMuted)
                    OnlineTextAction(lang(ru,"Retry Audius","Повторить поиск Audius"),accent){
                        audius.load(scope,audius.loadedQuery,audius.next?:1,CatalogTrack::id,catalog::audiusSearch)
                    }
                }}
                if(audius.loaded&&audius.rows.isEmpty()&&audius.next==null)item{SourceLabel(lang(ru,"No matching Audius tracks.","В Audius ничего не найдено."),12,color=SourceOfflineMuted)}
                items(audius.rows,key=CatalogTrack::id){row->
                    OnlineRecordingRow(row,accent,active,{act{onPlay(listOf(CatalogMedia.play(ctx,row)),0)}},{importTrack=row},{open(it)})
                }
                if(!audius.loading&&audius.error==null)audius.next?.let{page->item{
                    OnlineTextAction(lang(ru,"More Audius tracks","Ещё треки Audius"),accent){
                        audius.load(scope,audius.loadedQuery,page,CatalogTrack::id,catalog::audiusSearch)
                    }
                }}
            }else{
                if(archive.loading)item{
                    SourceTransferRail(accent,null)
                    OnlineTextAction(lang(ru,"Cancel Internet Archive search","Отменить поиск Internet Archive"),accent,onClick=archive::cancel)
                }
                archive.error?.let{failure->item{
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        SourceLabel("Internet Archive · "+failure,12,Modifier.weight(1f),SourceOfflineMuted)
                        OnlineTextAction(tr("Archive retry"),accent){
                            archive.load(scope,archive.loadedQuery,archive.next?:1,ArchiveRelease::id,catalog::archiveSearch)
                        }
                    }
                }}
                if(archive.loaded&&archive.rows.isEmpty()&&archive.next==null)item{
                    SourceLabel("Internet Archive · "+tr("Online no results"),12,color=SourceOfflineMuted)
                }
                archive.rows.forEach{row->
                    val expanded=current?.id==row.id
                    item("release:"+row.id){
                        ArchiveReleaseRow(row,expanded,onClick={if(expanded)closeRelease() else display(row)})
                    }
                    if(expanded){
                        if(releaseLoading)item("busy:"+row.id){
                            Row(Modifier.fillMaxWidth().padding(10.dp),verticalAlignment=Alignment.CenterVertically){
                                CircularProgressIndicator(Modifier.size(20.dp),color=accent,strokeWidth=2.dp)
                                Spacer(Modifier.weight(1f))
                                OnlineTextAction(lang(ru,"Cancel release lookup","Отменить загрузку релиза"),accent,onClick=::cancelRelease)
                            }
                        }
                        if(detailCancelled)item("reload:"+row.id){
                            OnlineTextAction(lang(ru,"Load release","Загрузить релиз"),accent){display(row)}
                        }
                        if(releaseFailure!=null)item("error:"+row.id){
                            OnlineTextAction(tr("Archive retry"),accent){display(row)}
                        }
                        if(!releaseLoading&&!detailCancelled&&releaseFailure==null){
                            if(recordings.isEmpty())item("empty:"+row.id){
                                SourceLabel(tr("Archive no compatible files"),12,Modifier.padding(10.dp),SourceOfflineMuted)
                            }
                            items(recordings,key={"recording:"+row.id+":"+it.file}){
                                OnlineRecordingRow(it,accent,active,{act{onPlay(listOf(CatalogMedia.play(ctx,it)),0)}},{importTrack=it},{open(it)})
                            }
                            item("links:"+row.id){
                                val license=recordings.firstNotNullOfOrNull{it.rights.license}
                                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                                    OnlineTextAction(tr("Online open source"),accent){open(row.details)}
                                    Spacer(Modifier.weight(1f))
                                    if(license!=null)OnlineTextAction(tr("Archive license"),accent){open(license)}
                                }
                                val count=recordings.count{it.rights.importAudio}
                                if(count in 2..50)OnlineTextAction(lang(ru,"Save $count permitted recordings","Сохранить разрешённые записи ($count)"),accent,!active){confirmAlbum=true}
                            }
                        }
                    }
                }
                if(!archive.loading&&archive.error==null)archive.next?.let{page->item{
                    OnlineTextAction(tr("Archive more results"),accent){
                        archive.load(scope,archive.loadedQuery,page,ArchiveRelease::id,catalog::archiveSearch)
                    }
                }}
                // Additional Android connectors stay reachable without changing the shipped
                // two-choice online selector in the iOS reference.
                item("android-catalogs"){
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(14.dp)){
                        OnlineTextAction("Audius",accent){tab=0}
                        OnlineTextAction("JioSaavn",accent){tab=2}
                    }
                }
            }
        }
    }
    importTrack?.let{row->
        CatalogImportChoices(row,canQueue=onArchiveQueue!=null,onOpen=::open,onDismiss={importTrack=null}){
            importTrack=null
            startImport(CatalogImportRequest(row,it))
        }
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
@Composable internal fun CatalogImportChoices(row:CatalogTrack,canQueue:Boolean,onOpen:(HttpUrl?)->Unit,
    onDismiss:()->Unit,onChoice:(CatalogImportPlacement)->Unit){
    AlertDialog(onDismissRequest=onDismiss,title={Text(tr("Online import"))},text={
        Column(Modifier.verticalScroll(rememberScrollState())){
            Text(row.title)
            Text(tr("Online import permission"))
            row.rights.license?.let{TextButton(onClick={onOpen(it)}){Text(tr("Archive license"))}}
            if(row.rights.importAudio)for(placement in CatalogImportPlacement.entries){
                if(placement==CatalogImportPlacement.Library||
                    (row.provider==PublicCatalog.ARCHIVE&&canQueue)){
                    TextButton(onClick={onChoice(placement)},modifier=Modifier.fillMaxWidth().heightIn(min=44.dp)
                        .testTag("sources.import."+placement.name)){
                        Text(tr(placement.label))
                    }
                }
            }
        }
    },confirmButton={TextButton(onClick=onDismiss){Text(tr("Cancel"))}})
}
@Composable private fun OnlineTextAction(label:String,color:Color,enabled:Boolean=true,onClick:()->Unit){
    SourcePress(enabled=enabled,onClick=onClick){
        Box(Modifier.heightIn(min=44.dp),contentAlignment=Alignment.Center){
            SourceLabel(label,12,color=color.copy(alpha=if(enabled)1f else .45f),weight=FontWeight.SemiBold)
        }
    }
}
@Composable internal fun OnlineProviderTile(label:String,detail:String,icon:SourceGlyph,checked:Boolean,accent:Color,
    modifier:Modifier=Modifier,onClick:()->Unit){
    val apple=LocalAppearance.current!=Appearance.Spectrum
    val color=if(checked)accent else Color.White
    SourcePress(modifier.semantics{selected=checked},onClick=onClick){
        Row(Modifier.fillMaxWidth().heightIn(min=55.dp).clip(RoundedCornerShape(if(apple)16.dp else 0.dp))
            .background(if(checked)accent.copy(alpha=.15f) else SourceSurface).padding(horizontal=8.dp),
            horizontalArrangement=Arrangement.spacedBy(7.dp),verticalAlignment=Alignment.CenterVertically){
            SourceIcon(icon,color,20.dp)
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)){
                SourceLabel(label,13,color=color,weight=FontWeight.Bold,lines=1)
                SourceLabel(detail,10,color=color,lines=1)
            }
        }
    }
}
private fun Modifier.sourceBottomRule(alpha:Float)=drawBehind {
    val h=1.dp.toPx()
    drawRect(Color.White.copy(alpha=alpha),topLeft=Offset(0f,size.height-h),size=androidx.compose.ui.geometry.Size(size.width,h))
}
@Composable internal fun ArchiveReleaseRow(row:ArchiveRelease,expanded:Boolean,loadArtwork:Boolean=true,onClick:()->Unit){
    SourcePress(Modifier.fillMaxWidth().sourceBottomRule(.13f).semantics{selected=expanded},onClick=onClick){
        Row(Modifier.fillMaxWidth().heightIn(min=56.dp).testTag("sources.archive.release"),horizontalArrangement=Arrangement.spacedBy(8.dp),
            verticalAlignment=Alignment.CenterVertically){
            ArchivePoster(if(loadArtwork)row.artwork else null)
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)){
                SourceLabel(row.title,13,color=SourceOfflineText,weight=FontWeight.Bold,lines=1)
                SourceLabel(if(row.artist.isEmpty())"Internet Archive" else row.artist+" · Internet Archive",11,color=SourceOfflineMuted,lines=1)
            }
            Box(Modifier.size(44.dp),contentAlignment=Alignment.Center){
                SourceIcon(SourceGlyph.DOWN,SourceOfflineText,20.dp,Modifier.graphicsLayer{rotationZ=if(expanded)180f else 0f})
            }
        }
    }
}
@Composable private fun ArchivePoster(url:HttpUrl?){
    var bytes by remember(url){mutableStateOf<ByteArray?>(null)}
    LaunchedEffect(url){
        bytes=url?.let{CatalogMedia.poster(PublicCatalog.ARCHIVE,it)}
    }
    Box(Modifier.size(37.dp).clip( androidx.compose.ui.graphics.RectangleShape ).background(SourceSurface).testTag("sources.archive.art"),
        contentAlignment=Alignment.Center){
        val loaded=bytes
        if(loaded==null)SourceIcon(SourceGlyph.NOTE,SourceOfflineText,16.65.dp)
        else AsyncImage(model=loaded,contentDescription=null,modifier=Modifier.matchParentSize(),contentScale=ContentScale.Crop)
    }
}
@Composable internal fun OnlineRecordingRow(row:CatalogTrack,accent:Color,busy:Boolean,onPlay:()->Unit,onImport:()->Unit,onOpen:(HttpUrl?)->Unit){
    val sec=row.seconds.toInt().takeIf{it>0}
    val duration=sec?.let{"%d:%02d".format(java.util.Locale.ROOT,it/60,it%60)}.orEmpty()
    val format=row.file?.substringAfterLast('.')?.uppercase(java.util.Locale.ROOT).orEmpty()
    Row(Modifier.fillMaxWidth().sourceBottomRule(.08f).padding(start=14.dp).heightIn(min=52.dp).testTag("sources.archive.recording"),
        horizontalArrangement=Arrangement.spacedBy(5.dp),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            SourceLabel(row.title,13,color=SourceOfflineText,weight=FontWeight.SemiBold,lines=1)
            SourceLabel(listOf(row.artist,format,duration).filter{it.isNotEmpty()}.joinToString(" · "),11,color=SourceOfflineMuted,lines=1)
            if(row.rights.playback&&!row.rights.importAudio)SourceLabel(tr("Archive streaming only"),11,color=SourceOfflineMuted,lines=1)
            if(!row.rights.playback)SourceLabel(tr("Archive permission unverified"),11,color=SourceOfflineMuted,lines=1)
        }
        if(row.rights.playback){
            val play=tr("Play")
            SourcePress(Modifier.semantics{contentDescription=play},enabled=!busy,onClick=onPlay){
                Box(Modifier.size(44.dp).testTag("sources.archive.play"),contentAlignment=Alignment.Center){
                    SourceIcon(SourceGlyph.PLAY,SourceOfflineText.copy(alpha=if(busy).48f else 1f),20.dp,filled=true)
                }
            }
        }
        if(row.rights.importAudio){
            val save=tr("Online import")
            SourcePress(Modifier.semantics{contentDescription=save},enabled=!busy,onClick=onImport){
                Box(Modifier.size(44.dp).testTag("sources.archive.save"),contentAlignment=Alignment.Center){
                    SourceIcon(SourceGlyph.PLUS,SourceOfflineText.copy(alpha=if(busy).48f else 1f),18.dp)
                }
            }
        }
        if(row.provider==PublicCatalog.AUDIUS && row.details!=null)OnlineTextAction(tr("Online open source"),accent){onOpen(row.details)}
    }
}
