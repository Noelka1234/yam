package dev.noelka.yam

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import android.os.Handler
import android.os.Looper
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** One bounded, cancellable renderer. Only app-private finite audio files are
 * accepted, and the result is never written over a recording or download. */
class PcmTransitionPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private class Job(val id: String) {
        @Volatile var cancelled = false
        @Volatile var thread: Thread? = null
        fun cancel() { cancelled = true; thread?.interrupt() }
    }
    private lateinit var cache: File
    private lateinit var folder: File
    private lateinit var channel: MethodChannel
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var active: Job? = null
    private var detached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        cache = binding.applicationContext.cacheDir.canonicalFile
        folder = File(cache, "yam-transition-pcm")
        channel = MethodChannel(binding.binaryMessenger, "dev.noelka.yam/pcm-transition")
        channel.setMethodCallHandler(this)
    }

    private fun local(path: String?): File {
        val file = File(requireNotNull(path)).canonicalFile
        require(file.path.startsWith(cache.path + File.separator) && file.isFile) {
            "Only finite app-private files can be rendered"
        }
        require(!file.path.startsWith(folder.path + File.separator)) { "Invalid transition input" }
        return file
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "cancel") {
            val id = call.argument<String>("id")
            active?.takeIf { it.id == id }?.cancel()
            result.success(null)
            return
        }
        if (call.method != "render") { result.notImplemented(); return }
        if (active != null || detached) { result.error("busy", "Renderer unavailable", null); return }
        try {
            val outgoing = local(call.argument<String>("outgoing"))
            val incoming = local(call.argument<String>("incoming"))
            val start = requireNotNull(call.argument<Number>("startMs")).toLong()
            val overlap = requireNotNull(call.argument<Number>("overlapMs")).toInt()
            require(start >= 0 && overlap in 250..10000)
            val trimQuiet = call.argument<Boolean>("trimQuietOutro") == true
            val exactSilenceOnly = call.argument<Boolean>("exactSilenceOnly") == true
            val job = Job(requireNotNull(call.argument<String>("id")))
            active = job
            worker.execute {
                job.thread = Thread.currentThread()
                var target: File? = null
                var ok = false
                var actualStart = start
                try {
                    if (!job.cancelled) {
                        if (!folder.isDirectory && !folder.mkdirs()) error("Cannot create transition cache")
                        // Stale output from a previous crashed process only.
                        val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
                        folder.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                        target = File(folder, UUID.randomUUID().toString() + ".wav")
                        if (trimQuiet) {
                            val trim = PcmTransitionRenderer.quietOutroTrim(outgoing, start + overlap, exactSilenceOnly)
                            if (trim > 0 && start >= trim + 1000L) actualStart -= trim
                        }
                        if (job.cancelled) error("Transition cancelled")
                        PcmTransitionRenderer.render(outgoing, actualStart, incoming, 0, overlap, target)
                        ok = true
                        android.util.Log.i("YamPcm", "rendered finite splice durationMs=$overlap")
                    }
                } catch (error: Exception) {
                    // Only report the exception class; no file path, identity,
                    // URL or credentials are included in app diagnostics.
                    android.util.Log.i("YamPcm", "render failed type=${error.javaClass.simpleName}")
                    // A decode failure must never disturb the active player.
                } finally {
                    job.thread = null
                    Thread.interrupted()
                }
                main.post {
                    if (active === job) active = null
                    if (ok && !job.cancelled && !detached) result.success(mapOf("path" to target!!.path, "startMs" to actualStart))
                    else { target?.delete(); if (!detached) result.success(null) }
                }
            }
        } catch (_: Exception) {
            active = null
            result.error("invalid", "Unsupported local transition", null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detached = true
        active?.cancel()
        worker.shutdownNow()
        channel.setMethodCallHandler(null)
    }
}
