package com.stagecast.tv

import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Display
import com.stagecast.tv.extractor.NewPipeExtractorPlugin
import com.stagecast.tv.player.KaraokePlayerPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "StageCastDisplay"
    }

    private var playerPlugin: KaraokePlayerPlugin? = null
    private var extractorPlugin: NewPipeExtractorPlugin? = null
    private var systemMotionPlugin: SystemMotionPlugin? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestNativeRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        requestNativeRefreshRate()
        systemMotionPlugin?.refresh()
    }

    private fun currentDisplay(): Display? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display ?: window?.decorView?.display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
    }

    private fun requestNativeRefreshRate() {
        val activeDisplay = currentDisplay() ?: return
        val currentMode = activeDisplay.mode ?: return
        val supportedModes = activeDisplay.supportedModes
        if (supportedModes.isEmpty()) return

        val bestMode = supportedModes
            .filter {
                it.physicalWidth == currentMode.physicalWidth &&
                    it.physicalHeight == currentMode.physicalHeight
            }
            .maxByOrNull { it.refreshRate }
            ?: currentMode

        val attrs = window.attributes
        val changed = attrs.preferredDisplayModeId != bestMode.modeId
        if (changed) {
            attrs.preferredDisplayModeId = bestMode.modeId
            window.attributes = attrs
        }

        val modesSummary = supportedModes.joinToString(", ") {
            "${it.modeId}:${it.physicalWidth}x${it.physicalHeight}@${it.refreshRate}Hz"
        }
        Log.i(
            TAG,
            "current=${currentMode.modeId}:${currentMode.physicalWidth}x${currentMode.physicalHeight}@${currentMode.refreshRate}Hz " +
                "selected=${bestMode.modeId}:${bestMode.physicalWidth}x${bestMode.physicalHeight}@${bestMode.refreshRate}Hz " +
                "changed=$changed supported=[$modesSummary]",
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        playerPlugin?.dispose()
        extractorPlugin?.dispose()
        systemMotionPlugin?.dispose()
        playerPlugin = KaraokePlayerPlugin.register(flutterEngine, this)
        extractorPlugin = NewPipeExtractorPlugin.register(flutterEngine)
        systemMotionPlugin = SystemMotionPlugin.register(flutterEngine, this)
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
        systemMotionPlugin?.dispose()
        systemMotionPlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        playerPlugin?.dispose()
        playerPlugin = null
        extractorPlugin?.dispose()
        extractorPlugin = null
        systemMotionPlugin?.dispose()
        systemMotionPlugin = null
        super.onDestroy()
    }
}
