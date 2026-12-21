package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class VionEditsTest {
    private val map=listOf(Tile(7,.5,0,.8,.55,listOf(0.0,1.0),true),
        Tile(8,.5,2,.8,.55,listOf(0.0,1.0),true),Tile(13,2.0,1,0.0,.55))
    @Test fun comparisonMatchesNotesNotIdOrderSpeedOrLegacyStraightEncoding(){
        val equivalent=map.reversed().mapIndexed{i,n->n.copy(id=i,speed=1.25,bends=n.bends.ifEmpty{listOf(-0.0,0.0)})}
        assertTrue(VionEdits.matches(map,equivalent))
        assertFalse(VionEdits.matches(map,equivalent.map{if(it.id==0)it.copy(time=2.1)else it}))
        assertFalse(VionEdits.matches(emptyList(),emptyList()))
    }
    @Test fun oneSelectedPairTileMovesAndResizesBothAtomically(){
        assertEquals(setOf(7,8),VionEdits.group(map,setOf(7)))
        val resized=checkNotNull(VionEdits.resize(map,setOf(7),.2,3.0))
        assertEquals(listOf(1.0,1.0,0.0),resized.map{it.hold})
        assertNull(VionEdits.resize(map,setOf(8),-1.0,3.0))
        assertNull(VionEdits.resize(map,setOf(7,13),.2,3.0))
        assertNull(VionEdits.move(map,setOf(7),.3,1,3.0)) // upper lane bend leaves board
        val shifted=checkNotNull(VionEdits.move(map,setOf(7),.3,0,3.0))
        assertEquals(listOf(.8,.8,2.0),shifted.map{it.time})
    }
    @Test fun pairedPathsStayInsideBoardAndClipboardObeysDuration(){
        val mirrored=checkNotNull(VionEdits.mirror(map,setOf(8)))
        assertEquals(listOf(3,1,1),mirrored.map{it.lane})
        assertEquals(listOf(0.0,-1.0),mirrored.first().bends.map{if(it==0.0)0.0 else it})
        assertNull(VionEdits.bends(map,setOf(7),listOf(0.0,-1.0)))
        assertNull(VionEdits.bends(map,setOf(7),listOf(1.0,0.0)))
        assertNull(VionEdits.bends(map,setOf(7),listOf(0.0,Double.NaN)))
        assertEquals(listOf(0.0,1.0,0.0),checkNotNull(VionEdits.bends(map,setOf(7),listOf(0.0,1.0,0.0)))[1].bends)
        assertNull(VionEdits.paste(map,map.take(2),2.6,3.0))
        val copied=checkNotNull(VionEdits.paste(map,map.take(2),1.5,3.0))
        assertEquals(listOf(14,15),copied.takeLast(2).map{it.id})
        assertTrue(copied.takeLast(2).all{it.chord && it.time==1.5})
    }
}
