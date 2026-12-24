package dev.magictiles.android.game

/** App-authored 24×24 paths from Native/SpectrumIcons.swift, not Apple font outlines. */
internal enum class GameSettingsGlyph(val spectrumSymbol:String?){
    Appearance("paintpalette"),Lyrics("text.quote"),Gameplay("square.grid.3x3.fill"),Audio("speaker.wave.2"),
    Library("music.note.list"),Performance("speedometer"),Cloud("icloud"),Close("xmark"),Arrow("arrow.right"),
    Forward("chevron.right"),Back("chevron.left"),Down("chevron.down"),Check("checkmark"),Plus("plus"),
    Trash("trash"),Person("person.crop.circle"),Edit("pencil"),
    Help(null),Headphones(null),Picker(null),
}
internal data class RhythmSettingsMark(val path:String,val filled:Boolean=false)
internal object RhythmSettingsMarks {
    /** Each move/line/close stays byte equivalent in 24-point coordinates to the checked Swift path. */
    private val spectrum=mapOf(
        GameSettingsGlyph.Appearance to "M3 5L8 2L16 2L22 8L22 13L17 16L13 16L11 21L6 21L2 16L2 9Z M7 7L8 7 M13 6L14 6 M17 10L18 10 M6 13L7 13",
        GameSettingsGlyph.Lyrics to "M3 3L9 3L9 9L5 9L3 12 M13 3L19 3L19 9L15 9L13 12 M3 16L21 16 M3 21L17 21",
        GameSettingsGlyph.Gameplay to "M3 3L9 3L9 9L3 9Z M15 3L21 3L21 9L15 9Z M3 15L9 15L9 21L3 21Z M15 15L21 15L21 21L15 21Z M12 4L12 20 M4 12L20 12",
        GameSettingsGlyph.Audio to "M3 9L7 9L13 4L13 20L7 15L3 15Z M16 8L19 12L16 16 M19 4L23 12L19 20",
        GameSettingsGlyph.Library to "M3 4L21 4 M3 9L16 9 M3 14L12 14 M3 19L9 19 M16 19L16 9L22 7L22 16 M13 19L16 16L19 19L16 22Z",
        GameSettingsGlyph.Performance to "M3 20L3 10L8 4L16 4L21 10L21 20Z M12 13L17 8 M6 12L7 12 M12 7L12 8 M17 16L18 16",
        GameSettingsGlyph.Cloud to "M3 17L3 11L7 8L10 8L12 4L17 4L21 8L21 11L23 14L20 19L6 19Z",
        GameSettingsGlyph.Trash to "M5 7L19 7 M3 7L21 7 M9 3L15 3 M6 7L7 21L17 21L18 7 M10 10L10 17 M14 10L14 17",
        GameSettingsGlyph.Plus to "M12 3L12 21 M3 12L21 12",
        GameSettingsGlyph.Close to "M5 5L19 19 M19 5L5 19",
        GameSettingsGlyph.Arrow to "M3 12L21 12 M14 5L21 12L14 19",
        GameSettingsGlyph.Back to "M15 4L7 12L15 20",
        GameSettingsGlyph.Forward to "M9 4L17 12L9 20",
        GameSettingsGlyph.Down to "M4 8L12 16L20 8",
        GameSettingsGlyph.Check to "M4 12L9 17L20 5",
        GameSettingsGlyph.Person to "M8 3L16 3L19 8L16 13L8 13L5 8Z M3 21L3 17L8 14L16 14L21 17L21 21Z",
        GameSettingsGlyph.Edit to "M3 21L3 15L15 3L19 3L21 5L21 9L9 21Z M12 6L18 12 M3 17L7 21",
    ).mapValues{RhythmSettingsMark(it.value)}

    // Shapes independently drawn for Legacy's symbol meanings. No SF symbols or traced platform artwork.
    private val legacy=mapOf(
        GameSettingsGlyph.Appearance to RhythmSettingsMark("M20 5C17 2 11 2 7 4C3 6 2 10 3 14C4 18 7 20 10 20C12 20 13 19 13 17C13 15 14 14 16 14L18 14C23 14 23 8 20 5Z M6 10L6.5 10 M9 6.7L9.5 6.7 M14 6.4L14.5 6.4 M18 9L18.5 9 M7 15L7.5 15"),
        GameSettingsGlyph.Lyrics to RhythmSettingsMark("M9 4L5 4C3.9 4 3 4.9 3 6L3 10C3 11.1 3.9 12 5 12H7L5 14M19 4H15C13.9 4 13 4.9 13 6V10C13 11.1 13.9 12 15 12H17L15 14M3 17H21M3 21H17"),
        GameSettingsGlyph.Gameplay to RhythmSettingsMark(
            (0..2).flatMap{y->(0..2).map{x->
                val l=3+x*6;val t=3+y*6
                "M${l+1} ${t}H${l+3}Q${l+4} ${t} ${l+4} ${t+1}V${t+3}Q${l+4} ${t+4} ${l+3} ${t+4}H${l+1}Q$l ${t+4} $l ${t+3}V${t+1}Q$l $t ${l+1} ${t}Z"
            }}.joinToString(" "),filled=true),
        GameSettingsGlyph.Audio to RhythmSettingsMark("M3 9H7L12 5V19L7 15H3Z M15 8C17.5 10.1 17.5 13.9 15 16M18 5C22.5 8.6 22.5 15.4 18 19"),
        GameSettingsGlyph.Library to RhythmSettingsMark("M3 5H15M3 10H12M3 15H9M3 20H7M16 19V8L21 6V9L16 11 M16 19C16 20.5 14 22 12.5 22C11.3 22 10 21.3 10 20C10 18.6 11.8 17.5 13.4 17.5C14.3 17.5 16 17.8 16 19Z"),
        GameSettingsGlyph.Performance to RhythmSettingsMark("M3 18A9 9 0 1 1 21 18M3 18H21M12 14L17 8M7 11L8 12M12 7V8M18 13H19M6 15H7"),
        GameSettingsGlyph.Cloud to RhythmSettingsMark("M7 18C4 18 2.5 16.3 2.5 14C2.5 11.3 4.6 9.5 7.5 9.6C8.3 6.5 10.7 5 13.3 5C17 5 19.2 7.3 19.2 11C21 11.4 22 12.7 22 14.5C22 16.4 20.6 18 18.4 18Z"),
        GameSettingsGlyph.Person to RhythmSettingsMark("M12 2 A10 10 0 1 0 12 22 A10 10 0 1 0 12 2 M15 9 A3 3 0 1 0 9 9 A3 3 0 1 0 15 9 M5.5 19C6.5 13.5 17.5 13.5 18.5 19"),
        GameSettingsGlyph.Edit to RhythmSettingsMark("M4 15L15.5 3.5Q16.5 2.5 17.5 3.5L20.5 6.5Q21.5 7.5 20.5 8.5L9 20L3 21Z M13.5 5.5L18.5 10.5"),
    )
    private val fallback=mapOf(
        GameSettingsGlyph.Help to RhythmSettingsMark("M12 2 A10 10 0 1 0 12 22 A10 10 0 1 0 12 2 M8.7 8.8C8.7 5.2 15.5 5.2 15.5 8.7C15.5 11.7 12 11 12 14.5M12 17.6L12 18"),
        GameSettingsGlyph.Headphones to RhythmSettingsMark("M4 16V12C4 7.2 7.6 4 12 4C16.4 4 20 7.2 20 12V16 M4 13H6.5Q8 13 8 14.5V18.5Q8 20 6.5 20H5.5Q4 20 4 18.5Z M20 13H17.5Q16 13 16 14.5V18.5Q16 20 17.5 20H18.5Q20 20 20 18.5Z"),
        GameSettingsGlyph.Picker to RhythmSettingsMark("M6 9L12 3L18 9 M6 15L12 21L18 15"),
    )
    fun mark(glyph:GameSettingsGlyph,useSpectrum:Boolean):RhythmSettingsMark=
        if(!useSpectrum && glyph in legacy)legacy.getValue(glyph) else spectrum[glyph]?:fallback.getValue(glyph)
}
