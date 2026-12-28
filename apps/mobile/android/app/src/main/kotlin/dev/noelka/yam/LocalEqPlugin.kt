package dev.noelka.yam

import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Owns only the two Yam decoder sessions. Native DSP avoids downloading a
 * converted file before playback. Unsupported devices retain server EQ. */
class LocalEqPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private val effects = mutableMapOf<Int, Bound>()
    private data class Bound(val session: Int, val effect: DynamicsProcessing, val gains: List<Int>)
    private val frequencies = floatArrayOf(32f, 64f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "dev.noelka.yam/local_eq")
        channel.setMethodCallHandler(this)
    }
    private fun supported(): Boolean = Build.VERSION.SDK_INT >= 28 && try {
        AudioEffect.queryEffects().any { it.type == AudioEffect.EFFECT_TYPE_DYNAMICS_PROCESSING }
    } catch (_: Exception) { false }
    private fun release(owner: Int) { effects.remove(owner)?.effect?.release() }
    private fun clear() { effects.keys.toList().forEach(::release) }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        clear(); channel.setMethodCallHandler(null)
    }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "supported" -> result.success(supported())
            "release" -> { call.argument<Int>("owner")?.let(::release); result.success(null) }
            "clear" -> { clear(); result.success(null) }
            "set" -> {
                val owner = call.argument<Int>("owner")
                val session = call.argument<Int>("session")
                val gains = call.argument<List<Int>>("bands")
                if (!supported() || owner == null || session == null || session <= 0 ||
                    gains == null || gains.size != 10 || gains.any { it !in -12..12 }) {
                    result.success(false); return
                }
                val existing = effects[owner]
                if (existing?.session == session && existing.gains == gains && existing.effect.hasControl()) {
                    result.success(true); return
                }
                release(owner)
                var effect: DynamicsProcessing? = null
                try {
                    // Stereo config is adapted by Android to the actual session.
                    val config = DynamicsProcessing.Config.Builder(
                        DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                        2, true, 10, false, 0, false, 0, false).build()
                    effect = DynamicsProcessing(0, session, config)
                    check(effect.hasControl())
                    for (i in frequencies.indices) {
                        effect.setPreEqBandAllChannelsTo(i, DynamicsProcessing.EqBand(true, frequencies[i], gains[i].toFloat()))
                    }
                    effect.setInputGainAllChannelsTo(-maxOf(0, gains.maxOrNull() ?: 0).toFloat())
                    check(effect.setEnabled(true) == AudioEffect.SUCCESS && effect.enabled)
                    effects[owner] = Bound(session, effect, gains.toList())
                    android.util.Log.i("YamLocalEq", "native EQ enabled bands=10 session=$session")
                    result.success(true)
                } catch (_: Exception) {
                    effect?.release(); result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }
}
