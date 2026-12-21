package dev.magictiles.android.settings
import java.io.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.time.Instant
import java.util.zip.CRC32
import org.json.JSONObject

/** iOS's fixed, STORED ZIP32 envelope; no output path ever comes from the archive. */
internal object HistoryArchive {
    private const val DB="SpectrumStatistics.sqlite"
    private const val META="metadata.json"
    private const val LIMIT=2L*1024*1024*1024
    private fun ByteArrayOutputStream.u16(n:Long){write(n.toInt());write((n ushr 8).toInt())}
    private fun ByteArrayOutputStream.u32(n:Long){u16(n);u16(n ushr 16)}
    private data class Entry(val name:String,val size:Long,val crc:Long) {
        fun local()=ByteArrayOutputStream().apply{
            u32(0x04034b50);u16(20);u16(0);u16(0);u16(0);u16(0x21);u32(crc);u32(size);u32(size);u16(name.length.toLong());u16(0);write(name.toByteArray())
        }.toByteArray()
        fun central(offset:Long)=ByteArrayOutputStream().apply{
            u32(0x02014b50);u16(20);write(local(),4,26);write(ByteArray(10));u32(offset);write(name.toByteArray())
        }.toByteArray()
    }
    private fun tail(m:Entry,d:Entry):ByteArray {
        val offset=m.local().size.toLong()+m.size
        val directory=m.central(0)+d.central(offset)
        return ByteArrayOutputStream().apply {
            write(directory);u32(0x06054b50);u32(0);u16(2);u16(2);u32(directory.size.toLong());u32(offset+d.local().size+d.size);u16(0)
        }.toByteArray()
    }
    private fun exact(input:InputStream,n:Int)=ByteArray(n).also{DataInputStream(input).readFully(it)}
    private fun transfer(input:InputStream,n:Long,output:OutputStream?=null):Pair<String,Long>{
        val hash=MessageDigest.getInstance("SHA-256");val crc=CRC32();val buf=ByteArray(65536)
        var left=n
        while(left>0){val count=input.read(buf,0,minOf(buf.size.toLong(),left).toInt());require(count>0){"Incomplete archive"};crc.update(buf,0,count);hash.update(buf,0,count);output?.write(buf,0,count);left-=count}
        return hash.digest().hex to crc.value
    }
    fun write(file:File,out:OutputStream) {
        val n=file.length();require(n in 1..LIMIT)
        val (sha,crc)=file.inputStream().buffered().use{transfer(it,n)}
        val metadata=JSONObject().apply{put("version",1);put("schema",3);put("created",Instant.now().truncatedTo(java.time.temporal.ChronoUnit.SECONDS).toString());put("database",DB);put("size",n);put("sha256",sha);put("crc32",crc)}.toString().toByteArray()
        val m=Entry(META,metadata.size.toLong(),CRC32().apply{update(metadata)}.value);val d=Entry(DB,n,crc)
        out.write(m.local());out.write(metadata);out.write(d.local())
        file.inputStream().buffered().use{require(transfer(it,n,out)==(sha to crc))}
        out.write(tail(m,d));out.flush()
    }
    fun read(input:InputStream,file:File):Int {
        val header=exact(input,30+META.length);val n=ByteBuffer.wrap(header,18,4).order(ByteOrder.LITTLE_ENDIAN).int
        require(n in 1..16384)
        val json=exact(input,n);val metadata=JSONObject(json.toString(Charsets.UTF_8));val m=Entry(META,n.toLong(),CRC32().apply{update(json)}.value)
        val size=metadata.getLong("size");val schema=metadata.getInt("schema")
        require(metadata.getInt("version")==1 && schema in 1..3 && metadata.getString("database")==DB && size in 1..LIMIT)
        val d=Entry(DB,size,metadata.getLong("crc32"));require(m.local().contentEquals(header))
        val expected=d.local();require(exact(input,expected.size).contentEquals(expected))
        file.outputStream().buffered().use { require(transfer(input,size,it)==(metadata.getString("sha256") to d.crc)) }
        val tail=tail(m,d);require(exact(input,tail.size).contentEquals(tail)&&input.read()==-1)
        file.inputStream().use{val h=exact(it,64);require(h.copyOfRange(0,16).contentEquals("SQLite format 3\u0000".toByteArray()) && ByteBuffer.wrap(h,60,4).int==schema)}
        return schema
    }
}


internal val ByteArray.hex get()=joinToString(""){"%02x".format(it)}
