package dev.magictiles.android.settings
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.*
import android.graphics.pdf.PdfDocument
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import java.io.OutputStream

private fun window(c:Context):android.view.Window?{var current=c;while(current is ContextWrapper){if(current is Activity)return current.window;current=current.baseContext};return null}
@Composable internal fun RecoveryPage(codes:List<String>,username:String,finish:()->Unit){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope()
    var format by remember{mutableIntStateOf(1)};var ack by remember{mutableStateOf(false)};var message by remember{mutableStateOf("")}
    DisposableEffect(ctx){val w=window(ctx);val flag=WindowManager.LayoutParams.FLAG_SECURE;val already=w?.attributes?.flags?.and(flag)!=0
        w?.addFlags(flag);onDispose{if(!already)w?.clearFlags(flag)}}
    BackHandler{if(ack)finish()}
    val content="MAGIC TILES — RECOVERY CODES\n@$username\n\n"+codes.joinToString("\n")+"\n\nEach code works once. Keep these private.\n"
    fun write(out:OutputStream,f:Int){
        if(f==0){out.write(content.toByteArray());return}
        fun render(c:Canvas){c.drawColor(android.graphics.Color.WHITE);val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply{color=android.graphics.Color.BLACK;textSize=14f;typeface=Typeface.MONOSPACE}
            content.lines().forEachIndexed{i,v->c.drawText(v,36f,48f+i*22,paint)}}
        if(f==1){val doc=PdfDocument();try{val p=doc.startPage(PdfDocument.PageInfo.Builder(612,792,1).create());render(p.canvas);doc.finishPage(p);doc.writeTo(out)}finally{doc.close()}}
        else{val bmp=Bitmap.createBitmap(1224,900,Bitmap.Config.ARGB_8888);try{val c=Canvas(bmp);c.scale(2f,2f);render(c);check(bmp.compress(Bitmap.CompressFormat.PNG,100,out))}finally{bmp.recycle()}}
    }
    fun save(uri:android.net.Uri?,f:Int){if(uri!=null)scope.launch{try{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openOutputStream(uri)).use{write(it,f)}};message="Saved to Files"}catch(e:Exception){message="Could not save your file."}}}
    val txt=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")){save(it,0)}
    val pdf=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/pdf")){save(it,1)}
    val png=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")){save(it,2)}
    Column(Modifier.fillMaxSize().background(skin().base).verticalScroll(rememberScrollState()).padding(16.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
        Title("Recovery codes",28);Hint("Save your recovery codes now. Each code works only once.")
        codes.forEachIndexed{i,s->Title("%02d   %s".format(i+1,s),17)};Segments(listOf("TXT","PDF","PNG"),format,{format=it})
        Choice("Save recovery codes"){val launcher=when(format){0->txt;1->pdf;else->png};launcher.launch("Magic-Tiles-Recovery-"+username+"."+listOf("txt","pdf","png")[format])}
        if(message.isNotEmpty())Hint(message);Sw("I saved my recovery codes",ack){ack=it};Button(enabled=ack,onClick=finish){Text(tr("Done"))}
    }
}

