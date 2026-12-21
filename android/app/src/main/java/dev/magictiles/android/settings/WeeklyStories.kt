package dev.magictiles.android.settings
import android.content.*
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import androidx.lifecycle.*
import androidx.lifecycle.compose.LocalLifecycleOwner
import coil.imageLoader
import coil.request.ImageRequest
import dev.magictiles.android.model.*
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID
import kotlin.math.*

internal fun secondStoryCover(w:WeekReport):TopEntry? {
    val first=w.tracks.firstOrNull()?:return null
    return w.tracks.drop(1).firstOrNull{!it.album.equals(first.album,true)||!it.subtitle.equals(first.subtitle,true)}?:w.tracks.getOrNull(1)
}
internal fun repeatStoryTrack(w:WeekReport):TopEntry?=w.tracks.maxByOrNull{it.plays}

private fun storyText(c:Context,w:WeekReport,i:Int):Triple<String,String,String> {
    fun l(k:String)=MagicStrings.translate(c,k)
    val a=w.artists.firstOrNull();val tune=repeatStoryTrack(w)
    val ru=c.resources.configuration.locales[0].language=="ru"
    fun form(n:Int,stem:String)=l("story."+stem+"."+when{
        !ru -> if(n==1)"one"else "many"
        n%10==1 && n%100!=11 -> "one"
        n%10 in 2..4 && n%100 !in 12..14 -> "few"
        else -> "many"
    })
    fun time(minutes:Int):String {
        val hr=minutes/60;val min=minutes%60
        return if(hr>0)"$hr "+l("hr")+(if(min==0)"" else " $min "+l("min"))else "$min "+l("min")
    }
    fun format(key:String,vararg fields:Any)=String.format(c.resources.configuration.locales[0],l(key).replace("%@","%s").replace("%lld","%d"),*fields)
    val total=w.minutes
    return when(i){
        0->Triple(l("story.week"),total.toString(),form(total,"minutes"))
        1->Triple(l("story.artist"),a?.title?.ifBlank{null}?:l("Unknown artist"),format("story.shareOfWeek",time(a?.minutes?:0),(w.share(a?.seconds?:0.0)*100).roundToInt()))
        2->Triple(l("story.repeat"),tune?.title?:"—",(tune?.subtitle?:"")+"  ·  ${tune?.plays?:0} "+form(tune?.plays?:0,"plays"))
        3->Triple(l("story.day"),l(listOf("Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday")[w.peakDay]),format("story.dailyTime",time((w.days[w.peakDay]/60).roundToInt())))
        else->Triple(interval(w.first,c.resources.configuration.locales[0]),l("story.five"),time(total)+"  ·  ${w.tracks.size} "+form(w.tracks.size,"tracks"))
    }
}
/** Fixed 1080×1920 export render; neither the profile nor viewer chrome can leak into an image. */
internal fun renderPoster(ctx:Context,w:WeekReport,index:Int,a:Appearance,art:Bitmap?,back:Bitmap?=null,rows:Map<String,Bitmap> = emptyMap()):Bitmap {
    require(index in 0..4)
    val bitmap=Bitmap.createBitmap(1080,1920,Bitmap.Config.ARGB_8888);val c=Canvas(bitmap);c.scale(3f,3f)
    val p=Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    val hues=listOf(0xffedb5c9.toInt(),0xffdcf8a5.toInt(),0xffffd58c.toInt(),0xff9fe8cf.toInt())
    val tone=hues[(w.artists.firstOrNull()?.title.orEmpty().trim().lowercase(java.util.Locale.ROOT).hashCode() and Int.MAX_VALUE)%hues.size]
    c.drawColor(0xff09090c.toInt());val t=storyText(ctx,w,index)
    fun txt(s:String,y:Float,size:Float,bold:Boolean=false,max:Float=320f,left:Float?=null,color:Int=android.graphics.Color.WHITE){
        p.shader=null;p.color=color;p.typeface=Typeface.create("sans-serif",if(bold)Typeface.BOLD else Typeface.NORMAL);p.textSize=size
        val width=p.measureText(s).coerceAtLeast(.1f);if(width>max)p.textSize=size*max/width
        p.textAlign=if(left==null)Paint.Align.CENTER else Paint.Align.LEFT;c.drawText(s,left?:180f,y,p)
    }
    fun photo(b:Bitmap,r:android.graphics.RectF){
        val factor=max(r.width()/b.width,r.height()/b.height)
        val cropW=(r.width()/factor).toInt().coerceIn(1,b.width);val cropH=(r.height()/factor).toInt().coerceIn(1,b.height)
        val x=(b.width-cropW)/2;val y=(b.height-cropH)/2
        p.color=android.graphics.Color.WHITE;c.drawBitmap(b,android.graphics.Rect(x,y,x+cropW,y+cropH),r,p)
    }
    fun record(x:Float,y:Float,r:Float){
        p.color=0xff17171a.toInt();c.drawCircle(x,y,r,p)
        p.style=Paint.Style.STROKE;p.strokeWidth=.65f;p.color=0x44f9f9ee
        repeat(13){c.drawCircle(x,y,r*(.28f+it*.052f),p)}
        p.style=Paint.Style.FILL;p.color=tone;c.drawCircle(x,y,r*.25f,p);p.color=0xff17171a.toInt();c.drawCircle(x,y,r*.04f,p)
    }
    fun sleeve(b:Bitmap?,x:Float,y:Float,size:Float,rotation:Float){
        c.save();c.rotate(rotation,x,y)
        val r=android.graphics.RectF(x-size/2,y-size/2,x+size/2,y+size/2)
        p.color=0xff252521.toInt()
        val radius=if(a==Appearance.Spectrum)0f else if(a==Appearance.IOS18)7f else 16f
        val edge=android.graphics.Path().apply{addRoundRect(r,radius,radius,android.graphics.Path.Direction.CW)}
        c.clipPath(edge)
        if(b!=null)photo(b,r)
        else{c.drawRect(r,p);record(x,y,size*.27f)}
        c.restore()
    }
    p.color=android.graphics.Color.WHITE;p.shader=android.graphics.LinearGradient(0f,0f,360f,640f,0xff463d45.toInt(),0xff07070a.toInt(),android.graphics.Shader.TileMode.CLAMP)
    c.drawRect(0f,0f,360f,640f,p);p.shader=null
    if(index==1 && art!=null) {
        photo(art,android.graphics.RectF(0f,0f,360f,485f))
        p.shader=android.graphics.LinearGradient(0f,40f,0f,510f,intArrayOf(0x74000000,0x00000000,0xff09090c.toInt()),floatArrayOf(0f,.26f,1f),android.graphics.Shader.TileMode.CLAMP)
        c.drawRect(0f,0f,360f,640f,p);p.shader=null
    }
    if(index!=4) txt(interval(w.first,ctx.resources.configuration.locales[0]),45f,13f,true)
    when(index){
        0->{
            txt(t.first.uppercase(),114f,13f,true,color=tone)
            sleeve(back,206f,276f,174f,if(a==Appearance.IOS18)5f else 9f)
            if(a!=Appearance.IOS18)record(218f,270f,91f)
            sleeve(art,151f,280f,173f,if(a==Appearance.IOS18)0f else -9f)
            txt(t.second,475f,78f,true);txt(t.third,520f,17f,true)
        }
        1->{if(art==null)sleeve(null,180f,225f,300f,0f);txt(t.first.uppercase(),450f,13f,true,color=tone);txt(t.second,506f,46f,true);txt(t.third,551f,16f)}
        2->{txt(t.first.uppercase(),114f,13f,true,color=tone);sleeve(art,180f,282f,232f,-5f);txt(t.second,479f,44f,true);txt(t.third,520f,16f)}
        3->{
            txt(t.first.uppercase(),114f,13f,true,color=tone);txt(t.second,178f,40f,true)
            val max=w.days.maxOrNull()?.coerceAtLeast(1.0)?:1.0
            val days=listOf("Mon","Tue","Wed","Thu","Fri","Sat","Sun")
            w.days.forEachIndexed{i,v->
                p.color=if(i==w.peakDay)tone else 0xff7c7c75.toInt()
                val h=max(2f,(v/max*160).toFloat());val x=24f+i*45f
                c.drawRect(x,425f-h,x+34f,425f,p);txt(MagicStrings.translate(ctx,days[i]),448f,10f,left=x,max=39f)
            }
            txt(t.third,492f,17f,true)
            w.dayLeader(w.peakDay)?.let{txt(MagicStrings.translate(ctx,"story.leader").replace("%@",it.title),525f,14f)}
        }
        else->{
            txt(t.first,74f,14f,true,color=tone);txt(t.second,130f,40f,true)
            w.tracks.take(5).forEachIndexed{i,r->
                val y=205f+i*65
                txt((i+1).toString().padStart(2,'0'),y,15f,true,left=17f,color=tone)
                sleeve(rows[r.id],64f,y-1f,38f,0f)
                txt(r.title,y-1f,17f,true,166f,94f);txt(r.subtitle,y+17f,12f,false,166f,94f)
                txt("${r.minutes} "+MagicStrings.translate(ctx,"min"),y,12f,true,68f,277f,color=tone)
            }
            txt(t.third,549f,17f,true)
        }
    }
    return bitmap
}

private suspend fun gallerySave(ctx:Context,image:Bitmap,filename:String) = withContext(Dispatchers.IO) {
    check(android.os.Build.VERSION.SDK_INT>=29)
    val resolver=ctx.contentResolver
    val values=ContentValues().apply {
        put(android.provider.MediaStore.Images.Media.DISPLAY_NAME,filename)
        put(android.provider.MediaStore.Images.Media.MIME_TYPE,"image/png")
        put(android.provider.MediaStore.Images.Media.RELATIVE_PATH,"Pictures/Weekly Spectrum")
        put(android.provider.MediaStore.Images.Media.IS_PENDING,1)
    }
    val uri=checkNotNull(resolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,values))
    try {
        checkNotNull(resolver.openOutputStream(uri)).use{require(image.compress(Bitmap.CompressFormat.PNG,100,it))}
        values.clear();values.put(android.provider.MediaStore.Images.Media.IS_PENDING,0)
        check(resolver.update(uri,values,null,null)>0)
    } catch (e:Exception) {
        resolver.delete(uri,null,null)
        throw e
    }
}
@Composable internal fun WeeklyStories(w:WeekReport,artwork:Map<String,String>,motion:Boolean,close:()->Unit) {
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val a=LocalAppearance.current
    val frozenArt=remember(w){artwork.toMap()}
    var i by rememberSaveable{mutableIntStateOf(0)}
    var elapsed by rememberSaveable{mutableLongStateOf(0)}
    var held by remember{mutableStateOf(false)}
    var paused by rememberSaveable{mutableStateOf(false)}
    var preview by rememberSaveable{mutableStateOf(false)}
    var saved by rememberSaveable{mutableStateOf(false)}
    var busy by remember{mutableStateOf(false)}
    var error by rememberSaveable{mutableStateOf("")}
    var retry by remember{mutableIntStateOf(0)}
    val owner=LocalLifecycleOwner.current
    var foreground by remember{mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
    DisposableEffect(owner){val l=LifecycleEventObserver{_,_->foreground=owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)};owner.lifecycle.addObserver(l);onDispose{owner.lifecycle.removeObserver(l)}}
    var poster by remember{mutableStateOf<Bitmap?>(null)}
    LaunchedEffect(i,w,a,retry) {
        poster=null;error=""
        val ix=i
        try{
            poster=withContext(Dispatchers.IO) {
                suspend fun load(row:TopEntry?,size:Int=760,portrait:Boolean=false):Bitmap?{
                    val uri=row?.let{(if(portrait)frozenArt[artistArtKey(it.title)]else null)?:frozenArt[coverKey(it.artworkId)]}?:return null
                    // The preceding report only references artwork already present in the library.
                    // Do not fetch a new remote cover solely to generate a recap export.
                    if(android.net.Uri.parse(uri).scheme?.lowercase() in listOf("https","http"))return null
                    return ctx.imageLoader.execute(ImageRequest.Builder(ctx).data(uri).allowHardware(false).size(size).build()).drawable?.toBitmap()
                }
                val lead=when(ix){1->w.artists.firstOrNull();2->repeatStoryTrack(w);else->w.tracks.firstOrNull()}
                val rows=if(ix==4)w.tracks.take(5).mapNotNull{row->load(row,190)?.let{row.id to it}}.toMap()else emptyMap()
                renderPoster(ctx,w,ix,a,load(lead,portrait=ix==1),if(ix==0)load(secondStoryCover(w))else null,rows)
            }
        }catch(e:Exception){if(e is CancellationException)throw e;error="story.renderError"}
    }
    fun step(n:Int) {
        val next=i+n
        if(next>4)close()
        else if(next in 0..4){i=next;elapsed=0;saved=false}
    }
    LaunchedEffect(i,paused,held,foreground,poster,preview){
        if(!paused&&!held&&foreground&&poster!=null&&!preview){
            var prior=withFrameMillis{it}
            while(elapsed<6700){val tick=withFrameMillis{it};elapsed+=(tick-prior).coerceIn(0,180);prior=tick}
            step(1)
        }
    }
    val filename="Spectrum_${w.first}_%02d.png".format(i+1)
    val save=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")){uri->
        val image=poster
        if(uri!=null&&image!=null)scope.launch {
            runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openOutputStream(uri)).use{require(image.compress(Bitmap.CompressFormat.PNG,100,it))}}}
                .onSuccess{error="story.fileSaved"}.onFailure{error="story.fileError"}
        }
    }
    fun share() {
        val image=poster?:return
        scope.launch {
            runCatching {
                val uri=withContext(Dispatchers.IO){
                    val folder=File(ctx.cacheDir,"weekly-posters").apply{mkdirs()}
                    folder.listFiles()?.filter{it.isDirectory && System.currentTimeMillis()-it.lastModified()>86400000}?.forEach{it.deleteRecursively()}
                    val dir=File(folder,UUID.randomUUID().toString()).apply{mkdirs()}
                    val f=File(dir,filename)
                    f.outputStream().use{require(image.compress(Bitmap.CompressFormat.PNG,100,it))}
                    FileProvider.getUriForFile(ctx,ctx.packageName+".weeklyposters",f)
                }
                val send=Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                send.clipData=ClipData.newRawUri("Weekly recap",uri)
                ctx.startActivity(Intent.createChooser(send,null))
            }.onFailure{error="story.shareError"}
        }
    }
    val dismiss={if(preview){preview=false;error=""}else close()}
    Dialog(onDismissRequest=dismiss,properties=DialogProperties(usePlatformDefaultWidth=false)){
        Column(Modifier.fillMaxSize().background(Color(0xff08080b)).systemBarsPadding()) {
            if(preview) {
                Row(Modifier.fillMaxWidth().padding(horizontal=10.dp),horizontalArrangement=Arrangement.SpaceBetween,verticalAlignment=Alignment.CenterVertically){
                    Title("story.saveTitle")
                    TextButtonCompat("×  "+tr("story.return")){preview=false;error=""}
                }
            } else {
                Row(Modifier.fillMaxWidth().padding(8.dp), horizontalArrangement=Arrangement.spacedBy(3.dp)) {
                    repeat(5){n->Box(Modifier.weight(1f).height(3.dp).background(Color.DarkGray)){
                        Box(Modifier.fillMaxHeight().fillMaxWidth(if(n<i)1f else if(n==i)(elapsed/6700f).coerceIn(0f,1f)else 0f).background(Color.White))
                    }}
                }
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                    TextButtonCompat(if(paused)"▶  "+tr("story.resume") else "Ⅱ  "+tr("Pause")){paused=!paused}
                    TextButtonCompat("×  "+tr("story.close"),close)
                }
            }
            val label=weeklyFormat("story.page",i+1)+" · "+storyText(ctx,w,i).second
            val slide=if(preview)Modifier else Modifier.pointerInput(i){awaitEachGesture{
                val down=awaitFirstDown();held=true;val start=down.position;val stamp=down.uptimeMillis;var end=start;var up=stamp
                try { do{
                    val change=awaitPointerEvent().changes.firstOrNull{it.id==down.id}?:break
                    end=change.position;up=change.uptimeMillis;change.consume();val still=change.pressed
                }while(still) }finally{held=false}
                val delta=end-start
                when{delta.y>65.dp.toPx()&&abs(delta.x)<delta.y->close();abs(delta.x)>50.dp.toPx()->step(if(delta.x<0)1 else -1);up-stamp<300&&abs(delta.y)<20.dp.toPx()->step(if(start.x<size.width/2)-1 else 1)}
            }}
            Box(Modifier.weight(1f).fillMaxWidth().then(slide),contentAlignment=Alignment.Center) {
                val b=poster
                if(b!=null){
                    val entrance=if(preview||!motion)1f else (elapsed/410f).coerceIn(.24f,1f)
                    Image(b.asImageBitmap(),label,Modifier.fillMaxSize().graphicsLayer{alpha=entrance;translationY=(1f-entrance)*8.dp.toPx()},contentScale=ContentScale.Fit)
                }else if(error.isEmpty())CircularProgressIndicator()
                else TextButtonCompat(tr("story.retry")){retry++}
            }
            if(preview){
                if(error.isNotEmpty())Hint(error)
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly){
                    TextButton(enabled=poster!=null,onClick={share()}){Text(tr("story.share"))}
                    TextButton(enabled=poster!=null,onClick={save.launch(filename)}){Text(tr("story.download"))}
                }
                if(android.os.Build.VERSION.SDK_INT>=29)TextButton(modifier=Modifier.align(Alignment.CenterHorizontally),enabled=poster!=null&&!busy&&!saved,onClick={
                    val image=poster?:return@TextButton
                    busy=true;scope.launch{
                        try{gallerySave(ctx,image,filename);saved=true;error="story.saved"}
                        catch(e:Exception){if(e is CancellationException)throw e;error="story.saveError"}finally{busy=false}
                    }
                }){Text(tr(if(saved)"story.saved" else "story.photos"))}
            }else{
                Row(horizontalArrangement=Arrangement.SpaceEvenly,modifier=Modifier.fillMaxWidth()){
                    TextButton(enabled=i>0,onClick={step(-1)},modifier=Modifier.semantics{contentDescription=MagicStrings.translate(ctx,"story.back")}){Text("‹")}
                    TextButton(enabled=poster!=null,onClick={preview=true},modifier=Modifier.testTag("weekly.story.preview")){Text(tr("story.shareCurrent"))}
                    TextButton(onClick={step(1)},modifier=Modifier.semantics{contentDescription=MagicStrings.translate(ctx,"story.next")}){Text("›")}
                }
                if(error.isNotEmpty())Hint(error)
            }
        }
    }
}
