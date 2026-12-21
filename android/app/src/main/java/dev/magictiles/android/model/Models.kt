package dev.magictiles.android.model

import androidx.compose.runtime.staticCompositionLocalOf

/** Stable library identity is separate from the playable content/file/HTTPS locator. */
data class Track(
    val id: String,
    val title: String,
    val artist: String,
    val album: String = "",
    val uri: String,
    val durationMs: Long = 0,
    val artworkUri: String? = null,
    val genre: String = "",
    val year: Int = 0
)
fun String.isEphemeralTrackId():Boolean = startsWith("wave-temp:") || startsWith("catalog-temp:")
enum class Appearance(val label: String) {
    Spectrum("Spectrum"), IOS18("iOS 18"), IOS26("iOS 26")
}
val LocalAppearance = staticCompositionLocalOf { Appearance.Spectrum }
