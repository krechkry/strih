// Ported from Bombocut/Helper/HelperAnchors.swift.
package cz.krechler.bombocut.helper

import android.view.View
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.GlobalPositionAwareModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.relocation.bringIntoView
import kotlinx.coroutines.launch

/**
 * Where the Helper can point. Every marked control leaves its place on screen here, so a guide step only names an id
 * ("editor.export", "tool.Speed") and the Helper finds it, wherever it is now. A plain store: the Helper asks it when
 * it needs a place, so marking lots of tools costs nothing. Main thread only.
 */
object HelperAnchors {
    /** Every copy of a control that marks the same id, newest last. Two copies can live at once while the tool bar
     *  swaps (the clip tools and the general tools both have a Captions button): the old one takes only its own
     *  place away, so the new one stays. */
    private val marks = HashMap<String, MutableList<HelperAnchorNode>>()

    /** Bombo's practice project is on top (`HelperSandbox`): the Helper only sees the practice editor's
     *  controls, never the user's own editor under it (both mark the same ids). */
    var practice = false

    private fun key(id: String, practice: Boolean) = if (practice) "practice|$id" else id

    internal fun set(id: String, node: HelperAnchorNode, practice: Boolean) {
        val list = marks.getOrPut(key(id, practice)) { mutableListOf() }
        if (node !in list) list += node
        if (id == HelperAnchor.homeSettings) HelperGuides.settings = true
    }

    internal fun remove(id: String, node: HelperAnchorNode, practice: Boolean) {
        val k = key(id, practice)
        marks[k]?.let { it.remove(node); if (it.isEmpty()) marks.remove(k) }
    }

    /** The control's place on the screen (dp), null when it isn't there. */
    fun rect(id: String): HRect? {
        val list = marks[key(id, practice)] ?: return null
        // rows of one list count as one place
        if (list.any { it.part }) return list.mapNotNull { it.rect() }.reduceOrNull(HRect::union)
        // the round button on every cut: the first one in view, right of the + column
        if (id == HelperAnchor.editorCut) {
            val add = rect(HelperAnchor.editorAdd)?.maxX ?: 0f
            val all = list.mapNotNull { it.rect() }.sortedBy { it.x }
            return all.firstOrNull { it.midX > add && it.midX < Helper.screen.w - 12 } ?: all.lastOrNull()
        }
        return list.asReversed().firstNotNullOfOrNull { it.rect() }
    }

    /** A control the Helper points at is scrolled out of view: the list or bar it is in scrolls to it. */
    fun reveal(id: String) { marks[key(id, practice)]?.lastOrNull { it.rect() != null }?.reveal() }

    /** Every control on screen now, by id (the debug check prints them). */
    val all: Map<String, HRect>
        get() = marks.keys.filter { it.startsWith("practice|") == practice }
            .map { it.removePrefix("practice|") }.mapNotNull { id -> rect(id)?.let { id to it } }.toMap()
}

/** Views inside Bombo's practice project mark their controls apart from the user's own (`HelperAnchors.practice`). */
val LocalHelperPractice = staticCompositionLocalOf { false }

/** Marks a control so the Helper can fly to it and outline it (see `HelperGuides`). `on` false: not marked, without
 *  changing the control (the first of many alike, or something that only counts in one state). `part`: one of several
 *  pieces that make the place together (the rows of a list, the clips on the timeline). */
fun Modifier.helperAnchor(id: String, on: Boolean = true, part: Boolean = false): Modifier = this then HelperAnchorElement(if (on) id else null, part)

private data class HelperAnchorElement(val id: String?, val part: Boolean) : ModifierNodeElement<HelperAnchorNode>() {
    override fun create() = HelperAnchorNode(id, part)
    override fun update(node: HelperAnchorNode) { node.part = part; node.mark(id) }
    override fun InspectorInfo.inspectableProperties() { name = "helperAnchor"; properties["id"] = id }
}

internal class HelperAnchorNode(private var id: String?, var part: Boolean) : Modifier.Node(), GlobalPositionAwareModifierNode, CompositionLocalConsumerModifierNode {
    private var coordinates: LayoutCoordinates? = null
    private var view: View? = null
    private var practice = false
    private val at = IntArray(2)

    override fun onAttach() {
        view = currentValueOf(LocalView)
        practice = currentValueOf(LocalHelperPractice)
        id?.let { HelperAnchors.set(it, this, practice) }
    }

    override fun onDetach() {
        id?.let { HelperAnchors.remove(it, this, practice) }
        coordinates = null; view = null
    }

    override fun onGloballyPositioned(coordinates: LayoutCoordinates) { this.coordinates = coordinates }

    fun mark(new: String?) {
        if (new == id) return
        if (isAttached) id?.let { HelperAnchors.remove(it, this, practice) }
        id = new
        if (isAttached) new?.let { HelperAnchors.set(it, this, practice) }
    }

    /** Worked out when asked, so a scroll or a slide that moves the control without laying it out again counts too. */
    fun rect(): HRect? {
        val c = coordinates?.takeIf { it.isAttached } ?: return null
        val v = view?.takeIf { it.isAttachedToWindow } ?: return null
        v.getLocationOnScreen(at)
        val d = v.resources.displayMetrics.density
        val p = c.positionInRoot()
        return HRect((at[0] + p.x) / d, (at[1] + p.y) / d, c.size.width / d, c.size.height / d).takeIf { it.w > 1 && it.h > 1 }
    }

    /** With some room around it, so it isn't left right at the edge. */
    fun reveal() {
        val c = coordinates?.takeIf { it.isAttached } ?: return
        val more = 48 * (view?.resources?.displayMetrics?.density ?: 1f)
        coroutineScope.launch {
            bringIntoView { Rect(Offset(-more, -more), Size(c.size.width + 2 * more, c.size.height + 2 * more)) }
        }
    }
}
