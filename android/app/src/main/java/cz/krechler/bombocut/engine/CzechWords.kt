// The Czech dictionary for SpellCheck.czech (iOS asks UITextChecker): 49,756 lowercase Czech words (assets/cs-words.dat,
// 135 KB), from Hermit Dave's FrequencyWords (OpenSubtitles 2018, CC BY-SA 4.0): words seen at least 200 times, Czech
// letters only. The cut-off keeps out the Slovak that turns up in Czech subtitles ("viem", "môžeš" stay unknown).
package cz.krechler.bombocut.engine

import android.content.Context
import java.util.zip.GZIPInputStream

object CzechWords {
    /** gzip inside, but not named .gz: the Android build unpacks .gz assets and drops the extension, so a
     *  "cs-words.txt.gz" never reaches the phone under that name (captions in Czech failed on 2026-12-02). */
    const val ASSET = "cs-words.dat"

    @Volatile private var words: Set<String>? = null

    fun load(context: Context): Set<String> = words ?: synchronized(this) {
        words ?: context.assets.open(ASSET).use { GZIPInputStream(it).bufferedReader().readLines() }
            .filter { it.isNotEmpty() }.toHashSet().also { words = it }
    }
}
