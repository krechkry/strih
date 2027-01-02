// Ported from Bombocut/Editor/GifMakerSheet.swift (iOS 1.5 26): Create your own GIF. Pick the part of a video (start and
// length, up to 5 s), what to cut out (People or Main subject, like the Mask panel), see the cut-out on a checkerboard,
// then Create. The GIF goes to Mine and on the video at the playhead. Everything on the phone (engine/GifMaker.kt).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.GifMaker
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.MyGifs
import cz.krechler.bombocut.model.SubjectMask
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** `done` gets the finished GIF, kept in Mine. The video was copied in only for this: it goes when the view does. */
@Composable
fun GifMakerView(video: File, close: () -> Unit, done: (MyGifs.Item) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var duration by remember { mutableDoubleStateOf(0.0) }
    var start by remember { mutableDoubleStateOf(0.0) }
    var length by remember { mutableDoubleStateOf(3.0) }
    var kind by remember { mutableStateOf(SubjectMask.Kind.person) }
    // the start the picture is made for (it follows the slider when the finger lifts)
    var shownStart by remember { mutableDoubleStateOf(0.0) }
    var picture by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
    var looking by remember { mutableStateOf(true) }
    var progress by remember { mutableStateOf<Double?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(video) {
        duration = withContext(Dispatchers.IO) { Media.probe(video)?.duration } ?: 0.0
        length = minOf(3.0, maxOf(0.5, duration))
    }
    // the cut-out of the frame at the start
    LaunchedEffect(video, shownStart, kind) {
        looking = true
        picture = GifMaker.preview(context, video, shownStart, kind)
        looking = false
    }
    DisposableEffect(video) { onDispose { video.delete() } }

    fun create() {
        failure = null
        progress = 0.0
        val s = start; val l = minOf(length, maxOf(0.5, duration - start)); val k = kind
        scope.launch {
            try {
                val item = GifMaker.make(context, video, s, l, k) { f -> scope.launch { if (progress != null) progress = f } }
                    .let { data -> withContext(Dispatchers.IO) { MyGifs.shared.add(data, made = true) } }
                progress = null
                if (item == null) failure = GifMaker.Failure.CANT_WRITE else done(item)
            } catch (e: CancellationException) {
                progress = null
                throw e
            } catch (e: Exception) {
                progress = null
                failure = (e as? GifMaker.Failure)?.message ?: GifMaker.Failure.CANT_WRITE
            }
        }
    }

    Dialog(close, DialogProperties(usePlatformDefaultWidth = false)) {
        cz.krechler.bombocut.app.LightBarIcons()
        Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, loc("Back"), tint = Color.White) }
                Text(loc("Create your own"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center,
                     modifier = Modifier.weight(1f))
                Spacer(Modifier.width(48.dp))
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Box(Modifier.fillMaxWidth().height(260.dp).clip(RoundedCornerShape(14.dp)), contentAlignment = Alignment.Center) {
                    Checkerboard()
                    picture?.let { b -> Canvas(Modifier.fillMaxSize()) { drawFitted(b) } }
                    if (looking || progress != null) CircularProgressIndicator(color = Color.White)
                }
                // Cut out: People / Main subject
                Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(9.dp)).padding(2.dp)) {
                    for (k in SubjectMask.Kind.offered) {
                        val on = kind == k
                        Text(loc(k.title), color = Color.White, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium, fontSize = 13.sp, textAlign = TextAlign.Center,
                             modifier = Modifier.weight(1f).background(if (on) Color.White.copy(alpha = 0.22f) else Color.Transparent, RoundedCornerShape(7.dp))
                                 .clickable(enabled = progress == null) { kind = k }.padding(vertical = 8.dp))
                    }
                }
                ValueRow("Start", start)
                BSlider(start, 0.0..maxOf(0.01, duration - 0.2), { s ->
                    if (duration > 0.2) {
                        start = s
                        if (s + length > duration) length = maxOf(0.5, minOf(GifMaker.MAX_LENGTH, duration - s))
                    }
                }, { shownStart = start })
                ValueRow("Length", length)
                BSlider(length, 0.5..GifMaker.MAX_LENGTH, { length = it })
                failure?.let { Text(loc(it), color = Color(0xFFFF9F0A), fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }
                val p = progress
                Row(Modifier.fillMaxWidth().height(50.dp).background(Theme.accent, RoundedCornerShape(14.dp))
                        .clickable(enabled = p == null && duration > 0) { create() }.padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                    if (p != null) {
                        LinearProgressIndicator(progress = { p.toFloat() }, color = Color.Black, trackColor = Color.Black.copy(alpha = 0.2f), modifier = Modifier.weight(1f))
                        Text("${(p * 100).toInt()} %", color = Color.Black, fontWeight = FontWeight.Bold)
                    } else {
                        Icon(Icons.Filled.AutoFixHigh, null, tint = Color.Black)
                        Text(loc("Create GIF"), color = Color.Black, fontWeight = FontWeight.Bold)
                    }
                }
                Text(loc("Bombocut cuts the subject out of every frame on your phone. Offline, nothing leaves it."), color = Theme.muted, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun ValueRow(title: String, seconds: Double) = Row(Modifier.fillMaxWidth()) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, modifier = Modifier.weight(1f))
    Text(fmt("%.1f s", seconds), color = Theme.muted, fontSize = 15.sp)
}

/** Grey and dark squares behind a see-through picture. */
@Composable
private fun Checkerboard() = Canvas(Modifier.fillMaxSize().background(Theme.panel2)) {
    val s = 12.dp.toPx()
    for (y in 0..(size.height / s).toInt()) for (x in 0..(size.width / s).toInt())
        if ((x + y) % 2 == 0) drawRect(Color.White.copy(alpha = 0.08f), Offset(x * s, y * s), Size(s, s))
}
