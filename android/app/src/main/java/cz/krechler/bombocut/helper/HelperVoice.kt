// Ported from Bombocut/Helper/HelperVoice.swift: hears a question (Android's on-device speech recognition) and reads the
// answer (the phone's own offline voices). Nothing leaves the phone: no on-device recognition, no mic button.
package cz.krechler.bombocut.helper

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Defaults
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.Locale

/** The rules of the Helper's voice, plain so they can be tested without a microphone. */
object HelperVoiceRules {
    /** English regions the speech models know; anything else listens as US English. */
    val englishRegions = setOf("US", "GB", "AU", "CA", "IE", "NZ", "IN", "ZA", "SG")

    /** The locale to listen and speak in: the app's language, with the phone's region where it fits. */
    fun locale(language: String, region: String?): String =
        if (language == "cs") "cs-CZ" else "en-" + (region?.uppercase(Locale.ROOT)?.takeIf { it in englishRegions } ?: "US")

    /** Stop listening: a pause after the question, nothing said for a while, or a very long question. */
    fun shouldStop(heard: String, sinceChange: Double, total: Double): Boolean =
        if (heard.isNotBlank()) sinceChange >= 1.8 || total >= 30 else total >= 8

    /** What gets read out of an answer: its title and text, one line. */
    fun spoken(a: HelperAnswer): String? {
        val t = a.title?.trim().orEmpty()
        val title = if (t.isEmpty()) null else if (t.last() in ".!?:") t else "$t."
        return HelperAsk.clean(listOfNotNull(title, a.text).joinToString(" ")).replace(Regex("\\s*\\n+\\s*"), " ").ifEmpty { null }
    }

    /** A system voice as the rules see it. `quality`: Android's own numbers, 100 (very low) to 500 (very high). */
    data class Voice(val id: String, val language: String, val quality: Int)

    /** The nicest offline voice for the language: the phone's region first, then the best quality. */
    fun bestVoice(voices: List<Voice>, locale: String): String? {
        val lang = locale.substringBefore('-').lowercase(Locale.ROOT)
        return voices.filter { it.language.lowercase(Locale.ROOT).substringBefore('-') == lang }
            .maxWithOrNull(compareBy({ it.language.equals(locale, ignoreCase = true) }, { it.quality }))?.id
    }
}

object HelperVoice {
    const val speaksKey = "helperSpeaks"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /** The application (never an activity: this object outlives them). */
    private var context: Context? = null

    /** On-device speech recognition is there and the mic isn't refused: the mic button shows. */
    var canListen by mutableStateOf(false); private set
    var listening by mutableStateOf(false); private set
    /** The phone has an offline voice for the app's language: the switch for reading answers shows. */
    var canSpeak by mutableStateOf(false); private set
    /** A line under the field when listening can't start. */
    var problem by mutableStateOf<String?>(null); private set
    /** Read answers out loud (the switch in the Helper's panel, remembered). */
    private var speaksState by mutableStateOf(true)
    var speaks: Boolean
        get() = speaksState
        set(v) { speaksState = v; Defaults.store.set(speaksKey, v); if (!v) stopSpeaking() }

    /** Asks for the microphone, then tells whether it may be used (MainActivity's permission question). */
    var askMic: ((Boolean) -> Unit) -> Unit = { it(false) }
    private var denied = false

    private var tts: TextToSpeech? = null
    private var recognizer: SpeechRecognizer? = null
    private var watch: Job? = null
    private var heard = ""
    private var heardAt = 0.0
    private var onDone: ((String) -> Unit)? = null

    private val locale get() = HelperVoiceRules.locale(AppLanguage.current, Locale.getDefault().country)

    fun init(c: Context) {
        context = c.applicationContext
        speaksState = Defaults.store.bool(speaksKey) ?: true
    }

    /** Works out (again) what works here: each time the Helper opens (the language may have changed). */
    fun check() {
        val c = context ?: return
        problem = null
        canListen = !denied && Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(c)
        if (tts == null) tts = TextToSpeech(c) { ok -> scope.launch { if (ok == TextToSpeech.SUCCESS) pickVoice() } } else pickVoice()
    }

    private fun pickVoice() {
        val t = tts ?: return
        canSpeak = offline(t, locale)?.let { runCatching { t.setVoice(it) == TextToSpeech.SUCCESS }.getOrDefault(false) } == true
    }

    // MARK: Listening

    /** Starts listening. `heard` gets the words as they come, `done` the whole question after a pause (or when
     *  the mic is tapped again). Nothing heard: `done` isn't called. */
    fun listen(heard: (String) -> Unit, done: (String) -> Unit) {
        if (listening || !canListen) return
        stopSpeaking()
        problem = null
        askMic { ok ->
            if (ok) begin(heard, done) else {
                denied = true; canListen = false
                problem = loc("BOMBOCUT can't use the microphone. Allow it in Settings.")
            }
        }
    }

    private fun begin(onHeard: (String) -> Unit, done: (String) -> Unit) {
        val c = context ?: return
        if (Build.VERSION.SDK_INT < 31) return
        val r = runCatching { SpeechRecognizer.createOnDeviceSpeechRecognizer(c) }.getOrNull()
        if (r == null) { problem = loc("Could not start the microphone."); return }
        recognizer = r
        heard = ""; heardAt = Helper.now(); onDone = done
        fun update(b: Bundle?) {
            val text = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            if (text.isBlank() || text == heard) return
            heard = text; heardAt = Helper.now(); onHeard(text)
        }
        r.setRecognitionListener(object : RecognitionListener {
            override fun onPartialResults(b: Bundle?) = update(b)
            override fun onResults(b: Bundle?) { update(b); stopListening(send = true) }
            override fun onError(error: Int) {
                // nothing understood: quietly back; anything else: say so
                val quiet = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
                if (!quiet && heard.isBlank()) problem = loc("Could not start the microphone.")
                stopListening(send = true)
            }
            override fun onReadyForSpeech(b: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) {}
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(t: Int, b: Bundle?) {}
        })
        r.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true))
        listening = true
        val started = Helper.now()
        watch = scope.launch {
            while (isActive) {
                delay(200)
                val now = Helper.now()
                if (HelperVoiceRules.shouldStop(heard, now - heardAt, now - started)) { stopListening(send = true); return@launch }
            }
        }
    }

    /** Stops listening; `send` hands what was heard on, as if it was typed. */
    fun stopListening(send: Boolean) {
        if (!listening) return
        listening = false
        recognizer?.let { r -> runCatching { r.cancel(); r.destroy() } }
        recognizer = null
        val done = onDone; onDone = null
        val text = heard.trim()
        watch?.cancel(); watch = null
        if (send && text.isNotEmpty()) done?.invoke(text)
    }

    // MARK: Speaking

    /** Reads an answer out loud, if the switch is on (TalkBack reads the screen itself). */
    fun say(a: HelperAnswer) {
        val c = context ?: return
        if (!speaks || !canSpeak || listening) return
        val reader = c.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
        if (reader?.isTouchExplorationEnabled == true) return
        HelperVoiceRules.spoken(a)?.let { tts?.speak(it, TextToSpeech.QUEUE_FLUSH, null, "bombo") }
    }

    /** `text` spoken by the phone's offline voice for `lang` into a WAV file (Bombo's line in the practice clip). false:
     *  no such voice, or it didn't work. */
    suspend fun write(text: String, lang: String, file: File): Boolean = withTimeoutOrNull(12_000) {
        val c = context ?: return@withTimeoutOrNull false
        val started = CompletableDeferred<Boolean>()
        val t = withContext(Dispatchers.Main) { TextToSpeech(c) { started.complete(it == TextToSpeech.SUCCESS) } }
        try {
            if (!started.await()) return@withTimeoutOrNull false
            val voice = offline(t, if (lang == "cs") "cs-CZ" else "en-US") ?: return@withTimeoutOrNull false
            t.setVoice(voice)
            val done = CompletableDeferred<Boolean>()
            t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) {}
                override fun onDone(id: String?) { done.complete(true) }
                @Deprecated("Deprecated in Java") override fun onError(id: String?) { done.complete(false) }
                override fun onError(id: String?, code: Int) { done.complete(false) }
            })
            t.synthesizeToFile(text, null, file, "bombo-line") == TextToSpeech.SUCCESS && done.await() && file.length() > 44
        } finally { t.shutdown() }
    } ?: false

    /** The nicest offline voice of this engine for the locale. */
    private fun offline(t: TextToSpeech, locale: String): android.speech.tts.Voice? = runCatching {
        val all = t.voices.orEmpty().filter { !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features }
        val best = HelperVoiceRules.bestVoice(all.map { HelperVoiceRules.Voice(it.name, it.locale.toLanguageTag(), it.quality) }, locale)
        all.firstOrNull { it.name == best }
    }.getOrNull()

    private fun stopSpeaking() { runCatching { tts?.stop() } }

    /** The Helper closed: no more listening or reading. */
    fun quiet() { stopListening(send = false); stopSpeaking() }
}
