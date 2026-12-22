// Ported from Bombocut/Helper/HelperSandbox.swift. The practice editor sits over the app's own screen in the same window
// (MainActivity puts it there), on iOS it has a window of its own.
package cz.krechler.bombocut.helper

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.editor.EditorView
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.hypot

/**
 * Bombo's practice project ("simulace", Krystof 2026-12-15). Hands-on guides need things the user's own
 * project may not have (two clips for a cut, a song for the sound tools), so they run in a project of Bombo's
 * own: the real editor over the app, with a few small made-up clips. The user's project stays exactly as it was:
 * the practice project lives only in memory (`ProjectStore(persist = false)`), its clips are Bombo's own files,
 * and nothing is exported.
 *
 * In: a dark gray curtain grows out of Bombo, he bounces on it, then it fades gently into the practice editor.
 * A soft lime line around the screen shows you're practising. Out: the curtain once more, then the user's own
 * screen, untouched.
 */
object HelperSandbox {
    enum class Phase {
        OFF,
        /** The curtain is coming up (or the practice clips are still being made under it). */
        ENTERING,
        /** Practising: the practice editor is on screen. */
        ON,
        /** The curtain is up again on the way out. */
        LEAVING,
    }

    class Session(val project: Project, val store: ProjectStore)

    private val scope = CoroutineScope(SupervisorJob() + AndroidUiDispatcher.Main)

    var phase by mutableStateOf(Phase.OFF); private set
    /** The curtain: 0 gone, 1 the whole screen. */
    internal val curtain = Animatable(0f)
    /** Where the curtain grows from (Bombo). */
    var origin = HPoint(200f, 120f); private set
    /** The curtain says goodbye instead of hello. */
    var goodbye by mutableStateOf(false); private set
    /** The guide got to its end: the goodbye says well done. */
    var praise by mutableStateOf(false); private set
    /** The practice project while its editor is up. */
    var session by mutableStateOf<Session?>(null); private set
    private var job: Job? = null

    val active get() = phase != Phase.OFF

    /** How long the curtain takes to cover the screen, and to fade away. */
    private const val coverTime = 550L
    private const val fadeTime = 600

    /** Makes the practice clips ahead (the list of guides just opened), quietly. */
    fun prepare() { scope.launch { runCatching { HelperPractice.prepare() } } }

    /** Opens the practice project, then `ready` starts the guide in it. */
    fun enter(from: HPoint?, ready: () -> Unit) {
        job?.cancel()
        if (phase == Phase.ON && session != null) { ready(); return }
        origin = from ?: HPoint(Helper.screen.w - 40, 90f)
        goodbye = false
        phase = Phase.ENTERING
        job = scope.launch {
            val up = launch { curtain.animateTo(1f, spring(dampingRatio = 0.72f, stiffness = 130f)) }
            val began = Helper.now()
            val made = HelperPractice.project()
            // the curtain covers the screen and Bombo lands on it before the practice editor shows
            val left = coverTime + 550 - ((Helper.now() - began) * 1000).toLong()
            if (left > 0) delay(left)
            up.cancel()
            curtain.snapTo(1f)
            if (phase != Phase.ENTERING) return@launch
            session = Session(made, ProjectStore(persist = false).also { it.save(made) })
            HelperAnchors.practice = true
            // the editor lays itself out (and marks its controls) under the curtain
            delay(500)
            if (phase != Phase.ENTERING) return@launch
            phase = Phase.ON
            launch { curtain.animateTo(0f, tween(fadeTime, easing = FastOutSlowInEasing)) }
            ready()
        }
    }

    /** Back to the user's own screen: the curtain once more, the practice editor goes, the curtain fades. */
    fun leave(done: Boolean = false) {
        if (phase == Phase.OFF || phase == Phase.LEAVING) return
        job?.cancel()
        goodbye = true
        praise = done
        phase = Phase.LEAVING
        job = scope.launch {
            if (session == null) curtain.animateTo(0f, tween(300)) else {
                curtain.animateTo(1f, tween(300, easing = FastOutLinearInEasing))
                // long enough to read the goodbye and see Bombo hop
                delay(900)
                HelperAnchors.practice = false
                session = null
                curtain.animateTo(0f, tween(fadeTime, easing = FastOutSlowInEasing))
            }
            phase = Phase.OFF
        }
    }
}

/** The practice editor over the app's own screen, while it's up: the real editor on Bombo's own project. Back ends
 *  the practice. */
@Composable
fun HelperPracticeEditor() {
    val s = HelperSandbox.session ?: return
    key(s) {
        // the clickable: touches on its empty spots don't reach the user's own editor under it
        Box(Modifier.fillMaxSize().background(Theme.bg).clickable(interactionSource = null, indication = null) {}) {
            CompositionLocalProvider(LocalHelperPractice provides true) { EditorView(s.project, s.store) { Helper.close() } }
        }
    }
}

/** The curtain in and out of the practice project, in Bombo's style: a dark gray circle shoots out of Bombo
 *  and fills the screen, the lime Bombo drops onto it, squashes and hops, then it all fades gently. */
@Composable
internal fun HelperCurtain() {
    val k = HelperSandbox.curtain.value
    if (k <= 0.001f) return
    val out = HelperSandbox.goodbye
    // dark gray, so the lime Bombo stands out on his own (no outline, no shadow)
    val gray = Color(0.17f, 0.175f, 0.19f)
    Box(Modifier.fillMaxSize().clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            // out: the whole screen goes gray, softly (no circle: the editor is left, not entered)
            if (out) drawRect(gray, alpha = k.coerceIn(0f, 1f)) else {
                val o = Offset(HelperSandbox.origin.x * density, HelperSandbox.origin.y * density)
                // far enough to cover the furthest corner from where it grows
                val reach = listOf(0f to 0f, size.width to 0f, 0f to size.height, size.width to size.height).maxOf { hypot(it.first - o.x, it.second - o.y) }
                drawCircle(gray, reach * k, o, alpha = (k * 3).coerceIn(0f, 1f))
            }
        }
        if (k > 0.02f) Column(Modifier.alpha(((k - 0.55f) / 0.45f).coerceIn(0f, 1f)).padding(horizontal = 36.dp),
                              horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            key(out) { BomboJump(out) }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(loc(if (!out) "Practice time!" else if (HelperSandbox.praise) "Nice work! Back we go." else "Back we go."),
                     color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center)
                if (!out) Text(loc("This is my practice project, try anything. Your own project stays just as it is."),
                               color = Color.White.copy(alpha = 0.75f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            }
        }
    }
}

/** Bombo, big, on the curtain: drops in, squashes on landing and hops twice. */
@Composable
private fun BomboJump(goodbye: Boolean) {
    val y = remember { Animatable(if (goodbye) 0f else -260f) }
    val squash = remember { Animatable(0f) }
    val land = if (goodbye) 50 else 420
    LaunchedEffect(Unit) {
        launch {
            y.animateTo(0f, keyframes {
                durationMillis = land + 820
                0f at land using FastOutSlowInEasing
                -46f at land + 260 using FastOutSlowInEasing
                0f at land + 480 using FastOutSlowInEasing
                -18f at land + 660 using FastOutSlowInEasing
            })
        }
        squash.animateTo(0f, keyframes {
            durationMillis = land + 860
            (if (goodbye) 0f else -0.12f) at land - 40
            0.24f at land + 40
            -0.1f at land + 240
            0f at land + 440
            0.14f at land + 520
        })
    }
    Canvas(Modifier.size(120.dp).graphicsLayer {
        translationY = y.value * density
        scaleX = 1 + squash.value; scaleY = 1 - squash.value
        transformOrigin = TransformOrigin(0.5f, 1f)
    }) {
        val d = density
        drawCircle(Theme.accent)
        // the happy eyes
        for (x in listOf(27f, 71f)) drawPath(Path().apply {
            moveTo(x * d, 55 * d)
            quadraticTo((x + 11) * d, 35 * d, (x + 22) * d, 55 * d)
        }, Color.Black.copy(alpha = 0.85f), style = Stroke(6 * d, cap = StrokeCap.Round))
    }
}
