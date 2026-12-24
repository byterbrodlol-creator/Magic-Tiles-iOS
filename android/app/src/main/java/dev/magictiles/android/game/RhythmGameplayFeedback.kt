package dev.magictiles.android.game

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.settings.tr
import kotlin.math.floor

@Composable internal fun RhythmGameplayScore(score: Int, rolling: Boolean, reduced: Boolean) {
    val digits = score.toString()
    if (!rolling || reduced) {
        Text(digits, fontSize = 54.sp, fontWeight = FontWeight.Black, color = Color.White)
        return
    }
    Row(Modifier.clearAndSetSemantics { contentDescription = digits }) {
        for (index in digits.indices) {
            val place = digits.lastIndex - index
            key(place) { ScoreDigit(digits[index].digitToInt(), place) }
        }
    }
}

@Composable private fun ScoreDigit(digit: Int, place: Int) {
    val position = remember { Animatable(digit.toFloat()) }
    var target by remember { mutableIntStateOf(digit) }
    LaunchedEffect(digit) {
        val next = RhythmControlRules.nextDigitPosition(target, digit)
        target = next
        if (position.value != next.toFloat()) position.animateTo(next.toFloat(),
            tween(durationMillis = 320, delayMillis = place.coerceAtMost(5) * 25, easing = CubicBezierEasing(.42f, 0f, .58f, 1f)))
    }
    val current = position.value
    val base = floor(current).toInt()
    val fraction = current - base
    Box(Modifier.width(36.18.dp).height(62.64.dp).clipToBounds(), contentAlignment = Alignment.Center) {
        for (index in -1..2) {
            Text(Math.floorMod(base + index, 10).toString(), Modifier.graphicsLayer {
                translationY = (index - fraction) * 62.64.dp.toPx()
            }, fontSize = 54.sp, fontWeight = FontWeight.Black, color = Color.White, maxLines = 1, softWrap = false)
        }
    }
}

@Composable internal fun RhythmGameplayJudgment(label: String, feedbackAge: Double, cue: RhythmJudgmentCue?,
                                                 clock: Double, floatingPoints: Boolean, showTiming: Boolean,
                                                 accent: Color, reduced: Boolean) {
    val gold = Color(0xFFFFCB60)
    val age = cue?.age(clock) ?: feedbackAge
    val live = cue != null && age < .75
    if (feedbackAge in 0.0..0.55 || live) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text(tr(label), color = gold, fontWeight = FontWeight.Bold)
            if (live && cue.points > 0 && floatingPoints) {
                val alpha = (1 - age / .75).toFloat().coerceIn(0f, 1f)
                Text("+${cue.points}", modifier = Modifier.offset(x = 115.dp).graphicsLayer {
                    translationY = if (reduced) 0f else (-15 - age * 38).toFloat().dp.toPx()
                    this.alpha = if (reduced) 1f else alpha
                }, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Black, fontStyle = FontStyle.Italic)
            }
        }
    }
    if (live && showTiming) {
        val verdict = RhythmControlRules.timingLabel(cue.milliseconds)
        val locale = LocalConfiguration.current.locales[0]
        val unit = if (locale.language == "ru") "мс" else "ms"
        val estimate = String.format(locale, "%+.0f", cue.milliseconds)
        val tint = when (verdict) {
            "ON BEAT" -> Color(0xFF42F28C)
            "EARLY" -> accent
            else -> gold
        }
        Text("${tr(verdict)} · $estimate $unit", modifier = Modifier.graphicsLayer {
            alpha = if (reduced) 1f else ((.75 - age) * 6).toFloat().coerceIn(0f, 1f)
        }.background(Color.Black.copy(alpha = .48f), CircleShape).padding(horizontal = 8.dp, vertical = 3.dp),
            color = tint, fontSize = 11.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Black)
    }
}
