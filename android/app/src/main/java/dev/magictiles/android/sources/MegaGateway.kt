package dev.magictiles.android.sources

import android.content.Context
import org.json.JSONObject
import java.io.File

/** Implemented only by the optional, pinned official MEGA SDK; never use an alternate credential service. */
internal interface MegaGateway {
    fun login(email:String,password:String,otp:String,work:File):String
    fun children(id:String,session:String,parent:String,work:File):List<CloudEntry>
    fun read(id:String,session:String,node:String,offset:Long,size:Int,work:File):ByteArray
    fun upload(id:String,session:String,source:File,name:String,work:File)
    fun forget(id:String)
}
internal object MegaCloud {
    const val unavailableReason="Direct MEGA sign-in is disabled in this build. You can use a folder offered by Android Files."
    // Intentionally not a Gradle property, environment flag or reflection-based discovery.
    // The pinned upstream probe is for native interoperability research, not credentials.
    private val gateway: MegaGateway? get()=null
    val available:Boolean get()=gateway!=null
    fun requireAvailable(){check(available){unavailableReason}}
    private fun gateway()=gateway?:error(unavailableReason)
    private fun cache(c:Context,id:String)=File(File(c.noBackupFilesDir,"cloud-mega"),id).apply{mkdirs()}
    fun login(store:CloudStore,email:String,password:String,otp:String,name:String):CloudSlot{
        val approved=gateway() // Block before examining credentials or opening private storage.
        require(email.length in 3..320 && password.isNotBlank())
        val scratch=cache(store.appContext,"setup-"+java.util.UUID.randomUUID())
        return try{
            val session=approved.login(email.trim(),password,otp.trim(),scratch)
            require(session.isNotBlank());store.connect(name,"MEGA","",secret=JSONObject().put("session",session))
        }finally{scratch.deleteRecursively()}
    }
    fun folder(store:CloudStore,s:CloudSlot,p:String,session:String)=gateway().children(s.id,session,p,cache(store.appContext,s.id))
    fun read(store:CloudStore,s:CloudSlot,e:CloudEntry,o:Long,n:Int,session:String)=gateway().read(s.id,session,e.key,o,n,cache(store.appContext,s.id))
    fun upload(store:CloudStore,s:CloudSlot,file:File,name:String,session:String)=gateway().upload(s.id,session,file,name,cache(store.appContext,s.id))
    fun forget(store:CloudStore,s:CloudSlot){gateway?.forget(s.id);cache(store.appContext,s.id).deleteRecursively()}
}
