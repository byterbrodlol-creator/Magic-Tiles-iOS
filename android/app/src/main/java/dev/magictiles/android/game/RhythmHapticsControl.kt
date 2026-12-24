package dev.magictiles.android.game

import android.content.Context
import android.content.SharedPreferences
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.annotation.RequiresApi
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.settings.tr
import kotlin.math.roundToInt

internal class RhythmHapticsPreference(private val prefs: SharedPreferences) {
    private fun stored() = prefs.all[RhythmControlRules.VIBRATION_LEVEL]
    private fun legacy() = prefs.getBoolean(RhythmControlRules.LEGACY_HAPTICS, true)

    fun read() = RhythmControlRules.vibrationLevel(stored(), legacy())
    fun pulse(supported: Boolean): Int {
        val raw = stored()
        return RhythmControlRules.pulse(RhythmControlRules.vibrationLevel(raw, legacy()),
            supported, (raw as? Int)?.let { it in 0..10 } == true)
    }

    fun write(level: Int) {
        val next = level.coerceIn(0, 10)
        if (next != stored()) prefs.edit().putInt(RhythmControlRules.VIBRATION_LEVEL, next)
            .putBoolean(RhythmControlRules.LEGACY_HAPTICS, next != 0).apply()
    }
}

@RequiresApi(31)
private class ScaledTouchPulse(private val vibrator: Vibrator) {
    @Suppress("DEPRECATION")
    fun prepare(level: Int): () -> Unit {
        val effect = VibrationEffect.startComposition().addPrimitive(
            VibrationEffect.Composition.PRIMITIVE_TICK, level / 10f
        ).compose()
        if (Build.VERSION.SDK_INT >= 33) return modernTouch(vibrator, effect)
        // Android 12 maps assistance/sonification to touch feedback, not notifications or media.
        val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION).build()
        return { vibrator.vibrate(effect, attributes) }
    }
}

@RequiresApi(33)
private fun modernTouch(vibrator: Vibrator, effect: VibrationEffect): () -> Unit {
    val attributes = VibrationAttributes.Builder().setUsage(VibrationAttributes.USAGE_TOUCH).build()
    return { vibrator.vibrate(effect, attributes) }
}

@RequiresApi(31)
private fun scaledTouch(context: Context): ScaledTouchPulse? = runCatching {
    val device = context.getSystemService(VibratorManager::class.java)?.defaultVibrator ?: return null
    if (device.hasVibrator() && device.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_TICK))
        ScaledTouchPulse(device) else null
}.getOrNull()

@Suppress("DEPRECATION")
private fun hasAnyVibrator(context: Context): Boolean = runCatching {
    (context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator)?.hasVibrator() == true
}.getOrDefault(false)

@Composable internal fun GameVibrationControl(preference: RhythmHapticsPreference, level: Int, spectrum: Boolean,
                                               accent: Color, onChanged: () -> Unit) {
    val app = LocalContext.current.applicationContext
    val scaled = remember(app) { Build.VERSION.SDK_INT >= 31 && scaledTouch(app) != null }
    var value by remember(preference, level) { mutableIntStateOf(level) }
    fun set(next: Int) { preference.write(next); value = next; onChanged() }
    if (!scaled) {
        val hardware = remember(app){hasAnyVibrator(app)}
        if (!hardware) {
            GameSettingsHint(if (androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language == "ru")
                "Вибрация на этом устройстве недоступна." else "This device has no vibration motor.")
            return
        }
        val unavailable = if (androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language == "ru")
            "На этом устройстве вибрацию можно только включить или выключить."
            else "This device supports vibration on/off only."
        GameSettingToggle("Vibration", value > 0, spectrum, accent) { set(if (it) 10 else 0) }
        GameSettingsHint(unavailable)
        return
    }
    val title = tr("Vibration")
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f), fontSize = 15.sp, color = Color.White, fontWeight = FontWeight.Medium)
            Text("${value * 10}%", fontSize = 15.sp, color = RhythmSpectrum.Quiet)
        }
        GameFxSlider(title, value / 10f, 0f..1f, accent, spectrum,
            { set((it * 10).roundToInt()) }, {}, step = .1f, modifier = Modifier.testTag("rhythm-vibration-level"))
    }
}

@Suppress("DEPRECATION")
private fun legacyTouchEnabled(context: Context): Boolean =
    Settings.System.getInt(context.contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 0) != 0

/** Used at the three pre-existing scored feedback sites. No polling, queued repeats or system settings writes. */
@Composable internal fun rememberGameHapticPulse(enabled: Boolean, prefs: SharedPreferences): () -> Unit {
    val view = LocalView.current
    val app = LocalContext.current.applicationContext
    val fallback = LocalHapticFeedback.current
    return remember(view, app, fallback, enabled, prefs) {
        if (!enabled) return@remember {}
        val scaled = if (Build.VERSION.SDK_INT >= 31) scaledTouch(app) else null
        val level = RhythmHapticsPreference(prefs).pulse(scaled != null)
        if (level == 0) return@remember {}
        val custom = if (Build.VERSION.SDK_INT >= 31 && scaled != null && level > 0)
            runCatching { scaled.prepare(level) }.getOrNull() else null
        val fire: () -> Unit = {
            if (custom == null) fallback.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            else if (view.isHapticFeedbackEnabled &&
                (Build.VERSION.SDK_INT >= 33 || legacyTouchEnabled(app))) {
                if (runCatching { custom() }.isFailure) fallback.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        }
        fire
    }
}
