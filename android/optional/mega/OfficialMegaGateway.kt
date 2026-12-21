package dev.magictiles.android.sources

import nz.mega.sdk.*
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/** All session, key and transfer operations are provided by MEGA SDK 10.3.1. Called on worker threads. */
internal class OfficialMegaGateway:MegaGateway {
    init {System.loadLibrary("mega")}
    private val clients=mutableMapOf<String,MegaApiAndroid>()
    private fun open(dir:File)=MegaApiAndroid("","MagicTiles/Android",dir.path)
    private fun request(send:(MegaRequestListenerInterface)->Unit){
        val done=CompletableFuture<Int>()
        send(object:MegaRequestListenerInterface{
            override fun onRequestStart(api:MegaApiJava,request:MegaRequest)=Unit
            override fun onRequestUpdate(api:MegaApiJava,request:MegaRequest)=Unit
            override fun onRequestTemporaryError(api:MegaApiJava,request:MegaRequest,e:MegaError)=Unit
            override fun onRequestFinish(api:MegaApiJava,request:MegaRequest,e:MegaError){done.complete(e.errorCode)}
        })
        val code=done.get(2,TimeUnit.MINUTES)
        check(code==0){if(code==-26)"MEGA requires a two-factor code" else "MEGA request failed ($code)"}
    }
    override fun login(email:String,password:String,otp:String,work:File):String {
        val a=open(work)
        request{if(otp.isBlank())a.login(email,password,it) else a.multiFactorAuthLogin(email,password,otp,it)}
        request{a.fetchNodes(it)}
        return a.dumpSession().also{check(it.isNotBlank());request{cb->a.localLogout(cb)}}
    }
    private fun client(id:String,session:String,work:File)=synchronized(clients){clients[id]?:open(work).also{a->request{a.fastLogin(session,it)};request{a.fetchNodes(it)};clients[id]=a}}
    private fun node(a:MegaApiAndroid,id:String)=if(id.isEmpty())a.rootNode else a.getNodeByHandle(id.toLong())
    override fun children(id:String,session:String,parent:String,work:File):List<CloudEntry>{
        val a=client(id,session,work);val p=node(a,parent)?:error("MEGA folder not found")
        return a.getChildren(p).map{n->CloudEntry(n.handle.toString(),n.name.orEmpty(),n.size,n.isFolder,n.fingerprint?:n.modificationTime.toString())}
    }
    private abstract class Transfer: MegaTransferListenerInterface {
        val done=CompletableFuture<Int>()
        override fun onTransferStart(api:MegaApiJava,transfer:MegaTransfer)=Unit
        override fun onTransferUpdate(api:MegaApiJava,transfer:MegaTransfer)=Unit
        override fun onTransferTemporaryError(api:MegaApiJava,transfer:MegaTransfer,e:MegaError)=Unit
        override fun onTransferFinish(api:MegaApiJava,transfer:MegaTransfer,e:MegaError){done.complete(e.errorCode)}
        override fun onTransferData(api:MegaApiJava,transfer:MegaTransfer,buffer:ByteArray)=false
        override fun onFolderTransferUpdate(api:MegaApiJava,transfer:MegaTransfer,stage:Int,folderCount:Long,createdFolderCount:Long,fileCount:Long,currentFolder:String?,currentFileLeafName:String?)=Unit
    }
    override fun read(id:String,session:String,node:String,offset:Long,size:Int,work:File):ByteArray{
        require(size in 1..524288);val a=client(id,session,work);val file=node(a,node)?:error("MEGA recording missing")
        val dst=ByteArrayOutputStream(size);val handler=object:Transfer(){
            override fun onTransferData(api:MegaApiJava,transfer:MegaTransfer,buffer:ByteArray):Boolean {
                if(done.isDone||buffer.size>size-dst.size())return false
                dst.write(buffer);return true
            }
        }
        a.startStreaming(file,offset,size.toLong(),handler)
        check(handler.done.get(90,TimeUnit.SECONDS)==0&&dst.size()==size){"MEGA range read failed"}
        return dst.toByteArray()
    }
    override fun upload(id:String,session:String,source:File,name:String,work:File){
        val a=client(id,session,work);val h=object:Transfer(){}
        a.startUpload(source.path,a.rootNode,name,-1L,null,false,false,null,h)
        check(h.done.get(30,TimeUnit.MINUTES)==0){"MEGA upload failed"}
    }
    override fun forget(id:String){val a=synchronized(clients){clients.remove(id)}?:return;request{a.logout(it)}}
}
