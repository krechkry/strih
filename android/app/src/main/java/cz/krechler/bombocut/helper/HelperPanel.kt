// Ported from Bombocut/Helper/HelperOverlay.swift (HelperPanel, HelperFactCard, HelperAnswerView).
package cz.krechler.bombocut.helper

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import kotlin.math.min

/** The list of guides that the help button opens, with a search field and the answers. `top`: where this window starts
 *  on the screen (dp). */
@Composable
internal fun HelperPanel(safeTop: Float, safeBottom: Float, top: Float) {
    val query = Helper.query
    val searching = remember(query) { HelperSearch.words(query).isNotEmpty() }
    val results = remember(query) { HelperGuides.search(query) }
    val facts = remember(query) { HelperKnowledge.search(query) }
    val view = LocalView.current
    val density = LocalDensity.current.density
    val focus = LocalFocusManager.current
    val screen = Helper.screen
    // Bombo's practice clips get made while the user reads the list, so a guide starts right away
    LaunchedEffect(Unit) { HelperSandbox.prepare() }
    val start = safeTop + 58
    val room = (Helper.keyboardTop ?: (screen.h - safeBottom)) - start - 16
    val list = rememberLazyListState()
    LaunchedEffect(Helper.answers.lastOrNull()?.id) { if (Helper.answers.isNotEmpty()) list.animateScrollToItem(Helper.answers.lastIndex) }
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress) focus.clearFocus() }

    Box(Modifier.fillMaxSize().padding(top = (start - top).dp, start = 12.dp, end = 12.dp), contentAlignment = Alignment.TopEnd) {
        val shape = RoundedCornerShape(20.dp)
        Column(Modifier.widthIn(max = 380.dp).fillMaxWidth().heightIn(max = min(720f, maxOf(room, 220f)).dp)
                   .shadow(24.dp, shape).background(Theme.panel, shape).border(1.dp, Theme.line, shape)
                   .clickable(interactionSource = null, indication = null) {}
                   .padding(16.dp),
               verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                // Bombo's seat: the ball itself flies in here and bounces (drawn over the panel)
                Box(Modifier.size(40.dp).onGloballyPositioned { c ->
                    val at = IntArray(2).also(view::getLocationOnScreen)
                    val p = c.positionInRoot()
                    Helper.panelSeat = HPoint((at[0] + p.x + c.size.width / 2f) / density, (at[1] + p.y + c.size.height / 2f) / density)
                })
                Column(Modifier.weight(1f)) {
                    Text(loc("Bombo"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                    Text(loc("Bombo is here to help!"), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
                // read answers out loud, on or off (remembered)
                if (HelperVoice.canSpeak) Round(if (HelperVoice.speaks) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                    loc("Read answers aloud"), if (HelperVoice.speaks) Theme.accent else Theme.muted, state = loc(if (HelperVoice.speaks) "On" else "Off")) {
                    HelperVoice.speaks = !HelperVoice.speaks
                }
                Round(Icons.Filled.Close, loc("Close"), Color.White) { Helper.close() }
            }
            Text(loc("Pick what you want to do and I'll show you, step by step. I only point, you tap."),
                color = Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
            Field(focus::clearFocus)
            HelperVoice.problem?.let {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Filled.MicOff, null, Modifier.size(16.dp), tint = Theme.muted)
                    Text(it, color = Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            val found = searching && (results.isNotEmpty() || facts.isNotEmpty())
            LazyColumn(state = list, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                items(Helper.answers, key = { it.id.toString() }) { a -> AnswerView(a, Modifier.padding(bottom = 8.dp)) { Helper.start(it, practice = false) } }
                if (found && results.isNotEmpty()) item { SectionTitle("Step-by-step guides") }
                if (searching && !found) item {
                    Label("questionmark.bubble", loc("I don't know about that yet. Try other words, or pick one of these."),
                        Modifier.fillMaxWidth().padding(bottom = 6.dp).background(Theme.panel2, RoundedCornerShape(12.dp)).padding(10.dp))
                }
                items(if (found) results else HelperGuides.offered, key = { it.id }) { g -> GuideRow(g) }
                if (facts.isNotEmpty()) {
                    item { SectionTitle("From the help") }
                    items(facts, key = { "fact|" + it.id }) { e -> FactCard(e) { Helper.start(it, practice = false) } }
                }
            }
        }
    }
}

@Composable
private fun Round(icon: ImageVector, name: String, tint: Color, state: String? = null, action: () -> Unit) {
    Box(Modifier.size(32.dp).background(Theme.panel2, CircleShape).clickable(onClick = action)
            .semantics { contentDescription = name; if (state != null) stateDescription = state }, contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(17.dp), tint = tint)
    }
}

/** The search field: it searches as you type, the arrow (or the keyboard's) asks for one answer. */
@Composable
private fun Field(hideKeyboard: () -> Unit) {
    val listening = HelperVoice.listening
    val shape = RoundedCornerShape(12.dp)
    val ask = { hideKeyboard(); Helper.ask() }
    Row(Modifier.fillMaxWidth().height(42.dp).background(Theme.panel2, shape).border(1.5.dp, Theme.accent.copy(alpha = if (listening) 0.8f else 0f), shape)
            .padding(start = 12.dp, end = 6.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Icon(if (listening) Icons.Filled.GraphicEq else Icons.Filled.Search, null, Modifier.size(18.dp), tint = if (listening) Theme.accent else Theme.muted)
        val style = TextStyle(Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            val hint = loc(if (listening) "Listening..." else "What do you want to do?")
            if (Helper.query.isEmpty()) Text(hint, style = style.copy(color = Theme.muted), maxLines = 1)
            BasicTextField(Helper.query, { Helper.query = it }, Modifier.fillMaxWidth().semantics { contentDescription = hint }, textStyle = style, singleLine = true,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search), keyboardActions = KeyboardActions { ask() },
                cursorBrush = SolidColor(Theme.accent))
        }
        when {
            listening -> FieldButton(Icons.Filled.StopCircle, loc("Stop listening"), Theme.accent) { Helper.listen() }
            Helper.query.isEmpty() -> if (HelperVoice.canListen) FieldButton(Icons.Filled.Mic, loc("Ask out loud"), Theme.accent) { Helper.listen() }
            else -> {
                FieldButton(Icons.Filled.Cancel, loc("Clear"), Theme.muted) { Helper.query = "" }
                Box(Modifier.size(28.dp).background(Theme.accent, CircleShape).clickable(onClick = ask).semantics { contentDescription = loc("Ask") }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.ArrowUpward, null, Modifier.size(18.dp), tint = Color.Black)
                }
            }
        }
    }
}

@Composable
private fun FieldButton(icon: ImageVector, name: String, tint: Color, action: () -> Unit) {
    Box(Modifier.size(30.dp).clickable(onClick = action).semantics { contentDescription = name }, contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(20.dp), tint = tint)
    }
}

@Composable
private fun SectionTitle(key: String) =
    Text(loc(key).uppercase(), Modifier.padding(start = 6.dp, end = 6.dp, top = 8.dp, bottom = 4.dp), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.Bold)

@Composable
private fun GuideRow(g: HelperGuide) {
    Row(Modifier.fillMaxWidth().clickable { Helper.start(g) }.padding(vertical = 11.dp, horizontal = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Box(Modifier.size(width = 30.dp, height = 24.dp), contentAlignment = Alignment.Center) {
            Icon(HelperIcons.of(g.icon), null, Modifier.size(22.dp), tint = Theme.accent)
        }
        Column(Modifier.weight(1f)) {
            Text(loc(g.title), color = Color.White, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
            // it opens Bombo's practice project, not the user's
            if (g.practice) Text(loc("Try it in my practice project"), color = Theme.muted, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        }
        Icon(Icons.Filled.ChevronRight, null, Modifier.size(18.dp), tint = Theme.muted)
    }
}

/** Something the help knows (a tool, a tip, a switch), in the style of the app's tips, with "Show me" when the
 *  Helper can point at it. */
@Composable
private fun FactCard(e: HelperEntry, show: (HelperGuide) -> Unit) {
    val guide = remember(e.id) { e.guide }
    Column(Modifier.fillMaxWidth().padding(bottom = 6.dp).background(Theme.panel2, RoundedCornerShape(12.dp)).padding(10.dp),
           verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(HelperIcons.of(e.icon), null, Modifier.size(16.dp), tint = Theme.accent)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                e.title?.let { Text(it.current, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold) }
                if (e.text.current.isNotEmpty()) Text(e.text.current, color = Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
                e.where?.let { Text(it.current, color = Theme.muted.copy(alpha = 0.85f), fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
        if (guide != null) ShowMe(Modifier.align(Alignment.End)) { show(guide) }
    }
}

/** A question asked in own words and the Helper's answer under it, with "Show me" when it can point the way. */
@Composable
private fun AnswerView(a: HelperAnswer, modifier: Modifier, show: (HelperGuide) -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(a.question, Modifier.align(Alignment.End).padding(start = 40.dp).background(Theme.accent, shape).padding(horizontal = 10.dp, vertical = 7.dp),
            color = Color.Black, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        Column(Modifier.fillMaxWidth().padding(end = 24.dp).background(Theme.panel2, shape).padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(HelperIcons.of(if (a.known) "sparkles" else "questionmark.bubble"), null, Modifier.size(16.dp), tint = Theme.accent)
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    a.title?.let { Text(it, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold) }
                    Text(a.text, color = if (a.known) Color.White.copy(alpha = 0.9f) else Theme.muted, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            a.guide?.let { g -> ShowMe(Modifier.align(Alignment.End)) { show(g) } }
        }
    }
}

@Composable
private fun ShowMe(modifier: Modifier, action: () -> Unit) = Box(modifier) {
    Pill(loc("Show me"), icon = HelperIcons.of("hand.point.up.left"), high = 28.dp, font = 12.sp, action = action)
}
