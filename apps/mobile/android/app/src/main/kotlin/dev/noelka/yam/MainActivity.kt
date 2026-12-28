package dev.noelka.yam

import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Flutter paints focus on individual interactive widgets. Android O+
        // otherwise also paints a green focus ring around the entire Flutter
        // rendering surface after hardware-keyboard navigation. Disable only
        // that native host view highlight, not keyboard focus or accessibility.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)
                ?.defaultFocusHighlightEnabled = false
        }
    }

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
