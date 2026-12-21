package dev.magictiles.android.sources

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.ProxyFileDescriptorCallback
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import java.io.FileNotFoundException

/** Only private stable content URIs reach the player. Tokens/credentials never enter media metadata. */
class CloudContentProvider:ContentProvider() {
    override fun onCreate()=true
    private fun find(uri:Uri):IndexedAudio {
        val c=context?:throw FileNotFoundException()
        if(uri.authority!=c.packageName+".cloud" || uri.pathSegments.size!=2 || uri.pathSegments[0]!="track")throw FileNotFoundException()
        return CloudStore.get(c).byId(uri.lastPathSegment.orEmpty())?:throw FileNotFoundException("Track is no longer indexed")
    }
    override fun getType(uri:Uri):String {
        val e=find(uri).entry
        return android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(e.name.substringAfterLast('.').lowercase())?:"audio/*"
    }
    override fun query(uri:Uri,projection:Array<out String>?,selection:String?,selectionArgs:Array<out String>?,sortOrder:String?):Cursor{
        val a=find(uri);val cols=projection?.map{it}?.toTypedArray()?:arrayOf(OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE)
        return MatrixCursor(cols).apply{addRow(cols.map{when(it){OpenableColumns.DISPLAY_NAME->a.entry.name;OpenableColumns.SIZE->a.entry.size;else->null}})}
    }
    override fun openFile(uri:Uri,mode:String):ParcelFileDescriptor {
        if(mode!="r")throw FileNotFoundException("Read only")
        val c=requireNotNull(context);val a=find(uri);val store=CloudStore.get(c)
        val slot=store.slot(a.slot)?:throw FileNotFoundException("Source disconnected")
        store.pinned(a)?.let{return ParcelFileDescriptor.open(it,ParcelFileDescriptor.MODE_READ_ONLY)}
        val entry=a.entry;val size=entry.size
        if(size<=0)throw FileNotFoundException("Provider did not supply the audio length")
        val worker=HandlerThread("cloud-audio").apply{start()}
        val cb=object:ProxyFileDescriptorCallback(){
            private var reader:CloudTransport?=null
            private val cache=CloudCache(c)
            private var offset=-1L;private var data=ByteArray(0)
            override fun onGetSize()=size
            override fun onRead(pos:Long,count:Int,dest:ByteArray):Int{
                if(pos !in 0 until size || count<=0)return 0
                try{
                    val block=CloudBlockDisk.BLOCK_BYTES
                    val aligned=pos/block*block
                    if(aligned!=offset){
                        require(store.byId(a.id)==a && store.slot(slot.id)==slot){"Cloud recording changed"}
                        // Cached data can be read offline without creating an authenticated transport.
                        data=cache.block(a,aligned){
                            val r=reader?:CloudTransport(store,slot).also{reader=it}
                            fillCloudBlock(aligned,minOf(block.toLong(),size-aligned).toInt()){start,length->r.read(entry,start,length)}
                        };offset=aligned
                    }
                    val begin=(pos-offset).toInt();val n=minOf(count,dest.size,data.size-begin)
                    if(n<=0)throw ErrnoException("read",OsConstants.EIO)
                    data.copyInto(dest,0,begin,begin+n);return n
                }catch(e:Exception){
                    runCatching{reader?.close()};reader=null;offset=-1L;data=ByteArray(0)
                    throw ErrnoException("read",OsConstants.EIO)
                }
            }
            override fun onRelease(){reader?.close();data=ByteArray(0);worker.quitSafely()}
        }
        try{return (c.getSystemService(Context.STORAGE_SERVICE) as StorageManager).openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_ONLY,cb,Handler(worker.looper))}
        catch(e:Exception){worker.quitSafely();throw e}
    }
    override fun insert(uri:Uri,values:ContentValues?):Uri?=throw UnsupportedOperationException()
    override fun delete(uri:Uri,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun update(uri:Uri,values:ContentValues?,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
}
