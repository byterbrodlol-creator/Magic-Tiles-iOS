package dev.magictiles.android.settings

fun main() {
    val common = List(48) { 1.0/60 }
    val fast = List(96) { 1.0/120 }
    val dropped = listOf(0.0,.016,.016,.097,-.02,.025,.113) + List(32){.016}
    fun emit(label:String,start:Float,open:Boolean,glass:Boolean,times:List<Double>) {
        val calculator=WeeklyShellSpring(start,open,glass)
        val rows=times.map { calculator.frame(it) }
        println("$label|$start|$open|$glass|"+times.joinToString(",")+"|"+rows.joinToString(","))
    }
    emit("spectrum-open-60",0f,true,false,common)
    emit("spectrum-open-120",0f,true,false,fast)
    emit("liquid-open-60",0f,true,true,common)
    emit("liquid-open-120",0f,true,true,fast)
    emit("close-60",1f,false,false,common)
    emit("close-120",1f,false,true,fast)
    emit("retarget-open-from-3/8",.375f,true,true,dropped)
    emit("retarget-close-from-5/8",.625f,false,false,dropped)
    emit("irregular-open-intervals",0f,true,false,dropped)
}
