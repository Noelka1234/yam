package dev.noelka.yam

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(LocalEqPlugin::class.java)) {
            flutterEngine.plugins.add(LocalEqPlugin())
        }
        if (!flutterEngine.plugins.has(PcmTransitionPlugin::class.java)) {
            flutterEngine.plugins.add(PcmTransitionPlugin())
        }
    }
}
