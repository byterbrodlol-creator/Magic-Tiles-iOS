package dev.magictiles.android.player

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.LruCache
import kotlinx.coroutines.*
import java.io.DataInputStream
import java.nio.ByteOrder
import kotlin.math.*

/** Decode only the last half-second and, when there is a known tempo, the first eight seconds. */
internal object FadeProbe {
    private val cache=LruCache<String,FadeEvidence>(32)
    suspend fun inspect(ctx:Context,uri:Uri,duration:Long):FadeEvidence=withContext(Dispatchers.IO){
        val key=uri.toString()+"#"+duration;cache.get(key)?.let{return@withContext it}
        ensureActive()
        val bpm=readTempo(ctx,uri)
        val tail=levels(ctx,uri,(duration-500).coerceAtLeast(0),duration,500).firstOrNull()
        val phase=if(bpm!=null)FadePlan.phase(levels(ctx,uri,0,minOf(8000,duration),10),bpm)else null
        FadeEvidence(tail?.let{20*log10(max(1e-6,it))},phase,bpm).also{cache.put(key,it)}
    }
    private fun readTempo(ctx:Context,uri:Uri):Double?=runCatching {
        ctx.contentResolver.openInputStream(uri)?.use {raw->
            val d=DataInputStream(raw.buffered());val h=ByteArray(10);d.readFully(h)
            if(String(h,0,3,Charsets.US_ASCII)!="ID3" || h[3].toInt() !in 3..4 || h[5].toInt() and 0xc0!=0)return@use null
            val v=h[3].toInt()
            fun sz(off:Int,sync:Boolean):Int{var n=0;for(i in off..off+3)n=(n shl if(sync)7 else 8) or (h[i].toInt() and if(sync)127 else 255);return n}
            var remain=sz(6,true).coerceIn(0,2_097_152)
            var tempo:Double?=null
            while(remain>=10){
                d.readFully(h);remain-=10;val n=sz(4,v==4)
                if(h[0]==0.toByte() || n !in 1..remain)break
                if(String(h,0,4,Charsets.US_ASCII)=="TBPM" && n in 2..40){
                    val b=ByteArray(n);d.readFully(b)
                    val enc=when(b[0].toInt()){1->Charsets.UTF_16;2->Charsets.UTF_16BE;3->Charsets.UTF_8;else->Charsets.ISO_8859_1}
                    tempo=String(b,1,n-1,enc).trim(' ','\u0000','\uFEFF').toDoubleOrNull()?.takeIf{it in 30.0..300.0};break
                }
                var left=n;while(left>0){val skip=d.skipBytes(left);if(skip<=0)return@use null;left-=skip};remain-=n
            };tempo
        }
    }.getOrNull()
    private suspend fun levels(ctx:Context,uri:Uri,from:Long,to:Long,step:Int):DoubleArray{
        if(to<=from)return doubleArrayOf()
        val size=ceil((to-from).toDouble()/step).toInt().coerceIn(1,800)
        val power=DoubleArray(size);val count=IntArray(size)
        val ex=MediaExtractor();var decoder:MediaCodec?=null
        try{
            ex.setDataSource(ctx,uri,null);val index=(0 until ex.trackCount).firstOrNull{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true} ?: return doubleArrayOf()
            ex.selectTrack(index);ex.seekTo(from*1000,MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val f=ex.getTrackFormat(index);val codec=MediaCodec.createDecoderByType(f.getString(MediaFormat.KEY_MIME) ?: return doubleArrayOf())
            decoder=codec;codec.configure(f,null,null,0);codec.start()
            var rate=f.getInteger(MediaFormat.KEY_SAMPLE_RATE);var channels=f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var floating=false;val info=MediaCodec.BufferInfo();var inputDone=false;var outputDone=false;var stalls=0
            while(!outputDone && stalls<300){
                currentCoroutineContext().ensureActive();var change=false
                if(!inputDone){val i=codec.dequeueInputBuffer(4_000);if(i>=0){
                    val buf=codec.getInputBuffer(i) ?: break
                    val n=if(ex.sampleTime>=to*1000)-1 else ex.readSampleData(buf,0)
                    if(n<0){codec.queueInputBuffer(i,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);inputDone=true}
                    else{codec.queueInputBuffer(i,0,n,ex.sampleTime,0);ex.advance()};change=true
                }}
                val out=codec.dequeueOutputBuffer(info,4_000)
                if(out==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED){
                    val o=codec.outputFormat;rate=o.getInteger(MediaFormat.KEY_SAMPLE_RATE);channels=o.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    floating=o.containsKey(MediaFormat.KEY_PCM_ENCODING)&&o.getInteger(MediaFormat.KEY_PCM_ENCODING)==AudioFormat.ENCODING_PCM_FLOAT
                } else if(out>=0){
                    val d=codec.getOutputBuffer(out)?.order(ByteOrder.nativeOrder());val bytes=if(floating)4 else 2
                    if(d!=null && channels in 1..8 && rate>0)for(frame in 0 until info.size/(bytes*channels) step 4){
                        val us=info.presentationTimeUs+frame*1_000_000L/rate
                        if(us<from*1000 || us>=to*1000)continue
                        val bin=((us-from*1000)/(step*1000L)).toInt().coerceIn(power.indices)
                        for(c in 0 until channels){
                            val offset=info.offset+(frame*channels+c)*bytes
                            val sample=if(floating)d.getFloat(offset).toDouble() else d.getShort(offset)/32768.0
                            if(sample.isFinite()){power[bin]+=sample*sample;count[bin]++}
                        }
                    }
                    outputDone=info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM!=0 || info.presentationTimeUs>=to*1000
                    codec.releaseOutputBuffer(out,false);change=true
                };stalls=if(change)0 else stalls+1
            }
            if(count.sum()==0)return doubleArrayOf()
            return DoubleArray(size){sqrt(power[it]/count[it].coerceAtLeast(1))}
        }catch(e:CancellationException){throw e}catch(_:Exception){return doubleArrayOf()}finally{runCatching{decoder?.stop()};runCatching{decoder?.release()};ex.release()}
    }
}
