// Ported from Bombocut/Home/AboutView.swift (iOS 1.3.2): version, privacy and the credits the speech model's and
// libraries' licenses ask for (the Android ones: sherpa-onnx runs the model, Media3 plays and exports).
package cz.krechler.bombocut.home

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Purchases
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc

/** Where feedback goes and the privacy policy (the same as iOS Support). */
object Support {
    const val email = "bombocut.support@gmail.com"
    const val privacyURL = "https://krechkry.github.io/strih/privacy.html"

    fun mail(context: android.content.Context, version: String) {
        val i = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:$email")).apply {
            putExtra(Intent.EXTRA_SUBJECT, "BOMBOCUT $version feedback")
            putExtra(Intent.EXTRA_TEXT, "\n\n\n---\nAndroid ${android.os.Build.VERSION.RELEASE}")
        }
        runCatching { context.startActivity(i) }
    }

    fun open(context: android.content.Context, url: String) {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
    }
}

@Composable
fun AboutView(onDone: () -> Unit) {
    val context = LocalContext.current
    val access by Purchases.access.collectAsState()
    val version = remember(context) {
        runCatching {
            val i = context.packageManager.getPackageInfo(context.packageName, 0)
            "${i.versionName} (${i.longVersionCode})"
        }.getOrDefault("?")
    }
    HomeScreen(loc("About"), onDone) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("BOMBOCUT", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black)
            Text(version, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
        }
        Block("Made by a filmmaker in Czechia.", "BOMBOCUT is made by one filmmaker. Buying it keeps the updates coming, and your feedback actually matters.")
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill("Send feedback", Icons.Filled.Email) { Support.mail(context, version) }
            if (access != Purchases.Access.Owned) Pill("Restore purchase", Icons.Filled.Refresh) { Purchases.restore() }
        }
        if (access == Purchases.Access.Owned) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Filled.Verified, null, tint = Theme.accent, modifier = Modifier.size(18.dp))
            Text(loc("Bought. Thank you!"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Block("Privacy", "Everything runs offline on your phone, using its battery and chip. No cloud, no account, no analytics, no data collection. Your videos, captions and projects never leave your phone. The internet is used only to download the speech model once, and to check your purchase with Google Play.")
            Pill("Privacy policy", Icons.Filled.PanTool) { Support.open(context, Support.privacyURL) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Block("Credits", null)
            Credit("Parakeet TDT 0.6B v3", "NVIDIA. Speech recognition model. License: CC BY 4.0.")
            Credit("Parakeet Ultra", "Moondream. Further training of Parakeet TDT v3, converted to ONNX (int8) for sherpa-onnx. License: CC BY 4.0.")
            Credit("sherpa-onnx", "k2-fsa. Runs the speech model on the phone. License: Apache 2.0.")
            Credit("DPDFNet", "Ceva. Noise removal for speech (Speech > Remove noise), from the DeepFilterNet family, run by sherpa-onnx. License: Apache 2.0.")
            Credit("CED", "Xiaomi. Hears speech and music for Auto Mix, run by sherpa-onnx. Labels: AudioSet (Google, CC BY 4.0). License: Apache 2.0.")
            Credit("AndroidX Media3", "Google. Plays and exports the video. License: Apache 2.0.")
            Credit("Inter", "Rasmus Andersson. The app's font. License: SIL Open Font License 1.1.")
            Text(loc("Made in Czechia."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        }
    }
}

@Composable
private fun Block(title: String, text: String?) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(loc(title).uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        text?.let { Text(loc(it), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp) }
    }
}

@Composable
private fun Pill(title: String, icon: ImageVector, action: () -> Unit) {
    TextButton(action, Modifier.height(38.dp).background(Theme.panel2, RoundedCornerShape(50))) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(16.dp))
        Text("  " + loc(title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
    }
}

@Composable
private fun Credit(name: String, text: String) {
    Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(12.dp)).padding(12.dp),
           verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        Text(loc(text), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    }
}
