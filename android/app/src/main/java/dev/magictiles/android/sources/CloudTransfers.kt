package dev.magictiles.android.sources

import android.net.Uri
import android.provider.DocumentsContract
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID

internal object CloudTransfers {
    suspend fun put(store:CloudStore,s:CloudSlot,file:File,name:String)=withContext(Dispatchers.IO){
        require(store.flag(s,"write") && file.isFile && file.length() in 1..SpectrumBackup.maxTotal)
        require(name.matches(Regex("Spectrum[A-Za-z0-9._-]{1,160}\\.spectrum")))
        if(s.kind!="Files"){CloudTransport(store,s).use{it.upload(file,name)};return@withContext}
        val tree=Uri.parse(s.endpoint);val parent=DocumentsContract.buildDocumentUriUsingTree(tree,DocumentsContract.getTreeDocumentId(tree))
        val r=store.appContext.contentResolver
        val dst=DocumentsContract.createDocument(r,parent,"application/octet-stream",name)?:error("The folder is read-only")
        try{val scope=currentCoroutineContext();file.inputStream().use{src->r.openOutputStream(dst,"wt")?.use{out->
            val buf=ByteArray(65536);while(true){scope.ensureActive();val n=src.read(buf);if(n<0)break;out.write(buf,0,n)}
        }?:error("Unable to write the backup")}}catch(e:Throwable){runCatching{DocumentsContract.deleteDocument(r,dst)};throw e}
    }
    suspend fun versions(store:CloudStore,s:CloudSlot,sync:Boolean=false):List<CloudEntry> =withContext(Dispatchers.IO){
        store.children(s,store.root(s)).filter{!it.folder&&it.name.startsWith("Spectrum")&&it.name.endsWith(".spectrum")&& !it.name.startsWith("SpectrumSync_") && it.name.startsWith("SpectrumAndroidSync_")==sync}.sortedByDescending{it.name}
    }
    suspend fun fetch(store:CloudStore,s:CloudSlot,e:CloudEntry):File=withContext(Dispatchers.IO){
        val f=File.createTempFile("cloud-restore-",".spectrum",store.appContext.cacheDir)
        try{
            require(e.size in 48..SpectrumBackup.maxTotal && f.parentFile!!.usableSpace>e.size+64L*1024*1024){"Backup is too large for this device"}
            f.outputStream().buffered().use{out->
                if(s.kind=="Files"){
                    val scope=currentCoroutineContext();store.appContext.contentResolver.openInputStream(Uri.parse(e.key))?.use{input->
                        val buf=ByteArray(65536);var count=0L;while(true){scope.ensureActive();val n=input.read(buf);if(n<0)break;count+=n;require(count<=e.size);out.write(buf,0,n)}
                    }?:error("Backup is unavailable")
                }else CloudTransport(store,s).use{t->var pos=0L
                    while(pos<e.size){ensureActive();val bytes=t.read(e,pos,minOf(524288L,e.size-pos).toInt());require(bytes.isNotEmpty());out.write(bytes);pos+=bytes.size}
                }
            };require(f.length()==e.size);f
        }catch(e:Throwable){f.delete();throw e}
    }
    suspend fun backup(store:CloudStore,s:CloudSlot,audio:Boolean,auto:Boolean=false):File{
        val local=SpectrumBackup.save(store.appContext,audio,if(auto)"Auto"else"Manual")
        val prefix=if(auto)"SpectrumAuto" else "SpectrumManual"
        put(store,s,local,"${prefix}_${System.currentTimeMillis()}_${UUID.randomUUID()}.spectrum");return local
    }
}
