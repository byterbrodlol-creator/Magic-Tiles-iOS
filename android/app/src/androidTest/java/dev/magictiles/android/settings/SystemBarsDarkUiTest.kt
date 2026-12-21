package dev.magictiles.android.settings

import androidx.core.view.WindowCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.MainActivity
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SystemBarsDarkUiTest {
    @Test fun darkAppDoesNotInheritDarkSystemGlyphsFromDeviceLightMode() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val bars = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
                assertFalse("A dark surface needs light status glyphs", bars.isAppearanceLightStatusBars)
                assertFalse("A dark surface needs light navigation glyphs", bars.isAppearanceLightNavigationBars)
            }
        }
    }
}
