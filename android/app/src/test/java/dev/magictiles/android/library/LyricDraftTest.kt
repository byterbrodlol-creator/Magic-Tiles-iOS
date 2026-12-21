package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class LyricDraftTest{
    @Test fun alignExistingPreservesWordsAndPunctuation(){val takes=listOf(WordStamp(1100,"All"),WordStamp(1300,"you"),WordStamp(1700,"need"),WordStamp(5000,"Bright"),WordStamp(5600,"skies"))
        assertEquals("[00:01.10] All you need!\n[00:05.00] Bright skies.",LyricDraft.render(takes,"All you need!\nBright skies."))}
    @Test fun noWeakMatchInserted(){assertThrows(IllegalArgumentException::class.java){LyricDraft.render(listOf(WordStamp(1000,"One")),"Words that aren't here.")}}
    @Test fun generateSplitsAtSilence(){assertEquals("[00:01.00] Hello\n[00:03.10] again",LyricDraft.render(listOf(WordStamp(1000,"Hello"),WordStamp(3100,"again")),""))}
}
