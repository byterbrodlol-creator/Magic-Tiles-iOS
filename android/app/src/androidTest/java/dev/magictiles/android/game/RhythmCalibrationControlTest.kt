package dev.magictiles.android.game

import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.settings.MagicStrings
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Synthetic offline view fixture: none of these callbacks opens AudioTrack or resolves real devices. */
@RunWith(AndroidJUnit4::class)
class RhythmCalibrationControlTest {
    @get:Rule val compose = createComposeRule()

    @Test fun spectrumCalibrationDisablesAdjustmentDuringTrialAndCommitsOnlyOnSave() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        fun t(key: String) = MagicStrings.translate(context, key)
        var open by mutableStateOf(true)
        var running by mutableStateOf(false)
        var offset by mutableFloatStateOf(0f)
        var saved: Float? = null
        var count by mutableIntStateOf(0)
        compose.setContent {
            if (open) CalibrationSheet(true, Color.Cyan, Color.Black, "Synthetic output", true, offset, true,
                "", count, running, { offset = it }, {}, { running = true; count = 8 }, { running = false; count = 0 },
                { offset = 0f }, { saved = offset; open = false }, { open = false })
        }
        val fill = compose.onNodeWithTag("route-timing-offset")
        fill.performScrollTo().assertIsEnabled().performSemanticsAction(SemanticsActions.SetProgress) { it(83f) }
        compose.runOnIdle { assertEquals(85f, offset, 0f); assertNull(saved) }
        compose.onNodeWithTag("route-timing-metronome").performScrollTo().performClick()
        compose.onNodeWithTag("route-timing-beats").assertRangeInfoEquals(androidx.compose.ui.semantics.ProgressBarRangeInfo(8f, 0f..16f, 15))
        fill.assertIsNotEnabled()
        compose.onNodeWithTag("route-timing-save").assertIsNotEnabled()
        compose.onNodeWithContentDescription(t("Cancel test")).performScrollTo().performClick()
        fill.assertIsEnabled()
        compose.onNodeWithTag("route-timing-save").performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithTag("route-timing").assertDoesNotExist()
        compose.runOnIdle { assertEquals(85f, saved!!, 0f) }
    }

    @Test fun legacyCloseDiscardsUnsavedOffset() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        var open by mutableStateOf(true)
        var saved = false
        compose.setContent {
            if (open) CalibrationSheet(false, Color.Cyan, Color.Black, "Synthetic output", false, 85f, false,
                "", 0, false, {}, {}, {}, {}, {}, { saved = true }, { open = false })
        }
        compose.onNodeWithContentDescription(MagicStrings.translate(context, "Close")).performClick()
        compose.onNodeWithTag("route-timing").assertDoesNotExist()
        compose.runOnIdle { assertFalse(saved) }
    }

    @Test fun explicitVibrationLevelsCanBeOpenedAgainAndOlderBooleanFollowsThem() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val name = "synthetic-rhythm-haptics-" + java.util.UUID.randomUUID()
        val prefs = context.getSharedPreferences(name, android.content.Context.MODE_PRIVATE)
        try {
            prefs.edit().putBoolean(RhythmControlRules.LEGACY_HAPTICS, false).commit()
            val control = RhythmHapticsPreference(prefs)
            assertEquals(0, control.read())
            assertFalse(prefs.contains(RhythmControlRules.VIBRATION_LEVEL))
            control.write(6)
            assertTrue(prefs.getBoolean(RhythmControlRules.LEGACY_HAPTICS, false))
            assertEquals(6, RhythmHapticsPreference(prefs).read())
            control.write(0)
            assertFalse(prefs.getBoolean(RhythmControlRules.LEGACY_HAPTICS, true))
            assertEquals(0, RhythmHapticsPreference(prefs).read())
        } finally {
            context.deleteSharedPreferences(name)
        }
    }

    @Test fun changingHitColorKeepsPickerOpenAndPersistsTheRenderingKey() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        fun t(key: String) = MagicStrings.translate(context, key)
        val name = "synthetic-rhythm-impact-" + java.util.UUID.randomUUID()
        val preferences = context.getSharedPreferences(name, android.content.Context.MODE_PRIVATE)
        try {
            compose.setContent { GameImpactOptions(Color.Cyan, true, preferences) }
            val picker = compose.onNodeWithTag("rhythm-hit-colors")
            picker.performClick()
            compose.onNodeWithContentDescription(t("Blue")).assertIsNotSelected().performClick().assertIsSelected()
            compose.onNodeWithContentDescription(t("Judgment")).performClick().assertIsSelected()
            compose.runOnIdle {
                assertEquals("Judgment", preferences.getString("hitColor", null))
                assertFalse(preferences.contains("impactFlashes"))
            }
            picker.performClick()
            compose.onNodeWithContentDescription(t("Blue")).assertDoesNotExist()
        } finally {
            context.deleteSharedPreferences(name)
        }
    }
}
