package dev.magictiles.android.player

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.LruCache
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.nio.ByteOrder

internal object LocalWaveform {
    private data class Key(val uri:String,val bins:Int)
    private val cache=object:LruCache<Key,FloatArray>(160*1024){
        override fun sizeOf(key:Key,value:FloatArray)=value.size*4+128
    }
    suspend fun load(context:Context,source:String,binCount:Int=96):FloatArray? = withContext(Dispatchers.IO){
        val bucket=Key(source,binCount.coerceIn(1,8192))
        cache.get(bucket)?.let { return@withContext it }
        val uri=Uri.parse(source)
        if(uri.scheme !in setOf("content","file","android.resource")) return@withContext null
        val ex=MediaExtractor()
        var decoder:MediaCodec?=null
        try {
            ex.setDataSource(context,uri,null)
            val index=(0 until ex.trackCount).firstOrNull{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true} ?: return@withContext null
            val format=ex.getTrackFormat(index)
            val duration=if(format.containsKey(MediaFormat.KEY_DURATION))format.getLong(MediaFormat.KEY_DURATION) else 0
            if(duration<=0L || duration>60L*60*1_000_000) return@withContext null
            ex.selectTrack(index)
            val codec=MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME) ?: return@withContext null)
            decoder=codec;codec.configure(format,null,null,0);codec.start()
            var channels=format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var rate=format.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(1)
            var encoding=AudioFormat.ENCODING_PCM_16BIT
            val info=MediaCodec.BufferInfo();val samples=WaveformAccumulator(duration,bucket.bins)
            var eosIn=false;var eosOut=false;var stalled=0
            while(!eosOut && stalled<1200){
                currentCoroutineContext().ensureActive()
                var progress=false
                if(!eosIn) {
                    val i=codec.dequeueInputBuffer(3_000)
                    if(i>=0){
                        val buf=codec.getInputBuffer(i) ?: break
                        val n=ex.readSampleData(buf,0)
                        if(n<0){codec.queueInputBuffer(i,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);eosIn=true}
                        else {codec.queueInputBuffer(i,0,n,ex.sampleTime,0);ex.advance()}
                        progress=true
                    }
                }
                val out=codec.dequeueOutputBuffer(info,3_000)
                if(out==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f=codec.outputFormat
                    channels=f.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1);rate=f.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(1)
                    if(f.containsKey(MediaFormat.KEY_PCM_ENCODING))encoding=f.getInteger(MediaFormat.KEY_PCM_ENCODING)
                } else if(out>=0){
                    try {
                        val data=codec.getOutputBuffer(out)?.order(ByteOrder.nativeOrder())
                        if(data!=null && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG==0) {
                            if(channels !in 1..32 || rate !in 8000..384000)return@withContext null
                            val bytes=when(encoding){
                                AudioFormat.ENCODING_PCM_8BIT->1
                                AudioFormat.ENCODING_PCM_16BIT->2
                                21->3 // PCM24 packed, runtime may report it on Android 12+
                                AudioFormat.ENCODING_PCM_FLOAT,22->4
                                else->return@withContext null
                            }
                            require(info.offset>=0 && info.size>=0 && info.offset<=data.limit()-info.size)
                            val frames=info.size/(channels*bytes)
                            for(frame in 0 until frames step 8) {
                                val time=info.presentationTimeUs+frame*1_000_000L/rate
                                val start=info.offset+frame*channels*bytes
                                for(c in 0 until channels){
                                    val at=start+c*bytes
                                    val v=when(encoding){
                                        AudioFormat.ENCODING_PCM_FLOAT->data.getFloat(at).toDouble()
                                        AudioFormat.ENCODING_PCM_8BIT->((data.get(at).toInt() and 255)-128)/128.0
                                        21->{val lo=data.get(at).toInt() and 255;val mid=data.get(at+1).toInt() and 255;val hi=data.get(at+2).toInt()
                                            ((hi shl 16) or (mid shl 8) or lo)/8388608.0}
                                        22->data.getInt(at)/2147483648.0
                                        else->data.getShort(at)/32768.0
                                    }
                                    samples.sample(time,v)
                                }
                            }
                        }
                        eosOut=(info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0
                    } finally {codec.releaseOutputBuffer(out,false)}
                    progress=true
                }
                stalled=if(progress)0 else stalled+1
            }
            if(!eosOut)return@withContext null
            samples.finish()?.also{cache.put(bucket,it)}
        } catch(e:CancellationException){throw e} catch(_:Exception){null} finally {runCatching{decoder?.stop()};runCatching{decoder?.release()};ex.release()}
    }
}
