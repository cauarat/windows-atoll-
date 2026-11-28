package com.cauarati.notchy.core

/**
 * What Notchy says when "Show Mochi over other apps" is on but Android still refuses "Display over other apps".
 *
 * From Android 15 that switch is a restricted setting for an app installed from a file, which is how Notchy for Android ships (an APK
 * from GitHub Releases): Android shows it greyed out, and tapping it only says the setting is unavailable. The user first allows
 * restricted settings in the app's App info, under ⋮. That menu item appears only once the greyed-out switch has been tapped, so the
 * way in always starts at "Display over other apps".
 *
 * Android 13 and 14 restrict only accessibility and notification access, so there the plain hint is right. So is it for a store
 * install, an `adb install` (Android records it as "other") and a phone that cannot say how the app was installed.
 * Android's rule is EnhancedConfirmationService (packages/modules/Permission), whose protected settings include
 * OPSTR_SYSTEM_ALERT_WINDOW.
 */
object OverlayHelp {
    enum class Kind {
        /** Nothing to say: the switch is off, or the permission is there. */
        NONE,

        /** The plain hint: one button to Android's "Display over other apps" screen. */
        ALLOW,

        /** The steps: tap the greyed-out switch once, App info → ⋮ → Allow restricted settings, then the switch again. */
        RESTRICTED,
    }

    /** PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE and PACKAGE_SOURCE_DOWNLOADED_FILE (API 33): the APK was opened from a file. */
    const val SOURCE_LOCAL_FILE = 3
    const val SOURCE_DOWNLOADED_FILE = 4

    /** Android 15: the first version whose "Display over other apps" is a restricted setting. */
    const val RESTRICTED_FROM_SDK = 35

    /**
     * [wished]: the user turned the switch on (saved at the tap, before Android's screen opens). [permitted]: canDrawOverlays.
     * [packageSource]: InstallSourceInfo.packageSource, or null when Android cannot say (before API 33, or the lookup failed).
     */
    fun kind(wished: Boolean, permitted: Boolean, sdk: Int, packageSource: Int?): Kind = when {
        !wished || permitted -> Kind.NONE
        restricted(sdk, packageSource) -> Kind.RESTRICTED
        else -> Kind.ALLOW
    }

    /** Android keeps "Display over other apps" greyed out for this install until restricted settings are allowed. */
    fun restricted(sdk: Int, packageSource: Int?): Boolean =
        sdk >= RESTRICTED_FROM_SDK && (packageSource == SOURCE_LOCAL_FILE || packageSource == SOURCE_DOWNLOADED_FILE)
}
