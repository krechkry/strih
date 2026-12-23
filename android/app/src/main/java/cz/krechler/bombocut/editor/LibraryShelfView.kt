// Ported from Bombocut/Editor/LibraryShelfView.swift (iOS 1.4 31): the top of the Effects and Transitions libraries,
// a row of chips (Favorites, All, the categories) and the tiles of the chosen one under it. Favorites and the last chip
// used are kept on the phone (the same keys as iOS), for every project. A heart on a tile (or holding it) keeps it.
// GIFs (iOS 1.5.2 34) put a category before Favorites (Mine) and have no All.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.LibraryCategory
import cz.krechler.bombocut.model.LibraryShelf

@Composable
fun LibraryShelfView(library: LibraryShelf.Library, categories: List<LibraryCategory>, emptyHint: String,
                     /** Chips before Favorites (GIFs: Mine), whether there is an All chip, and the shelf when there is
                      *  nothing to go back to and no favorites. */
                     leading: List<LibraryCategory> = emptyList(), showsAll: Boolean = true, fallback: String = LibraryShelf.ALL,
                     /** Favorites has something besides the hearted tiles (the saved effect stacks, iOS 1.5.2 37): it
                      *  opens there and shows no "no favorites yet" note. */
                     moreFavorites: Boolean = false,
                     content: @Composable (shelf: String, favorites: List<String>, toggle: (String) -> Unit) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val prefs = remember { cz.krechler.bombocut.app.PrefsSettings(context) }
    var favRaw by remember { mutableStateOf(prefs.string(library.favoritesKey) ?: "") }
    val favorites = LibraryShelf.decode(favRaw)
    // the saved stacks count as one more
    val anyFavorites = if (moreFavorites) favorites + "saved" else favorites
    var shelf by remember { mutableStateOf(LibraryShelf.opening(prefs.string(library.shelfKey) ?: "", anyFavorites, (leading + categories).map { it.id }, fallback)) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            @Composable fun chip(id: String, label: String, heart: Boolean = false) {
                val on = shelf == id
                val ink = if (on) Color.Black else Color.White.copy(alpha = 0.85f)
                Box(Modifier.height(26.dp).background(if (on) Color.White else Theme.panel2, RoundedCornerShape(50))
                        .clickable { shelf = id; prefs.set(library.shelfKey, id) }.semantics { selected = on }.padding(horizontal = 11.dp),
                    contentAlignment = Alignment.Center) {
                    if (heart) Icon(Icons.Filled.Favorite, label, tint = ink, modifier = Modifier.size(14.dp))
                    else Text(label, color = ink, fontWeight = FontWeight.Bold, fontSize = 13.sp, lineHeight = 16.sp, maxLines = 1)
                }
            }
            for (c in leading) chip(c.id, loc(c.title))
            chip(LibraryShelf.FAVORITES, loc("Favorites"), heart = true)
            if (showsAll) chip(LibraryShelf.ALL, loc("All"))
            for (c in categories) chip(c.id, loc(c.title))
        }
        content(shelf, favorites) { id ->
            favRaw = LibraryShelf.encode(LibraryShelf.toggling(id, LibraryShelf.decode(favRaw)))
            prefs.set(library.favoritesKey, favRaw)
        }
        if (shelf == LibraryShelf.FAVORITES && anyFavorites.isEmpty())
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.FavoriteBorder, null, tint = Theme.muted, modifier = Modifier.padding(top = 1.dp).size(15.dp))
                Text(loc(emptyHint), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)
            }
    }
}
