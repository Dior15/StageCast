package com.stagecast.tv

import com.stagecast.tv.extractor.NewPipeExtractorPlugin
import com.stagecast.tv.player.KaraokePlayerPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var playerPlugin: KaraokePlayerPlugin? = null
    private var extractorPlugin: NewPipeExtractorPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        playerPlugin?.dispose()
        extractorPlugin?.dispose()
        playerPlugin = KaraokePlayerPlugin.register(flutterEngine, this)
        extractorPlugin = NewPipeExtractorPlugin.register(flutterEngine)
    }

    override fun onPause() {
        playerPlugin?.onHostPause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        playerPlugin?.dispose()
        playerPlugin = null
        extractorPlugin?.dispose()
        extractorPlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        playerPlugin?.dispose()
        playerPlugin = null
        extractorPlugin?.dispose()
        extractorPlugin = null
        super.onDestroy()
    }
}
