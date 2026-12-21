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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import androidx.lifecycle.*
import androidx.lifecycle.compose.LocalLifecycleOwner
import coil.imageLoader
import coil.request.ImageRequest
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.*
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID
import kotlin.math.*

private fun storyText(c:Context,w:WeekReport,i:Int):Triple<String,String,String> {
    fun l(k:String)=MagicStrings.translate(c,k)
    val a=w.artists.firstOrNull();val tune=w.tracks.maxByOrNull{it.plays}
    fun form(n:Int,stem:String)=l("story."+stem+"."+when{n%10==1 && n%100!=11->"one";n%10 in 2..4 && n%100 !in 12..14->"few";else->"many"})
    val total=w.minutes
    return when(i){
        0->Triple(l("story.week"),total.toString(),form(total,"minutes"))
        1->Triple(l("story.artist"),a?.title?.ifBlank{null}?:l("Unknown artist"),"${((a?.seconds?:0.0)/60).roundToInt()} "+l("min")+"  ·  ${((a?.seconds?:0.0)*100/max(w.days.sum(),1.0)).roundToInt()}%")
        2->Triple(l("story.repeat"),tune?.title?:"—",(tune?.subtitle?:"")+"  ·  ${tune?.plays?:0} "+form(tune?.plays?:0,"plays"))
        3->Triple(l("story.day"),dayName(w.peakDay,true),l("story.dailyTime").replace("%@","${(w.days[w.peakDay]/60).roundToInt()} "+l("min")))
        else->Triple(interval(w.first),l("story.five"),"$total "+l("min")+"  ·  ${w.tracks.size} "+form(w.tracks.size,"tracks"))
    }
}
/** Fixed 1080×1920 export render; neither the profile nor viewer chrome can leak into an image. */
private fun renderPoster(ctx:Context,w:WeekReport,index:Int,a:Appearance,art:Bitmap?):Bitmap{
    val bitmap=Bitmap.createBitmap(1080,1920,Bitmap.Config.ARGB_8888);val c=Canvas(bitmap);c.scale(3f,3f)
    val p=Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG);val tone=if(a==Appearance.Spectrum)0xffdcf8a5.toInt()else 0xffff8098.toInt()
    c.drawColor(0xff09090c.toInt());val t=storyText(ctx,w,index)
    fun txt(s:String,y:Float,size:Float,bold:Boolean=false,max:Float=320f,left:Float?=null,color:Int=android.graphics.Color.WHITE){
        p.shader=null;p.color=color;p.typeface=Typeface.create("sans-serif",if(bold)Typeface.BOLD else Typeface.NORMAL);p.textSize=size
        val width=p.measureText(s).coerceAtLeast(.1f);if(width>max)p.textSize=size*max/width
        p.textAlign=if(left==null)Paint.Align.CENTER else Paint.Align.LEFT;c.drawText(s,left?:180f,y,p)
    }
    fun sleeve(x:Float,y:Float,size:Float,rotation:Float){
        c.save();c.rotate(rotation,x,y)
        val r=android.graphics.RectF(x-size/2,y-size/2,x+size/2,y+size/2)
        p.color=0xff252521.toInt()
        if(art!=null){val side=min(art.width,art.height);val xx=(art.width-side)/2;val yy=(art.height-side)/2;c.drawBitmap(art,android.graphics.Rect(xx,yy,xx+side,yy+side),r,p)}
        else{c.drawRoundRect(r,8f,8f,p);p.color=tone;c.drawCircle(x,y,size*.27f,p);p.color=0xff101010.toInt();c.drawCircle(x,y,size*.09f,p)}
        c.restore()
    }
    p.color=android.graphics.Color.WHITE;p.shader=android.graphics.LinearGradient(0f,0f,360f,640f,0xff463d45.toInt(),0xff07070a.toInt(),android.graphics.Shader.TileMode.CLAMP)
    c.drawRect(0f,0f,360f,640f,p);p.shader=null
    if(index!=4) txt(interval(w.first),45f,13f,true)
    when(index){
        0->{txt(t.first.uppercase(),114f,13f,true,color=tone);sleeve(198f,278f,179f,9f);sleeve(158f,290f,185f,if(a==Appearance.IOS18)0f else -9f);txt(t.second,475f,78f,true);txt(t.third,520f,17f,true)}
        1->{sleeve(180f,225f,320f,0f);txt(t.first.uppercase(),450f,13f,true,color=tone);txt(t.second,506f,46f,true);txt(t.third,551f,16f)}
        2->{txt(t.first.uppercase(),114f,13f,true,color=tone);sleeve(180f,282f,232f,-5f);txt(t.second,479f,44f,true);txt(t.third,520f,16f)}
        3->{txt(t.first.uppercase(),114f,13f,true,color=tone);txt(t.second,178f,40f,true);val max=w.days.maxOrNull()?.coerceAtLeast(1.0)?:1.0;w.days.forEachIndexed{i,v->p.color=if(i==w.peakDay)tone else 0xff7c7c75.toInt();val h=(v/max*160).toFloat();val x=24f+i*45f;c.drawRect(x,425f-h,x+34f,425f,p);txt(dayName(i),448f,10f,left=x,max=39f)};txt(t.third,492f,17f,true)}
        else->{txt(t.first,74f,14f,true,color=tone);txt(t.second,130f,40f,true);w.tracks.take(5).forEachIndexed{i,r->val y=205f+i*65;txt((i+1).toString(),y,19f,true,left=20f,color=tone);txt(r.title,y,20f,true,270f,51f);txt(r.subtitle,y+19f,13f,false,270f,51f)};txt(t.third,549f,17f,true)}
    }
    return bitmap
}
@Composable internal fun WeeklyStories(w:WeekReport,close:()->Unit){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val a=LocalAppearance.current
    var i by rememberSaveable{mutableIntStateOf(0)};var elapsed by remember{mutableLongStateOf(0)}
    var held by remember{mutableStateOf(false)};var paused by rememberSaveable{mutableStateOf(false)}
    val owner=LocalLifecycleOwner.current;var foreground by remember{mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
    DisposableEffect(owner){val l=LifecycleEventObserver{_,_->foreground=owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)};owner.lifecycle.addObserver(l);onDispose{owner.lifecycle.removeObserver(l)}}
    val library by LibraryStore.get(ctx).observeTracks().collectAsState(initial=emptyList())
    val art=when(i){1->library.firstOrNull{it.artist.equals(w.artists.firstOrNull()?.title,true)&&it.artworkUri!=null};2->library.firstOrNull{it.id==w.tracks.maxByOrNull{v->v.plays}?.id};else->library.firstOrNull{it.id==w.tracks.firstOrNull()?.id}}?.artworkUri
    var poster by remember{mutableStateOf<Bitmap?>(null)};var error by remember{mutableStateOf("")}
    LaunchedEffect(i,art,w,a){poster=null;val ix=i;poster=withContext(Dispatchers.IO){val cover=art?.let{u->ctx.imageLoader.execute(ImageRequest.Builder(ctx).data(u).allowHardware(false).size(900).build()).drawable?.toBitmap()};renderPoster(ctx,w,ix,a,cover)}}
    fun step(n:Int){val next=i+n;if(next>4)close()else{i=next.coerceAtLeast(0);elapsed=0}}
    LaunchedEffect(i,paused,held,foreground,poster){if(!paused&&!held&&foreground&&poster!=null){var prior=withFrameMillis{it};while(elapsed<6700){val now=withFrameMillis{it};elapsed+=(now-prior).coerceIn(0,180);prior=now};step(1)}}
    val save=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")){uri->val image=poster;if(uri!=null&&image!=null)scope.launch{runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openOutputStream(uri)).use{require(image.compress(Bitmap.CompressFormat.PNG,100,it))}}}.onSuccess{error="story.fileSaved"}.onFailure{error="story.fileError"}}}
    Dialog(onDismissRequest=close,properties=DialogProperties(usePlatformDefaultWidth=false)){
        Column(Modifier.fillMaxSize().background(Color(0xff08080b)).systemBarsPadding()){
            Row(Modifier.fillMaxWidth().padding(8.dp), horizontalArrangement=Arrangement.spacedBy(3.dp)){repeat(5){n->Box(Modifier.weight(1f).height(3.dp).background(Color.DarkGray)){Box(Modifier.fillMaxHeight().fillMaxWidth(if(n<i)1f else if(n==i)(elapsed/6700f).coerceIn(0f,1f)else 0f).background(Color.White))}}}
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){TextButtonCompat(if(paused)"▶" else "Ⅱ"){paused=!paused};TextButtonCompat("×  "+tr("story.close"),close)}
            Box(Modifier.weight(1f).fillMaxWidth().pointerInput(i){awaitEachGesture{val down=awaitFirstDown();held=true;val start=down.position;val stamp=down.uptimeMillis;var end=start;var up=stamp;do{val e=awaitPointerEvent();val change=e.changes.firstOrNull{it.id==down.id}?:break;end=change.position;up=change.uptimeMillis;change.consume();val still=change.pressed}while(still);held=false;val delta=end-start;when{delta.y>65.dp.toPx()&&abs(delta.x)<delta.y->close();abs(delta.x)>50.dp.toPx()->step(if(delta.x<0)1 else -1);up-stamp<300&&abs(delta.y)<20.dp.toPx()->step(if(start.x<size.width/2)-1 else 1)}}},contentAlignment=Alignment.Center){poster?.let{Image(it.asImageBitmap(),tr("story.page").replace("%lld",(i+1).toString()),Modifier.fillMaxSize(),contentScale=ContentScale.Fit)}}
            Row(horizontalArrangement=Arrangement.SpaceEvenly,modifier=Modifier.fillMaxWidth()){
                TextButtonCompat("‹"){step(-1)};TextButtonCompat(tr("story.share")){val b=poster?:return@TextButtonCompat;paused=true;scope.launch{
                    runCatching{val uri=withContext(Dispatchers.IO){val folder=File(ctx.cacheDir,"weekly-posters").apply{mkdirs()};folder.listFiles()?.filter{System.currentTimeMillis()-it.lastModified()>86400000}?.forEach{it.delete()};val f=File(folder,"${UUID.randomUUID()}.png");f.outputStream().use{require(b.compress(Bitmap.CompressFormat.PNG,100,it))};FileProvider.getUriForFile(ctx,ctx.packageName+".weeklyposters",f)};val send=Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);send.clipData=ClipData.newRawUri("Weekly recap",uri);ctx.startActivity(Intent.createChooser(send,null))}.onFailure{error="story.shareError"}
                }};TextButtonCompat(tr("story.download")){paused=true;save.launch("Weekly-${w.first}-${i+1}.png")};TextButtonCompat("›"){step(1)}
            };if(error.isNotEmpty())Hint(error)
        }
    }
}

