package net.potafree.shinphony.baselineprofile

import android.content.Intent
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.benchmark.macro.junit4.BaselineProfileRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Until
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Generates an ART Baseline Profile covering Shinphony's primary cold-start, Home,
 * Settings, and local sandbox Terminal GLES critical user journeys.
 */
@RunWith(AndroidJUnit4::class)
@RequiresApi(Build.VERSION_CODES.P)
class BaselineProfileGenerator {

    @get:Rule
    val baselineProfileRule = BaselineProfileRule()

    @Test
    fun generateBaselineProfile() {
        baselineProfileRule.collect(
            packageName = PACKAGE_NAME,
            includeInStartupProfile = true,
        ) {
            // 1. Cold start to Home screen.
            pressHome()
            startActivityAndWait()
            device.wait(Until.hasObject(By.pkg(PACKAGE_NAME).depth(0)), LAUNCH_TIMEOUT_MS)
            device.waitForIdle()

            // 2. Navigate to Settings if the Settings entry is visible on Home, then return.
            val settingsTarget = device.findObject(By.descContains("Settings"))
                ?: device.findObject(By.text("Settings"))
            if (settingsTarget != null) {
                settingsTarget.click()
                device.waitForIdle()
                device.pressBack()
                device.waitForIdle()
            }

            // 3. Exercise Terminal GLES + Ghostty VT + KeyBar via the local sandbox intent.
            killProcess()
            val sandboxIntent = Intent(Intent.ACTION_MAIN).apply {
                setClassName(PACKAGE_NAME, "$PACKAGE_NAME.MainActivity")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                putExtra(EXTRA_START_SANDBOX, true)
            }
            startActivityAndWait(sandboxIntent)
            device.wait(Until.hasObject(By.pkg(PACKAGE_NAME).depth(0)), LAUNCH_TIMEOUT_MS)
            device.waitForIdle()
        }
    }

    companion object {
        private const val PACKAGE_NAME = "net.potafree.shinphony"
        private const val EXTRA_START_SANDBOX = "shinphony.start_sandbox"
        private const val LAUNCH_TIMEOUT_MS = 5_000L
    }
}
