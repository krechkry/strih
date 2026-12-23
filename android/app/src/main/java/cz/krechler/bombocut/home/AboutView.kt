// Ported from Bombocut/Home/AboutView.swift: version, privacy, and the credits the licenses of the models and libraries ask
// for (the ones the Android app really uses).
package cz.krechler.bombocut.home

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Purchases
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc

/** Where feedback goes and the privacy policy (iOS Support). */
object Support {
    const val email = "bombocut.support@gmail.com"
    const val privacy = "https://krechkry.github.io/strih/privacy.html"

    fun version(context: Context): Pair<String, Long> = runCatching {
        val p = context.packageManager.getPackageInfo(context.packageName, 0)
        (p.versionName ?: "?") to p.longVersionCode
    }.getOrDefault("?" to 0L)

    /** A mail to write, with the versions under it. */
    fun mail(version: String): Uri = Uri.parse("mailto:$email?subject=" + Uri.encode("BOMBOCUT $version feedback") +
        "&body=" + Uri.encode("\n\n\n---\nAndroid ${android.os.Build.VERSION.RELEASE}, ${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}"))

    /** Opens a mail app or the browser; a phone with neither says so. */
    fun open(context: Context, uri: Uri) {
        val i = Intent(if (uri.scheme == "mailto") Intent.ACTION_SENDTO else Intent.ACTION_VIEW, uri)
        runCatching { context.startActivity(i) }.onFailure {
            android.widget.Toast.makeText(context, if (uri.scheme == "mailto") email else uri.toString(), android.widget.Toast.LENGTH_LONG).show()
        }
    }
}

/** Name, then who made it, what for and its license. */
private val credits = listOf(
    "Parakeet TDT 0.6B v3" to "NVIDIA. Speech recognition model. License: CC BY 4.0.",
    "Parakeet Ultra" to "Moondream. Further training of Parakeet TDT v3, converted to ONNX by tpmaerk. License: CC BY 4.0.",
    "sherpa-onnx" to "k2-fsa. Runs the speech model on the phone. License: Apache 2.0.",
    "ONNX Runtime" to "Microsoft. Runs the models on the phone. License: MIT.",
    "GTCRN" to "Xiaobin Rong. Noise removal for speech. License: MIT.",
    "Robust Video Matting" to "Peter Lin and ByteDance. Finds people in the picture. License: GPL 3.0.",
    "U2-Net" to "Xuebin Qin and others. Finds the main subject. License: Apache 2.0.",
    "EfficientSAM" to "Meta Platforms, Inc. Masks of painted objects. License: Apache 2.0.",
    "BlazeFace" to "Google. Finds faces and eyes for the censors. License: Apache 2.0.",
    "FrequencyWords" to "Hermit Dave, from OpenSubtitles. Czech words for captions. License: CC BY-SA 4.0.",
    "Firefox Translations" to "Mozilla. Caption translation models, downloaded per language. License: MPL 2.0.",
    "bergamot-translator" to "Mozilla and the Bergamot project. The offline translation engine. License: MPL 2.0.",
    "Google Fonts" to "The fonts for texts and captions, by their designers. License: SIL Open Font License 1.1 (Luckiest Guy and Ultra: Apache 2.0).",
    "AndroidX Media3, Jetpack Compose" to "Google. Playback, export and the screens. License: Apache 2.0.",
)

@Composable
fun AboutView(done: () -> Unit) {
    val context = LocalContext.current
    val access by Purchases.access.collectAsState()
    val (version, build) = Support.version(context)
    FullPage("About", done) {
        Column {
            Text("BOMBOCUT", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black)
            Text("$version ($build)", color = Theme.muted, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        }
        Block("Made by a filmmaker in Czechia.", "BOMBOCUT is made by one filmmaker. Buying it keeps the updates coming, and your feedback actually matters.")
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill("Send feedback", Icons.Filled.Email) { Support.open(context, Support.mail(version)) }
            if (access != Purchases.Access.Owned) Pill("Restore purchase", Icons.Filled.Refresh) { Purchases.restore() }
        }
        if (access == Purchases.Access.Owned) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Filled.Verified, null, tint = Theme.accent, modifier = Modifier.size(18.dp))
            Text(loc("Bought. Thank you!"), color = Theme.accent, fontSize = 15.sp, fontWeight = FontWeight.Bold)
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Block("Privacy", "Everything runs offline on your phone, using its battery and chip. No cloud, no account, no analytics, no data collection. Your videos, captions and projects never leave your phone. The internet is used only to download the speech model once (from GitHub or Hugging Face), caption translation models for the languages you pick (from Mozilla), and to check your purchase with Google Play.")
            Pill("Privacy policy", Icons.Filled.PanTool) { Support.open(context, Uri.parse(Support.privacy)) }
        }
        PageGroup("Credits") {
            for ((name, text) in credits) Column(Modifier.fillMaxWidth().background(Theme.panel, RoundedCornerShape(12.dp)).padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(name, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                Text(loc(text), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        Text(loc("Made in Czechia."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun Block(title: String, text: String) = Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
    SmallTitle(title)
    Text(loc(text), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
}
