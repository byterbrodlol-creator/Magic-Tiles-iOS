package dev.magictiles.android.library

import android.content.Context
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.media.*
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.view.Surface
import android.view.TextureView
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.model.Track
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import kotlin.math.max

private const val LIMIT=24*1024*1024
internal data class MotionFiles(val jpeg:File,val movie:File)
internal suspend fun prepareMotion(context:Context,uri:Uri):MotionFiles{
    require(uri.scheme=="content" || uri.scheme=="file")
    val folder=mediaFolder(context);val source=File.createTempFile("motion-import-",".tmp",folder)
    val cover=File.createTempFile("custom-cover-",".jpg",folder);val clip=File.createTempFile("custom-motion-",".mp4",folder)
    try{
        val state=currentCoroutineContext()
        context.contentResolver.openInputStream(uri)?.use{input->source.outputStream().use{out->val buf=ByteArray(8192);var total=0
            while(true){state.ensureActive();val n=input.read(buf);if(n<0)break;total+=n;require(total<=LIMIT){"Maximum motion cover size: 24 MiB"};out.write(buf,0,n)}
        }}?:error("Cannot read the selected video")
        val header=FileInputStream(source).use{stream->val bytes=ByteArray(12);java.io.DataInputStream(stream).readFully(bytes);bytes}
        require(header.copyOfRange(4,8).contentEquals("ftyp".toByteArray())){"Choose an MP4 or MOV video"}
        val reader=MediaMetadataRetriever()
        try{
            FileInputStream(source).use{reader.setDataSource(it.fd)}
            fun m(k:Int)=reader.extractMetadata(k).orEmpty().toIntOrNull()?:0
            val duration=m(MediaMetadataRetriever.METADATA_KEY_DURATION)
            var w=m(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH);var h=m(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            val rotation=m(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
            if(rotation==90||rotation==270){val tmp=w;w=h;h=tmp}
            require(duration in 1..30000 && w in 1..4096 && h in 1..4096 && (w==h || 4*w==3*h)){"Choose a 1:1 or 3:4 video up to 30 seconds"}
            val bmp=if(android.os.Build.VERSION.SDK_INT>=27)reader.getScaledFrameAtTime(0,MediaMetadataRetriever.OPTION_CLOSEST_SYNC, max(1,w*720/max(w,h)),max(1,h*720/max(w,h)))
                    else reader.getFrameAtTime(0,MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            requireNotNull(bmp){"No video preview available"}
            try{cover.outputStream().use{check(bmp.compress(Bitmap.CompressFormat.JPEG,88,it))}}finally{bmp.recycle()}
            val extractor=MediaExtractor()
            try{
                FileInputStream(source).use{extractor.setDataSource(it.fd)}
                require(extractor.psshInfo.isNullOrEmpty()){"Protected artwork is unsupported"}
                val videos=(0 until extractor.trackCount).filter{extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/")==true}
                require(videos.size==1){"Choose a single video stream"}
                val input=videos.first();val format=extractor.getTrackFormat(input)
                require(format.getString(MediaFormat.KEY_MIME) in setOf("video/avc","video/hevc","video/mp4v-es")){"Unsupported video codec"}
                if(format.containsKey(MediaFormat.KEY_FRAME_RATE))require(format.getInteger(MediaFormat.KEY_FRAME_RATE) in 1..60){"Maximum frame rate: 60 fps"}
                extractor.selectTrack(input)
                val mux=MediaMuxer(clip.absolutePath,MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                try {
                    val out=mux.addTrack(format);mux.setOrientationHint(rotation);mux.start()
                    val data=ByteBuffer.allocateDirect(LIMIT);val info=MediaCodec.BufferInfo();var frames=0
                    while(true){state.ensureActive();data.clear();val n=extractor.readSampleData(data,0);if(n<0)break
                        require(extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED==0){"Protected artwork is unsupported"}
                        val flags=if(extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC!=0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                        info.set(0,n,extractor.sampleTime,flags);mux.writeSampleData(out,data,info);frames++;require(frames<=1810);extractor.advance()
                    }
                    require(frames>0&&frames<=kotlin.math.ceil(duration*60.0/1000).toInt()+1){"Maximum frame rate: 60 fps"}
                    mux.stop()
                }finally{mux.release()}
            }finally{extractor.release()}
        }finally{reader.release()}
        return MotionFiles(cover,clip)
    }catch(t:Throwable){cover.delete();clip.delete();throw t}finally{source.delete()}
}

/** Native temporary, silent video surface. Static artwork underneath is untouched if decoding fails. */
@Composable fun MotionArtwork(track:Track,modifier:Modifier=Modifier){
    val ctx=LocalContext.current;val owner=LocalLifecycleOwner.current
    val enabled=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)>0f &&
        !(ctx.getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode
    if(!enabled)return
    val store=remember(ctx){LibraryStore.get(ctx)}
    val path by remember(track.id,store){store.observeMotionCover(track.id)}.collectAsState(initial=null)
    var visible by remember(owner){mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
    DisposableEffect(owner){val obs=LifecycleEventObserver{_,_->visible=owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)}
        owner.lifecycle.addObserver(obs);onDispose{owner.lifecycle.removeObserver(obs)}}
    val clip=path
    if(!visible || clip==null)return
    key(clip){AndroidView(factory={context->MotionSurface(context,clip)},modifier=modifier,onRelease={it.stopVideo()})}
}
private class MotionSurface(context:Context,private val uri:String):TextureView(context),TextureView.SurfaceTextureListener {
    private var video:MediaPlayer?=null
    private var surface:Surface?=null
    init{isOpaque=false;isClickable=false;importantForAccessibility=IMPORTANT_FOR_ACCESSIBILITY_NO;surfaceTextureListener=this}
    fun stopVideo(){video?.let{it.setOnErrorListener(null);it.setOnPreparedListener(null);it.release()};video=null;surface?.release();surface=null}
    override fun onSurfaceTextureAvailable(texture:SurfaceTexture,w:Int,h:Int){
        stopVideo();val s=Surface(texture);surface=s
        val p=MediaPlayer();video=p
        try{
            val f=File(requireNotNull(Uri.parse(uri).path))
            FileInputStream(f).use{p.setDataSource(it.fd)}
            p.setSurface(s);p.setVolume(0f,0f);p.isLooping=true
            p.setOnPreparedListener{if(video===it){setTransform(null);fit(it.videoWidth,it.videoHeight);it.start()}}
            p.setOnErrorListener{_,_,_->stopVideo();true};p.prepareAsync()
        }catch(e:Exception){stopVideo()}
    }
    private fun fit(vw:Int,vh:Int){if(vw<=0||vh<=0||width==0||height==0)return
        val factor=max(width.toFloat()/vw,height.toFloat()/vh)
        val matrix=android.graphics.Matrix();matrix.setScale(vw*factor/width,vh*factor/height,width/2f,height/2f);setTransform(matrix)
    }
    override fun onSurfaceTextureDestroyed(surface:SurfaceTexture):Boolean{stopVideo();return true}
    override fun onSurfaceTextureUpdated(surface:SurfaceTexture){}
    override fun onSurfaceTextureSizeChanged(surface:SurfaceTexture,width:Int,height:Int){video?.let{runCatching{fit(it.videoWidth,it.videoHeight)}}}
}
