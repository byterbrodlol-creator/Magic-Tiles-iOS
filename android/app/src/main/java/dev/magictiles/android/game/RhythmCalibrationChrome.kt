package dev.magictiles.android.game

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.magictiles.android.settings.tr

@Composable internal fun CalibrationSheet(
    spectrum: Boolean, theme: Color, screen: Color, route: String, routeKnown: Boolean, offset: Float,
    showTiming: Boolean, status: String, count: Int, running: Boolean, onOffset: (Float) -> Unit,
    onShowTiming: (Boolean) -> Unit, onClickBeat: () -> Unit, onCancel: () -> Unit, onReset: () -> Unit,
    onSave: () -> Unit, onClose: () -> Unit,
) {
    val accent = if (spectrum) RhythmSpectrum.accent(theme) else theme
    Dialog(onDismissRequest = onClose, properties = DialogProperties(
        dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false
    )) {
        Column(Modifier.fillMaxSize().testTag("route-timing")
            .background(if (spectrum) RhythmSpectrum.Base else screen).safeDrawingPadding(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            CalibrationHeader(spectrum, accent, onClose)
            Column(Modifier.weight(1f).widthIn(max = 620.dp).fillMaxWidth()
                .verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(22.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    CalGlyph("headphones", Color.White, 22.dp)
                    Text(route, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 22.sp)
                }
                val explanation = if (routeKnown)
                    tr("Each audio output has its own saved offset. Positive values delay the tiles to match delayed audio.")
                else if (LocalConfiguration.current.locales[0].language == "ru")
                    "Аудиовыход пока не определён. Если его не удастся определить, поправка сохранится как общая."
                else "Output identity unavailable. Save uses the original global fallback."
                CalText(explanation, muted = true)
                val locale = LocalConfiguration.current.locales[0]
                val signed = String.format(locale, "%+.0f", offset)
                val unit = if (locale.language == "ru") "мс" else "ms"
                if (spectrum) {
                    Row(Modifier.fillMaxWidth().background(Color(0xFFF0EFE7), RhythmSlant(0f, .12f)).padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Spacer(Modifier.width(2.dp).height(34.dp).background(Color.Black.copy(alpha = .65f)))
                        Column(Modifier.padding(start = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(tr("AUDIO OFFSET"), color = Color(0xFF454545), fontSize = 9.sp,
                                fontWeight = FontWeight.Black, letterSpacing = .5.sp)
                            Text("$signed $unit", color = RhythmSpectrum.Base, fontSize = 26.sp,
                                fontStyle = FontStyle.Italic, fontWeight = FontWeight.Black)
                        }
                    }
                } else Text("$signed $unit", color = theme, fontSize = 50.sp, fontWeight = FontWeight.Black)
                GameFxSlider(tr("Audio offset"), offset, -250f..350f, accent, spectrum, onOffset, {},
                    step = 5f, enabled = !running, modifier = Modifier.testTag("route-timing-offset"))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    CalText(tr("Earlier"), muted = true, size = 12.sp)
                    CalText(tr("Later"), muted = true, size = 12.sp)
                }
                GameSettingToggle("Show EARLY / LATE", showTiming, spectrum, accent, onShowTiming)
                Spacer(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = .18f)))
                Text(tr("RHYTHM CALIBRATION"), color = accent, fontSize = 12.sp,
                    fontWeight = FontWeight.Bold, letterSpacing = 2.sp)
                CalText(status.ifBlank { tr("Tap along to the clicks, not the screen.") })
                val beats = count.coerceIn(0, 16)
                val progress = Modifier.fillMaxWidth().testTag("route-timing-beats").semantics {
                    progressBarRangeInfo = ProgressBarRangeInfo(beats.toFloat(), 0f..16f, 15)
                }
                if (spectrum) Row(progress, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    repeat(16) { Spacer(Modifier.weight(1f).height(12.dp)
                        .background(if (it < beats) accent else RhythmSpectrum.Surface)) }
                } else Box(progress.height(4.dp).background(Color.White.copy(alpha = .15f), CircleShape)) {
                    Spacer(Modifier.fillMaxWidth(beats / 16f).fillMaxHeight().background(accent, CircleShape))
                }
                val tapTitle = if (running) tr("TAP · %lld/16").replace("%lld", beats.toString()) else tr("START METRONOME")
                val metronomeShape = if (spectrum) RhythmSlant(0f, .18f) else RoundedCornerShape(22.dp)
                Box(Modifier.fillMaxWidth().height(105.dp).testTag("route-timing-metronome")
                    .rhythmTap(label = tapTitle, onClick = onClickBeat)
                    .background(if (spectrum) SolidColor(accent) else Brush.linearGradient(listOf(Color.White, theme)), metronomeShape)
                    .padding(horizontal = 16.dp), contentAlignment = Alignment.Center
                ) {
                    Text(tapTitle, color = if (spectrum) RhythmSpectrum.ink(accent) else Color.Black,
                        fontSize = if (spectrum) 22.sp else 20.sp,
                        fontWeight = if (spectrum) FontWeight.Black else FontWeight.Bold,
                        fontStyle = if (spectrum) FontStyle.Italic else FontStyle.Normal, textAlign = TextAlign.Center)
                }
                if (running) CalAction("Cancel test", "x", spectrum, accent, true, onCancel)
                CalAction("Reset to 0 ms", "reset", spectrum, accent, !running, onReset)
                val saveTitle = tr(if (spectrum) "SAVE CALIBRATION" else "Save calibration")
                val saveInk = if (spectrum) RhythmSpectrum.ink(accent) else Color.Black
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("route-timing-save")
                    .alpha(if (running) .4f else 1f)
                    .rhythmTap(enabled = !running, label = saveTitle, onClick = onSave)
                    .background(accent, if (spectrum) RhythmSlant(0f, .29f) else RoundedCornerShape(10.dp))
                    .padding(start = 15.dp, end = 21.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = if (spectrum) Arrangement.spacedBy(8.dp) else Arrangement.Center
                ) {
                    if (!spectrum) CalGlyph("check", saveInk, 18.dp)
                    Text(saveTitle, fontSize = if (spectrum) 21.sp else 16.sp, fontWeight = FontWeight.Black,
                        modifier = if (spectrum) Modifier.weight(1f) else Modifier,
                        fontStyle = if (spectrum) FontStyle.Italic else FontStyle.Normal,
                        textAlign = if (spectrum) TextAlign.Start else TextAlign.Center, color = saveInk)
                    if (spectrum) CalGlyph("arrow", saveInk, 21.dp)
                }
                CalText(tr("The tap test estimates combined audio and response delay; manual adjustment is available."),
                    muted = true, size = 12.sp)
            }
        }
    }
}

@Composable private fun CalibrationHeader(spectrum: Boolean, accent: Color, onClose: () -> Unit) {
    Row(Modifier.widthIn(max = 620.dp).fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        if (spectrum) {
            Box(Modifier.size(44.dp).rhythmTap(label = tr("Back"), onClick = onClose).background(RhythmSpectrum.Surface),
                contentAlignment = Alignment.Center) { CalGlyph("back", accent, 20.dp) }
        } else {
            Box(Modifier.heightIn(min = 44.dp).rhythmTap(label = tr("Close"), onClick = onClose),
                contentAlignment = Alignment.Center) { Text(tr("Close"), color = accent, fontSize = 16.sp) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (spectrum) Text("MAGIC TILES / SPECTRUM", color = RhythmSpectrum.Quiet,
                fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp)
            Text(tr(if (spectrum) "AUDIO TIMING" else "Audio timing"), color = Color.White,
                fontSize = if (spectrum) 26.sp else 17.sp, maxLines = 2,
                fontWeight = if (spectrum) FontWeight.Black else FontWeight.SemiBold,
                fontStyle = if (spectrum) FontStyle.Italic else FontStyle.Normal, modifier = Modifier.semantics { heading() })
        }
    }
}

@Composable private fun CalText(text: String, muted: Boolean = false, size: TextUnit = 15.sp) =
    Text(text, color = if (muted) RhythmSpectrum.Quiet else Color.White, fontSize = size)

@Composable private fun CalAction(key: String, glyph: String, spectrum: Boolean, accent: Color, enabled: Boolean, action: () -> Unit) {
    val label = tr(key)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).alpha(if (enabled) 1f else .42f)
        .rhythmTap(enabled = enabled, label = label, onClick = action)
        .then(if (spectrum) Modifier.background(RhythmSpectrum.Surface) else Modifier).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (spectrum) CalGlyph(glyph, Color.White, 18.dp)
        Text(label, Modifier.weight(1f), color = if (spectrum) Color.White else accent,
            fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        if (spectrum) CalGlyph("forward", Color.White, 15.dp)
    }
}

@Composable private fun CalGlyph(symbol: String, ink: Color, side: Dp) {
    Canvas(Modifier.size(side)) {
        val u = size.minDimension / 24f
        fun p(x: Float, y: Float) = Offset(x * u, y * u)
        fun path(vararg points: Float) {
            drawPath(Path().apply {
                moveTo(points[0] * u, points[1] * u)
                for (i in 2 until points.size step 2) lineTo(points[i] * u, points[i + 1] * u)
            }, ink, style = Stroke(1.7f * u, cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
        when (symbol) {
            "back" -> path(15f, 4f, 7f, 12f, 15f, 20f)
            "forward" -> path(9f, 4f, 17f, 12f, 9f, 20f)
            "x" -> { path(5f, 5f, 19f, 19f); path(19f, 5f, 5f, 19f) }
            "check" -> path(4f, 12f, 9f, 17f, 20f, 5f)
            "arrow" -> { path(4f, 12f, 19f, 12f); path(12f, 5f, 19f, 12f, 12f, 19f) }
            "reset" -> {
                path(7f, 4f, 3f, 8f, 7f, 12f)
                drawPath(Path().apply {
                    moveTo(3f * u, 8f * u); lineTo(14f * u, 8f * u)
                    cubicTo(23f * u, 8f * u, 23f * u, 20f * u, 14f * u, 20f * u)
                    lineTo(10f * u, 20f * u)
                }, ink, style = Stroke(1.7f * u, cap = StrokeCap.Round))
            }
            "headphones" -> {
                drawPath(Path().apply {
                    moveTo(3f * u, 15f * u); lineTo(3f * u, 11f * u); cubicTo(3f * u, -1f * u, 21f * u, -1f * u, 21f * u, 11f * u)
                    lineTo(21f * u, 15f * u)
                }, ink, style = Stroke(1.8f * u, cap = StrokeCap.Round))
                drawRoundRect(ink, p(2f, 12f), androidx.compose.ui.geometry.Size(5f * u, 9f * u), androidx.compose.ui.geometry.CornerRadius(2f * u))
                drawRoundRect(ink, p(17f, 12f), androidx.compose.ui.geometry.Size(5f * u, 9f * u), androidx.compose.ui.geometry.CornerRadius(2f * u))
            }
        }
    }
}
