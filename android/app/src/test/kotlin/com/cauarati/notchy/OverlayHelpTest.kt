package com.cauarati.notchy

import android.content.pm.PackageInstaller
import android.os.Build
import com.cauarati.notchy.core.OverlayHelp
import com.cauarati.notchy.core.OverlayHelp.Kind
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayHelpTest {
    private val fromAFile = listOf(OverlayHelp.SOURCE_DOWNLOADED_FILE, OverlayHelp.SOURCE_LOCAL_FILE)

    /** PACKAGE_SOURCE_UNSPECIFIED, OTHER (what `adb install` records) and STORE, and a phone that cannot say. */
    private val notFromAFile = listOf(0, 1, 2, null)

    @Test fun theNumbersAreAndroidsOwn() {
        assertEquals(PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE, OverlayHelp.SOURCE_LOCAL_FILE)
        assertEquals(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE, OverlayHelp.SOURCE_DOWNLOADED_FILE)
        assertEquals(PackageInstaller.PACKAGE_SOURCE_UNSPECIFIED, 0)
        assertEquals(PackageInstaller.PACKAGE_SOURCE_OTHER, 1)
        assertEquals(PackageInstaller.PACKAGE_SOURCE_STORE, 2)
        assertEquals(Build.VERSION_CODES.VANILLA_ICE_CREAM, OverlayHelp.RESTRICTED_FROM_SDK)
    }

    @Test fun anApkFromAFileOnAndroid15ShowsTheRestrictedSettingsSteps() {
        // Regression: the APK from GitHub Releases on Android 15 got a greyed-out switch, and Notchy only said "Allow".
        for (source in fromAFile) for (sdk in listOf(35, 36)) {
            assertEquals("source $source, API $sdk", Kind.RESTRICTED, OverlayHelp.kind(wished = true, permitted = false, sdk = sdk, packageSource = source))
        }
    }

    @Test fun aStoreInstallAdbOrAnUnknownSourceKeepsThePlainHint() {
        for (source in notFromAFile) for (sdk in listOf(33, 34, 35, 36)) {
            assertEquals("source $source, API $sdk", Kind.ALLOW, OverlayHelp.kind(wished = true, permitted = false, sdk = sdk, packageSource = source))
        }
    }

    @Test fun android13And14DoNotRestrictTheOverlaySoThePlainHintStays() {
        // Their restricted settings are accessibility and notification access only: there is no ⋮ item to send the user to.
        for (source in fromAFile) for (sdk in listOf(30, 31, 32, 33, 34)) {
            assertEquals("source $source, API $sdk", Kind.ALLOW, OverlayHelp.kind(wished = true, permitted = false, sdk = sdk, packageSource = source))
            assertFalse(OverlayHelp.restricted(sdk, source))
        }
    }

    @Test fun nothingIsSaidWhileTheSwitchIsOffOrOnceAndroidAllowsIt() {
        for (source in fromAFile + notFromAFile) for (sdk in listOf(30, 33, 35)) {
            assertEquals(Kind.NONE, OverlayHelp.kind(wished = false, permitted = false, sdk = sdk, packageSource = source))
            assertEquals(Kind.NONE, OverlayHelp.kind(wished = false, permitted = true, sdk = sdk, packageSource = source))
            assertEquals(Kind.NONE, OverlayHelp.kind(wished = true, permitted = true, sdk = sdk, packageSource = source))
        }
    }

    @Test fun theStepsGoAwayAsSoonAsTheSwitchIsAllowed() {
        val source = OverlayHelp.SOURCE_DOWNLOADED_FILE
        // The user turned the switch on and came back from Android's screen: greyed out, still refused.
        assertEquals(Kind.RESTRICTED, OverlayHelp.kind(wished = true, permitted = false, sdk = 35, packageSource = source))
        // App info → ⋮ → Allow restricted settings, then the switch: allowed.
        assertEquals(Kind.NONE, OverlayHelp.kind(wished = true, permitted = true, sdk = 35, packageSource = source))
    }

    private fun src(name: String) = File("src/main/kotlin/com/cauarati/notchy/$name").readText()

    @Test fun theInstallSourceIsReadOnlyWhereAndroidHasIt() {
        val model = src("app/AppModel.kt")
        val read = model.substringAfter("val packageSource").substringBefore("\n\n")
        assertTrue(read, read.contains("Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU"))
        assertTrue(read, read.contains("getInstallSourceInfo(context.packageName).packageSource"))
        assertTrue("a failed lookup is the plain hint, never a crash", read.contains("runCatching"))
        assertTrue(model.contains("OverlayHelp.kind(overlayWished, overlayPermission, Build.VERSION.SDK_INT, packageSource)"))
    }

    @Test fun theStepsShowUnderTheSwitchAndOnHomeWithTheirTwoScreens() {
        val help = src("ui/RestrictedSettings.kt")
        assertTrue(help.contains("Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse(\"package:"))
        for (s in listOf("overlay_restricted_title", "overlay_restricted_body", "overlay_restricted_step_1", "overlay_restricted_step_2", "overlay_restricted_step_3", "overlay_app_info", "overlay_display_over_apps")) {
            assertTrue("the help says $s", help.contains("R.string.$s"))
        }
        assertTrue(src("ui/SettingsScreens.kt").contains("if (model.overlayHelp == OverlayHelp.Kind.RESTRICTED) RestrictedSettingsHelp("))
        val home = src("MainActivity.kt")
        assertTrue(home.contains("OverlayHelp.Kind.RESTRICTED -> item {"))
        assertTrue("a store install keeps today's hint", home.contains("OverlayHelp.Kind.ALLOW -> item { Box(Modifier.padding(horizontal = Gutter)) { OverlayHint(onOverlay) } }"))
    }
}
