package com.stagecast.tv

import com.stagecast.tv.player.KaraokePlayerPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var playerPlugin: KaraokePlayerPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        playerPlugin?.dispose()
        playerPlugin = KaraokePlayerPlugin.register(flutterEngine, this)
    }

    override fun onPause() {
        playerPlugin?.onHostPause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        playerPlugin?.dispose()
        playerPlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        playerPlugin?.dispose()
        playerPlugin = null
        super.onDestroy()
    }
}
