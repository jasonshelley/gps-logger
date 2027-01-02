package au.shelley.catch_log

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The phone's own voice, for the commentary until the better one is on the phone
 * (lib/data/voice.dart). Australian if it has one, and only one that works without
 * the internet, so what's said never leaves the phone.
 */
object PhoneVoice {
    private class Job(val text: String, val file: File, val result: MethodChannel.Result)

    private val main = Handler(Looper.getMainLooper())
    private val jobs = HashMap<String, Job>()
    private val waiting = ArrayList<Job>()
    private var tts: TextToSpeech? = null
    private var ready = false
    private var none = false
    private var next = 0

    fun speak(context: Context, text: String, result: MethodChannel.Result) {
        if (none || text.isEmpty()) return result.success(null)
        val job = Job(text, File(context.cacheDir, "line-${next++}.wav"), result)
        if (ready) return start(job)
        waiting.add(job)
        if (tts == null) {
            tts = TextToSpeech(context.applicationContext) { status -> main.post { begin(status) } }
        }
    }

    private fun begin(status: Int) {
        val t = tts
        none = status != TextToSpeech.SUCCESS || t == null || !choose(t)
        ready = !none
        t?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String) {}
            override fun onDone(id: String) { main.post { finish(id, true) } }
            @Deprecated("Deprecated in Java")
            override fun onError(id: String) { main.post { finish(id, false) } }
            override fun onError(id: String, code: Int) { main.post { finish(id, false) } }
        })
        val now = ArrayList(waiting)
        waiting.clear()
        for (j in now) if (none) j.result.success(null) else start(j)
    }

    private fun choose(t: TextToSpeech): Boolean {
        val here = try {
            t.voices.orEmpty().filter {
                it.locale.language == "en" && !it.isNetworkConnectionRequired &&
                    TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty()
            }
        } catch (e: Exception) {
            emptyList() // some makers' engines fail here
        }
        val order = listOf("AU", "NZ", "GB")
        val best = here.minWithOrNull(
            compareBy({ v -> order.indexOf(v.locale.country).let { if (it < 0) order.size else it } }, { v -> -v.quality }, { v -> v.name })
        ) ?: return false
        t.setSpeechRate(0.95f)
        return t.setVoice(best) == TextToSpeech.SUCCESS
    }

    private fun start(job: Job) {
        val id = job.file.name
        jobs[id] = job
        if (tts?.synthesizeToFile(job.text, null, job.file, id) != TextToSpeech.SUCCESS) finish(id, false)
    }

    private fun finish(id: String, ok: Boolean) {
        val job = jobs.remove(id) ?: return
        val bytes = try {
            if (ok) job.file.readBytes() else null
        } catch (e: java.io.IOException) {
            null
        }
        job.file.delete()
        job.result.success(bytes?.takeIf { it.size > 44 })
    }
}
