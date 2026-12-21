package dev.magictiles.android.wave

import android.media.*
import android.content.Context
import android.net.Uri
import android.os.SystemClock
import java.nio.ByteOrder
import kotlinx.coroutines.*

internal object WaveProbe{
    /** Read only an already staged, verified local file. No network acquisition for scoring. */
    suspend fun measure(c:Context,uri:Uri):List<Double>?=withContext(Dispatchers.IO){
        if(uri.scheme!="file")return@withContext null
        val ex=MediaExtractor();var decoder:MediaCodec?=null
        try{
            ex.setDataSource(c,uri,null)
            val index=(0 until ex.trackCount).firstOrNull{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true}?:return@withContext null
            val f=ex.getTrackFormat(index);val duration=f.getLong(MediaFormat.KEY_DURATION);if(duration !in 30_000_000L..480_000_000L)return@withContext null
            val mime=f.getString(MediaFormat.KEY_MIME)?:return@withContext null;ex.selectTrack(index)
            val codec=MediaCodec.createDecoderByType(mime);decoder=codec;codec.configure(f,null,null,0);codec.start()
            var rate=f.getInteger(MediaFormat.KEY_SAMPLE_RATE);var channels=f.getInteger(MediaFormat.KEY_CHANNEL_COUNT);var encoding=AudioFormat.ENCODING_PCM_16BIT
            var accumulator:WaveSpectrum?=null;val info=MediaCodec.BufferInfo();val deadline=SystemClock.elapsedRealtime()+5000L
            for(i in 0 until 18){
                ensureActive();if(SystemClock.elapsedRealtime()>=deadline)break
                val at=(duration-500_000L)*(2*i+1)/36;ex.seekTo(at,MediaExtractor.SEEK_TO_PREVIOUS_SYNC);codec.flush()
                val pcm=FloatArray(WaveSpectrum.n);var filled=0;var eof=false;var guard=0
                while(filled<pcm.size&&guard++<220&&SystemClock.elapsedRealtime()<deadline){
                    ensureActive()
                    if(!eof){val j=codec.dequeueInputBuffer(1200);if(j>=0){
                        val buf=codec.getInputBuffer(j)?:break;val n=ex.readSampleData(buf,0)
                        if(n<0){codec.queueInputBuffer(j,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);eof=true}
                        else{codec.queueInputBuffer(j,0,n,ex.sampleTime,0);ex.advance()}}}
                    val j=codec.dequeueOutputBuffer(info,1200)
                    if(j==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED){val out=codec.outputFormat
                        rate=out.getInteger(MediaFormat.KEY_SAMPLE_RATE);channels=out.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if(out.containsKey(MediaFormat.KEY_PCM_ENCODING))encoding=out.getInteger(MediaFormat.KEY_PCM_ENCODING)
                    } else if(j>=0){
                        val buffer=codec.getOutputBuffer(j)?.order(ByteOrder.nativeOrder())
                        val bytes=when(encoding){AudioFormat.ENCODING_PCM_16BIT->2;AudioFormat.ENCODING_PCM_FLOAT->4;else->return@withContext null}
                        if(channels !in 1..32||rate !in 8000..384000)return@withContext null
                        if(buffer!=null){val frames=info.size/(channels*bytes)
                            var frame=(((at-info.presentationTimeUs).coerceAtLeast(0)*rate)/1_000_000).coerceAtMost(frames.toLong()).toInt()
                            while(frame<frames&&filled<pcm.size){val pos=info.offset+frame*channels*bytes
                                pcm[filled++]=if(bytes==4)buffer.getFloat(pos)else buffer.getShort(pos)/32768f;frame++}}
                        val end=info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM!=0;codec.releaseOutputBuffer(j,false);if(end)break
                    }
                }
                if(filled==pcm.size){val acc=accumulator?:WaveSpectrum(rate).also{accumulator=it};acc.add(pcm)}
            }
            accumulator?.features()
        }catch(e:CancellationException){throw e}catch(_:Exception){null}finally{runCatching{decoder?.stop()};runCatching{decoder?.release()};ex.release()}
    }
}
