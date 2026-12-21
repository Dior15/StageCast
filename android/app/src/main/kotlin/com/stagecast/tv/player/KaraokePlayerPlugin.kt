package com.stagecast.tv.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.pow

/**
 * Native Media3 ExoPlayer bridge for StageCast TV.
 *
 * Exposes MethodChannel/EventChannel controls for:
 * - Single progressive streams and dual video+audio MergingMediaSource streams.
 * - Real-time pitch transposition (-6..+6 semitones) via SonicAudioProcessor.
 * - Real-time tempo control (0.75x..1.25x) independent of pitch.
 * - SurfaceView binding via KaraokeSurfaceView PlatformView.
 */
@OptIn(UnstableApi::class)
class KaraokePlayerPlugin private constructor(
    private val context: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, Player.Listener {

    companion object {
        private const val TAG = "KaraokePlayerPlugin"
        const val METHOD_CHANNEL = "com.stagecast.tv/player"
        const val EVENT_CHANNEL = "com.stagecast.tv/player_events"
        const val SURFACE_VIEW_TYPE = "com.stagecast.tv/karaoke_surface"

        private const val TARGET_BUFFER_BYTES = 32 * 1024 * 1024 // 32 MB cap for 2 GB dongles
        private const val POSITION_TICK_MS = 200L
        private const val MIN_SEMITONES = -6
        private const val MAX_SEMITONES = 6
        private const val MIN_TEMPO = 0.75f
        private const val MAX_TEMPO = 1.25f

        fun pitchForSemitones(semitones: Int): Float {
            return 2.0.pow(semitones / 12.0).toFloat()
        }

        fun register(flutterEngine: FlutterEngine, context: Context): KaraokePlayerPlugin {
            val plugin = KaraokePlayerPlugin(context.applicationContext)
            plugin.attachToEngine(flutterEngine)
            return plugin
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var activeSurfaceView: KaraokeSurfaceView? = null

    private var currentSemitones: Int = 0
    private var currentTempo: Float = 1.0f
    private var currentPitchMultiplier: Float = 1.0f
    private var isMergedStream: Boolean = false
    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var lastErrorMessage: String? = null
    private var isTicking: Boolean = false

    private val dataSourceFactory: DefaultHttpDataSource.Factory by lazy {
        DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(15_000)
    }

    private val progressiveFactory: ProgressiveMediaSource.Factory by lazy {
        ProgressiveMediaSource.Factory(dataSourceFactory)
    }

    private val positionTickRunnable = object : Runnable {
        override fun run() {
            if (!isTicking) return
            emitState()
            val p = player
            if (p != null && (p.isPlaying || p.playbackState == Player.STATE_BUFFERING)) {
                mainHandler.postDelayed(this, POSITION_TICK_MS)
            } else {
                isTicking = false
            }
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
        flutterEngine.platformViewsController.registry.registerViewFactory(
            SURFACE_VIEW_TYPE,
            KaraokeSurfaceViewFactory(this),
        )
        ensurePlayer()
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }

        val renderersFactory = object : DefaultRenderersFactory(context) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                // Disable AudioTrack playback params so Media3's SonicAudioProcessor
                // consistently handles pitch/tempo DSP across TV dongle hardware.
                // Milestone 4 inserts VocalRemoverAudioProcessor via .setAudioProcessors(...).
                return DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(false)
                    .build()
            }
        }

        val loadControl = DefaultLoadControl.Builder()
            .setTargetBufferBytes(TARGET_BUFFER_BYTES)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()

        val audioAttributes = AudioAttributes.Builder()
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .setUsage(C.USAGE_MEDIA)
            .build()

        val created = ExoPlayer.Builder(context, renderersFactory)
            .setLoadControl(loadControl)
            .build()
            .apply {
                setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
                addListener(this@KaraokePlayerPlugin)
            }

        player = created
        activeSurfaceView?.attachPlayer(created)
        return created
    }

    fun attachSurfaceView(view: KaraokeSurfaceView) {
        activeSurfaceView = view
        player?.let { view.attachPlayer(it) }
    }

    fun detachSurfaceView(view: KaraokeSurfaceView) {
        if (activeSurfaceView === view) {
            player?.let { view.detachPlayer(it) }
            activeSurfaceView = null
        }
    }

    fun onHostPause() {
        player?.pause()
    }

    fun dispose() {
        stopTicker()
        activeSurfaceView?.let { view ->
            player?.let { view.detachPlayer(it) }
        }
        activeSurfaceView = null

        player?.let {
            it.removeListener(this)
            it.release()
        }
        player = null

        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null
    }

    // EventChannel.StreamHandler
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        emitState()
        updateTickerState()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        stopTicker()
    }

    // MethodChannel.MethodCallHandler
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> {
                    val videoUrl = call.argument<String>("videoUrl")?.trim().orEmpty()
                    if (videoUrl.isEmpty()) {
                        result.error("INVALID_ARGS", "videoUrl must not be empty", null)
                        return
                    }
                    val audioUrl = call.argument<String>("audioUrl")?.trim()
                    val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                    val semitones = call.argument<Int>("semitones") ?: currentSemitones
                    val tempo = (call.argument<Double>("tempo") ?: currentTempo.toDouble()).toFloat()
                    loadStream(videoUrl, audioUrl, autoPlay, semitones, tempo)
                    result.success(null)
                }

                "play" -> {
                    ensurePlayer().play()
                    emitState()
                    result.success(null)
                }

                "pause" -> {
                    ensurePlayer().pause()
                    emitState()
                    result.success(null)
                }

                "seekTo" -> {
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    ensurePlayer().seekTo(positionMs.coerceAtLeast(0L))
                    emitState()
                    result.success(null)
                }

                "seekRelative" -> {
                    val deltaMs = call.argument<Number>("deltaMs")?.toLong() ?: 0L
                    val exo = ensurePlayer()
                    val duration = exo.duration.takeIf { it != C.TIME_UNSET && it > 0L }
                    val target = (exo.currentPosition + deltaMs).let { candidate ->
                        if (duration != null) candidate.coerceIn(0L, duration) else candidate.coerceAtLeast(0L)
                    }
                    exo.seekTo(target)
                    emitState()
                    result.success(null)
                }

                "setPitch" -> {
                    val semitones = call.argument<Number>("semitones")?.toInt() ?: 0
                    applyPlaybackParameters(semitones, currentTempo)
                    emitState()
                    result.success(null)
                }

                "setTempo" -> {
                    val tempo = call.argument<Number>("tempo")?.toFloat() ?: 1.0f
                    applyPlaybackParameters(currentSemitones, tempo)
                    emitState()
                    result.success(null)
                }

                "stop" -> {
                    stopPlayback()
                    result.success(null)
                }

                "getState" -> {
                    result.success(buildStateMap())
                }

                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "Method call '${call.method}' failed", t)
            result.error("PLAYER_ERROR", "Unexpected player error.", null)
        }
    }

    private fun loadStream(
        videoUrl: String,
        audioUrl: String?,
        autoPlay: Boolean,
        semitones: Int,
        tempo: Float,
    ) {
        val exo = ensurePlayer()
        lastErrorMessage = null
        videoWidth = 0
        videoHeight = 0

        val videoSource = progressiveFactory.createMediaSource(MediaItem.fromUri(videoUrl))
        val mediaSource = if (!audioUrl.isNullOrBlank()) {
            val audioSource = progressiveFactory.createMediaSource(MediaItem.fromUri(audioUrl))
            isMergedStream = true
            MergingMediaSource(true, videoSource, audioSource)
        } else {
            isMergedStream = false
            videoSource
        }

        applyPlaybackParameters(semitones, tempo)
        exo.setMediaSource(mediaSource)
        exo.playWhenReady = autoPlay
        exo.prepare()
        emitState()
        updateTickerState()
    }

    private fun applyPlaybackParameters(semitones: Int, tempo: Float) {
        val clampedSemitones = semitones.coerceIn(MIN_SEMITONES, MAX_SEMITONES)
        val clampedTempo = tempo.coerceIn(MIN_TEMPO, MAX_TEMPO)
        val pitch = pitchForSemitones(clampedSemitones)

        currentSemitones = clampedSemitones
        currentTempo = clampedTempo
        currentPitchMultiplier = pitch

        ensurePlayer().playbackParameters = PlaybackParameters(clampedTempo, pitch)
    }

    private fun stopPlayback() {
        stopTicker()
        lastErrorMessage = null
        isMergedStream = false
        videoWidth = 0
        videoHeight = 0
        player?.let {
            it.stop()
            it.clearMediaItems()
        }
        emitState()
    }

    // Player.Listener callbacks
    override fun onPlaybackStateChanged(playbackState: Int) {
        if (playbackState != Player.STATE_IDLE) {
            lastErrorMessage = null
        }
        emitState()
        updateTickerState()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        emitState()
        updateTickerState()
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        videoWidth = videoSize.width
        videoHeight = videoSize.height
        activeSurfaceView?.updateVideoAspectRatio(
            videoSize.width,
            videoSize.height,
            videoSize.pixelWidthHeightRatio,
        )
        emitState()
    }

    override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) {
        currentTempo = playbackParameters.speed
        currentPitchMultiplier = playbackParameters.pitch
        emitState()
    }

    override fun onPlayerError(error: PlaybackException) {
        Log.e(TAG, "Playback error: ${error.errorCodeName}", error)
        lastErrorMessage = friendlyPlaybackError(error)
        stopTicker()
        emitState()
    }

    private fun friendlyPlaybackError(error: PlaybackException): String {
        return when (error.errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ->
                "Lost connection while streaming. Check your TV's Wi-Fi."
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ->
                "Stream timed out. Please try again."
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS ->
                "Stream expired or was rejected. Press Retry to reload."
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND ->
                "Video stream could not be found."
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED ->
                "Your TV couldn't decode this video format. Try another version."
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED ->
                "Unsupported stream format. Try another version."
            else ->
                "Playback failed. Press Retry or skip to the next song."
        }
    }

    private fun updateTickerState() {
        val p = player
        val shouldTick = eventSink != null &&
            p != null &&
            (p.isPlaying || p.playbackState == Player.STATE_BUFFERING)

        if (shouldTick && !isTicking) {
            isTicking = true
            mainHandler.postDelayed(positionTickRunnable, POSITION_TICK_MS)
        } else if (!shouldTick) {
            stopTicker()
        }
    }

    private fun stopTicker() {
        isTicking = false
        mainHandler.removeCallbacks(positionTickRunnable)
    }

    private fun emitState() {
        val sink = eventSink ?: return
        val stateMap = buildStateMap()
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(stateMap)
        } else {
            mainHandler.post { eventSink?.success(stateMap) }
        }
    }

    private fun buildStateMap(): Map<String, Any?> {
        val exo = player
        val status = when {
            lastErrorMessage != null -> "error"
            exo == null -> "idle"
            exo.playbackState == Player.STATE_IDLE -> "idle"
            exo.playbackState == Player.STATE_BUFFERING -> "buffering"
            exo.playbackState == Player.STATE_ENDED -> "ended"
            exo.isPlaying -> "playing"
            else -> "paused"
        }

        val durationMs = exo?.duration?.takeIf { it != C.TIME_UNSET && it >= 0L } ?: 0L
        val positionMs = exo?.currentPosition?.coerceAtLeast(0L) ?: 0L

        return mapOf(
            "status" to status,
            "isPlaying" to (exo?.isPlaying ?: false),
            "positionMs" to positionMs,
            "durationMs" to durationMs,
            "semitones" to currentSemitones,
            "pitchMultiplier" to currentPitchMultiplier.toDouble(),
            "tempo" to currentTempo.toDouble(),
            "videoWidth" to videoWidth,
            "videoHeight" to videoHeight,
            "isMergedStream" to isMergedStream,
            "errorMessage" to lastErrorMessage,
        )
    }
}
