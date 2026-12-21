package dev.magictiles.android.player

import java.io.*
import java.nio.charset.Charset
import java.util.Locale

/** Read metadata only. Never decode audio, never allocate by an unbounded tag length.
 * Large media payloads can be skipped only for a local file whose stream has a native seek. */
internal object EmbeddedLyricTags {
    private const val TEXT=512*1024
    private const val SCAN=8*1024*1024L
    private fun ByteArray.ascii(at:Int=0,n:Int=size-at)=String(this,at,n,Charsets.ISO_8859_1)
    private fun ByteArray.num(i:Int,n:Int,bits:Int=8):Long{var x=0L;for(k in i until i+n)x=(x shl bits) or (this[k].toInt() and ((1 shl bits)-1)).toLong();return x}
    private fun clean(s:String)=s.trim('\u0000','\uFEFF',' ','\r','\n','\t').take(12000)
    private class Reader(val data:DataInputStream,val fast:Boolean) {
        var pos=0L;var spent=0L
        fun get(n:Int):ByteArray {require(n in 0..TEXT && spent+n<=SCAN);return ByteArray(n).also{data.readFully(it);pos+=n;spent+=n}}
        fun skip(n:Long,media:Boolean=false){require(n>=0 && n<Long.MAX_VALUE-pos)
            if(!media || !fast){require(spent+n<=SCAN);spent+=n}
            var left=n;while(left>0){val k=data.skip(left);if(k<=0)throw EOFException();left-=k};pos+=n
        }
    }
    fun read(stream:InputStream,localSeek:Boolean=false):String=try{
        val b=stream.buffered();b.mark(12);val h=ByteArray(12);DataInputStream(b).readFully(h);b.reset()
        val r=Reader(DataInputStream(b),localSeek)
        clean(when{h.ascii(0,3)=="ID3"->id3(r);h.ascii(0,4)=="fLaC"->flac(r);h.ascii(0,4)=="OggS"->ogg(r)
            h.ascii(4,4)=="ftyp"->mp4(r,Long.MAX_VALUE,0,"");else->""})
    }catch(_:IOException){""}catch(_:IllegalArgumentException){""}catch(_:IndexOutOfBoundsException){""}
    private fun charset(code:Int):Charset?=when(code){0->Charsets.ISO_8859_1;1->Charsets.UTF_16;2->Charsets.UTF_16BE;3->Charsets.UTF_8;else->null}
    private fun term(b:ByteArray,start:Int,step:Int):Int{
        var i=start;while(i+step<=b.size){if(b[i]==0.toByte() && (step==1||b[i+1]==0.toByte()))return i;i+=step};return b.size
    }
    private fun id3(r:Reader):String{
        val h=r.get(10);val v=h[3].toInt();if(v !in 3..4 || h[5].toInt() and 0xc0!=0)return ""
        val end=r.pos+h.num(6,4,7).coerceAtMost(SCAN);var plain=""
        while(r.pos+10<=end){val f=r.get(10);val name=f.ascii(0,4);val n=f.num(4,4,if(v==4)7 else 8)
            if(f[0]==0.toByte() || n<=0 || n>end-r.pos)break
            if((name!="USLT" && name!="SYLT")||n !in 5..TEXT||f[9].toInt()!=0){r.skip(n);continue}
            val b=r.get(n.toInt());val set=charset(b[0].toInt())?:continue;val step=if(b[0].toInt() in 1..2)2 else 1
            if(name=="USLT"){val start=term(b,4,step)+step;if(start<b.size && plain.isEmpty())plain=clean(String(b,start,b.size-start,set));continue}
            if(b.size<7 || b[4].toInt()!=2 || b[5].toInt() !in 0..1)continue // media-frame units are not millisecond timestamps
            var i=term(b,6,step)+step;val out=StringBuilder()
            while(i<b.size && out.length<12000){val e=term(b,i,step);val stamp=e+step;if(stamp+4>b.size)break
                val at=b.num(stamp,4);val line=String(b,i,e-i,set).trim().replace(Regex("[\r\n]+")," ")
                if(line.isNotEmpty() && at<60_000L*1000){out.append(String.format(Locale.ROOT,"[%02d:%02d.%03d]",at/60000,at/1000%60,at%1000)).append(line).append('\n')}
                i=stamp+4
            }
            if(out.isNotEmpty())return out.toString()
        };return plain
    }
    private fun comments(b:ByteArray,offset:Int):String{
        var p=offset
        fun little():Int{require(p>=0 && p+4<=b.size);val x=(b[p].toInt() and 255) or ((b[p+1].toInt() and 255) shl 8) or ((b[p+2].toInt() and 255) shl 16) or (b[p+3].toInt() shl 24);p+=4;require(x>=0);return x}
        val vendor=little();require(vendor<=b.size-p);p+=vendor
        val count=little();require(count<=16384);var plain=""
        for(i in 0 until count){val n=little();require(n<=b.size-p);val tag=String(b,p,n,Charsets.UTF_8);p+=n
            val split=tag.indexOf('=');if(split<0)continue;val key=tag.substring(0,split).uppercase(Locale.ROOT)
            if(key=="SYNCEDLYRICS" || key=="LYRICS" && '[' in tag.substring(split+1))return tag.substring(split+1)
            if(plain.isEmpty() && key in setOf("LYRICS","UNSYNCEDLYRICS","UNSYNCED LYRICS"))plain=tag.substring(split+1)
        };return plain
    }
    private fun flac(r:Reader):String{
        r.skip(4);repeat(256){val h=r.get(4);val n=h.num(1,3)
            if((h[0].toInt() and 127)==4 && n<=TEXT)return comments(r.get(n.toInt()),0)
            r.skip(n);if(h[0]<0)return ""
        };return ""
    }
    private fun ogg(r:Reader):String{
        // Reassemble the comment packet across page boundaries rather than treating raw pages as strings.
        val packet=ByteArrayOutputStream();var serial:Long?=null
        repeat(128){val h=r.get(27);if(h.ascii(0,4)!="OggS"||h[4].toInt()!=0)return ""
            val id=h.num(14,4);if(serial==null)serial=id
            val laces=r.get(h[26].toInt() and 255)
            for(x in laces){val size=x.toInt() and 255;if(id!=serial){r.skip(size.toLong());continue}
                if(packet.size()+size>TEXT)return "";packet.write(r.get(size))
                if(size<255){val data=packet.toByteArray();packet.reset()
                    if(data.size>=8 && data.ascii(0,8)=="OpusTags")return comments(data,8)
                    if(data.size>=7 && data[0].toInt()==3 && data.ascii(1,6)=="vorbis")return comments(data,7)
                    if(data.size<7 || !(data[0].toInt()==1 && data.ascii(1,6)=="vorbis" || data.size>=8 && data.ascii(0,8)=="OpusHead"))return ""
                }
            }
        };return ""
    }
    private fun mp4(r:Reader,end:Long,depth:Int,parent:String):String{
        if(depth>6)return ""
        repeat(4096){
            if(end-r.pos<8)return "";val at=r.pos;val h=r.get(8);val tag=h.ascii(4,4)
            val hSize=h.num(0,4);val size=when(hSize){0L->if(end==Long.MAX_VALUE)return "" else end-at;1L->r.get(8).num(0,8);else->hSize}
            require(size>=r.pos-at && size<=end-at);val after=at+size
            when{
                tag=="data" && parent=="©lyr" && after-r.pos in 9L..TEXT.toLong()->{
                    val type=r.get(4).num(0,4);r.skip(4);val data=r.get((after-r.pos).toInt())
                    return when(type){2L->String(data,Charsets.UTF_16BE);0L,1L->String(data,Charsets.UTF_8);else->""}
                }
                (parent==""&&tag=="moov" || parent=="moov"&&tag in setOf("udta","meta") || parent=="udta"&&tag=="meta" || parent=="meta"&&tag=="ilst" || parent=="ilst"&&tag=="©lyr")->{
                    if(tag=="meta"){require(after-r.pos>=4);r.skip(4)}
                    val s=mp4(r,after,depth+1,tag);if(s.isNotBlank())return s
                }
            };r.skip(after-r.pos,depth==0 && tag=="mdat")
        };return ""
    }
}
