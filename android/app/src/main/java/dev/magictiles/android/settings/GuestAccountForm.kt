package dev.magictiles.android.settings

internal enum class GuestFlow(val titleKey:String,val operation:String) {
    Login("Sign In","login"), Register("Create Account","register"), Recover("Recover","recover");
    val passwordKey get()=if(this==Recover)"New password" else "Password"
}

/** Non-persistent presentation data. No data-class toString or saved-state payload for credentials. */
internal class GuestAccountForm(
    val flow:GuestFlow=GuestFlow.Login,val username:String="",val nickname:String="",
    val password:String="",val recovery:String="",val transfer:Boolean=false
){
    fun edit(username:String=this.username,nickname:String=this.nickname,password:String=this.password,
        recovery:String=this.recovery,transfer:Boolean=this.transfer)=GuestAccountForm(flow,username,nickname,password,recovery,transfer)
    fun select(next:GuestFlow)=GuestAccountForm(next,username,nickname,"","",transfer)
    fun enabled(busy:Boolean)=!busy&&username.isNotBlank()&&password.isNotEmpty()
    fun submit(busy:Boolean,action:(GuestFlow,String,String,String,String,Boolean)->Unit):GuestAccountForm{
        if(!enabled(busy))return this
        action(flow,username,password,nickname,recovery,flow==GuestFlow.Register&&transfer)
        return select(flow)
    }
}
