package com.stagecast.tv

import android.content.Context
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes Android Developer Options animation scales (`WINDOW_ANIMATION_SCALE`,
 * `TRANSITION_ANIMATION_SCALE`, and `ANIMATOR_DURATION_SCALE`) to Flutter over
 * MethodChannel + EventChannel and pushes live updates via ContentObserver.
 */
class SystemMotionPlugin private constructor(
    private val context: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "StageCastMotion"
        const val METHOD_CHANNEL = "com.stagecast.tv/system_motion"
        const val EVENT_CHANNEL = "com.stagecast.tv/system_motion_events"

        fun register(flutterEngine: FlutterEngine, context: Context): SystemMotionPlugin {
            val plugin = SystemMotionPlugin(context.applicationContext)
            plugin.attachToEngine(flutterEngine)
            return plugin
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var observerRegistered: Boolean = false
    private var lastEmitted: Map<String, Double>? = null

    private val settingsObserver = object : ContentObserver(mainHandler) {
        override fun onChange(selfChange: Boolean) {
            emitIfChanged()
        }
    }

    private fun attachToEngine(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(messenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }
    }

    private fun sanitizeScale(value: Float): Double {
        return if (!value.isFinite()) 1.0 else value.toDouble().coerceAtLeast(0.0)
    }

    private fun readScales(): Map<String, Double> {
        val resolver = context.contentResolver
        val window = sanitizeScale(
            Settings.Global.getFloat(resolver, Settings.Global.WINDOW_ANIMATION_SCALE, 1.0f),
        )
        val transition = sanitizeScale(
            Settings.Global.getFloat(resolver, Settings.Global.TRANSITION_ANIMATION_SCALE, 1.0f),
        )
        val animator = sanitizeScale(
            Settings.Global.getFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1.0f),
        )
        return mapOf(
            "window" to window,
            "transition" to transition,
            "animator" to animator,
        )
    }

    private fun registerObserver() {
        if (observerRegistered) return
        val resolver = context.contentResolver
        val uris = listOfNotNull(
            Settings.Global.getUriFor(Settings.Global.WINDOW_ANIMATION_SCALE),
            Settings.Global.getUriFor(Settings.Global.TRANSITION_ANIMATION_SCALE),
            Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE),
        )
        try {
            for (uri in uris) {
                resolver.registerContentObserver(uri, false, settingsObserver)
            }
            observerRegistered = true
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to register ContentObserver for animation scales", t)
        }
    }

    private fun unregisterObserver() {
        if (!observerRegistered) return
        try {
            context.contentResolver.unregisterContentObserver(settingsObserver)
        } catch (_: Throwable) {
            // Safe to ignore if already unregistered.
        }
        observerRegistered = false
    }

    private fun emitIfChanged(force: Boolean = false) {
        val sink = eventSink ?: return
        val scales = readScales()
        if (force || scales != lastEmitted) {
            lastEmitted = scales
            Log.i(TAG, "animation scales updated: $scales")
            sink.success(scales)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAnimationScales" -> {
                val scales = readScales()
                Log.i(TAG, "getAnimationScales: $scales")
                result.success(scales)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        registerObserver()
        emitIfChanged(force = true)
    }

    override fun onCancel(arguments: Any?) {
        unregisterObserver()
        eventSink = null
    }

    fun refresh() {
        mainHandler.post { emitIfChanged() }
    }

    fun dispose() {
        unregisterObserver()
        eventSink = null
        lastEmitted = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
    }
}
