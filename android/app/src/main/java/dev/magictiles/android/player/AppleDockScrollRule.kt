package dev.magictiles.android.player

import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** Mirrors MusicScrollObserver; deltas are actual consumed scroll, not touch travel. */
internal class AppleDockScrollRule(initialTopDp:Double?=null) {
    private var rooted=initialTopDp!=null
    private var y=initialTopDp?.let(::clamp) ?: 0.0
    private var last=bucket(y)
    private var turn=last
    var compact=false; private set

    /** Exact position while the first item is visible; otherwise integrate real consumed deltas. */
    fun observe(towardEndDp:Double,exactTopDp:Double?):Boolean? {
        if(!towardEndDp.isFinite() || exactTopDp?.isFinite()==false)return null
        if(!rooted && exactTopDp!=null){
            // A restored deep list has no known prefix height. Recover the real anchor
            // when row zero becomes visible; do not treat rebasing as movement.
            rooted=true;y=clamp(exactTopDp);last=bucket(y);turn=last
            if(compact && last<=8){compact=false;return false}
            return null
        }
        y=exactTopDp?.let(::clamp) ?: if(rooted)clamp(y+towardEndDp) else (y+towardEndDp).coerceIn(-limit,limit)
        val next=bucket(y)
        if(next==last)return null
        last=next
        if(compact){
            turn=max(turn,next)
            if((rooted && next<=8) || turn-next>=48){compact=false;turn=next;return false}
        }else{
            turn=min(turn,next)
            if((!rooted || next>=56) && next-turn>=56){compact=true;turn=next;return true}
        }
        return null
    }

    private fun clamp(value:Double)=if(value.isFinite())value.coerceIn(0.0,limit) else 0.0
    private fun bucket(value:Double)=floor(value/8.0).toInt()*8
    private companion object { const val limit=10_000_000.0 }
}
