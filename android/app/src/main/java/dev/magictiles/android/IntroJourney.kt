package dev.magictiles.android

/** Transitions for the seven native pages. Confirmation and stepping are independent from rendering clocks. */
internal data class IntroJourney(val page:Int=0,val confirming:Boolean=false){
    init { require(page in 0..6);require(!confirming || page==0) }
    fun next(reducedMotion:Boolean):IntroJourney=when{
        confirming || page==6->this
        page==0 && !reducedMotion->copy(confirming=true)
        else->IntroJourney(page+1)
    }
    fun afterConfirmation()=if(confirming) IntroJourney(1) else this
    fun back()=if(confirming || page==0)this else IntroJourney(page-1)
    fun guestProfile()=if(page==2) IntroJourney(3) else this
    val canFinish get()=page==6 && !confirming
}
