package com.cauarati.notchy.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.cauarati.notchy.R
import com.cauarati.notchy.core.TypeScale

/**
 * Android 15 keeps "Display over other apps" greyed out for an app installed from a file until the user allows restricted settings in
 * its App info ([com.cauarati.notchy.core.OverlayHelp]). Shown under the switch in Settings and on Home, only for such an install: the
 * steps in Android's own words, and a button for each of the two screens they need. [onDisplayOverApps] opens the overlay screen the
 * same way the switch does.
 */
@Composable
fun RestrictedSettingsHelp(onDisplayOverApps: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val t = tokens()
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.overlay_restricted_title), style = TypeScale.HEADLINE.style(t.text.c()))
        Text(stringResource(R.string.overlay_restricted_body), style = TypeScale.SECONDARY.style(t.textDim.c()))
        listOf(R.string.overlay_restricted_step_1, R.string.overlay_restricted_step_2, R.string.overlay_restricted_step_3).forEachIndexed { i, step ->
            Text("${i + 1}. ${stringResource(step)}", style = TypeScale.SECONDARY.style(t.text.c()))
        }
        // One per row: the screens' names are long in Spanish and Portuguese, and a pill keeps its label on one line.
        PillButton(stringResource(R.string.overlay_app_info), { openAppInfo(context) }, Modifier.fillMaxWidth().padding(top = 4.dp), PillKind.PRIMARY)
        PillButton(stringResource(R.string.overlay_display_over_apps), onDisplayOverApps, Modifier.fillMaxWidth())
    }
}

/** Android's App info page for Notchy, where ⋮ holds "Allow restricted settings". Back returns to Notchy. */
private fun openAppInfo(context: Context) {
    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
    if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    runCatching { context.startActivity(intent) }
}
