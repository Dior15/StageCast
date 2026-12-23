package com.stagecast.tv.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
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
import androidx.media3.datasource.DataSource
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import java.util.ArrayList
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
        private const val MIN_BUFFER_MS = 15_000
        private const val MAX_BUFFER_MS = 30_000
        private const val BUFFER_FOR_PLAYBACK_MS = 1_000
        private const val BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS = 2_000
        private const val BACK_BUFFER_DURATION_MS = 10_000
        private const val POSITION_TICK_MS = 200L
        private const val LYRICS_POSITION_TICK_MS = 100L
        private const val MIN_SEMITONES = -6
        private const val MAX_SEMITONES = 6
        private const val MIN_TEMPO = 0.75f
        private const val MAX_TEMPO = 1.25f
        private const val MIN_AV_SYNC_OFFSET_MS = -250
        private const val MAX_AV_SYNC_OFFSET_MS = 250
        private const val MIN_OUTRO_TRACK_DURATION_MS = 15_000L
        private const val OUTRO_START_RATIO = 0.80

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
    private val soundboardPlayer = SoundboardPlayer(context)
    private val vocalRemoverProcessor = VocalRemoverAudioProcessor()
    private val silenceMonitorProcessor = SilenceMonitorAudioProcessor { dbfs, silentDurationMs ->
        mainHandler.post { handleSilenceDetected(dbfs, silentDurationMs) }
    }

    @Volatile
    private var currentAvSyncOffsetMs: Int = 0

    @Volatile
    private var lyricsActive: Boolean = false

    private var currentVideoResizeMode: String = "fit"

    private var currentSemitones: Int = 0
    private var currentTempo: Float = 1.0f
    private var currentPitchMultiplier: Float = 1.0f
    private var isMergedStream: Boolean = false
    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var hasRenderedFirstFrame: Boolean = false
    private var loadStartedElapsedMs: Long = 0L
    private var loggedReadyForCurrentLoad: Boolean = false
    private var loggedFirstFrameForCurrentLoad: Boolean = false
    private var lastErrorMessage: String? = null
    private var lastErrorCode: Int? = null
    private var lastErrorRecoverable: Boolean = false
    private var isTicking: Boolean = false

    private val playbackHttpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectionPool(ConnectionPool(5, 5, TimeUnit.MINUTES))
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }

    private val dataSourceFactory: DataSource.Factory by lazy {
        YouTubeChunkedDataSource.Factory(playbackHttpClient)
    }

    private val progressiveFactory: ProgressiveMediaSource.Factory by lazy {
        ProgressiveMediaSource.Factory(dataSourceFactory)
    }

    private fun currentTickIntervalMs(): Long {
        return if (lyricsActive) LYRICS_POSITION_TICK_MS else POSITION_TICK_MS
    }

    private val positionTickRunnable = object : Runnable {
        override fun run() {
            if (!isTicking) return
            updateSilenceMonitoringState()
            emitState()
            val p = player
            if (p != null && (p.isPlaying || p.playbackState == Player.STATE_BUFFERING)) {
                mainHandler.postDelayed(this, currentTickIntervalMs())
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

    private inner class AvSyncVideoRenderer(
        context: Context,
        mediaCodecSelector: MediaCodecSelector,
        codecAdapterFactory: MediaCodecAdapter.Factory,
        allowedJoiningTimeMs: Long,
        enableDecoderFallback: Boolean,
        eventHandler: Handler,
        eventListener: VideoRendererEventListener,
        maxDroppedFramesToNotify: Int,
    ) : MediaCodecVideoRenderer(
        Builder(context)
            .setMediaCodecSelector(mediaCodecSelector)
            .setCodecAdapterFactory(codecAdapterFactory)
            .setAllowedJoiningTimeMs(allowedJoiningTimeMs)
            .setEnableDecoderFallback(enableDecoderFallback)
            .setEventHandler(eventHandler)
            .setEventListener(eventListener)
            .setMaxDroppedFramesToNotify(maxDroppedFramesToNotify),
    ) {
        override fun render(positionUs: Long, elapsedRealtimeUs: Long) {
            val offsetUs = currentAvSyncOffsetMs.toLong() * 1_000L
            val adjustedPositionUs = if (offsetUs == 0L) {
                positionUs
            } else {
                (positionUs - offsetUs).coerceAtLeast(0L)
            }
            super.render(adjustedPositionUs, elapsedRealtimeUs)
        }
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }

        val renderersFactory = object : DefaultRenderersFactory(context) {
            override fun buildVideoRenderers(
                context: Context,
                extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector,
                enableDecoderFallback: Boolean,
                eventHandler: Handler,
                eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long,
                out: ArrayList<Renderer>,
            ) {
                out.add(
                    AvSyncVideoRenderer(
                        context = context,
                        mediaCodecSelector = mediaCodecSelector,
                        codecAdapterFactory = codecAdapterFactory,
                        allowedJoiningTimeMs = allowedVideoJoiningTimeMs,
                        enableDecoderFallback = enableDecoderFallback,
                        eventHandler = eventHandler,
                        eventListener = eventListener,
                        maxDroppedFramesToNotify = MAX_DROPPED_VIDEO_FRAME_COUNT_TO_NOTIFY,
                    ),
                )
            }

            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                // Disable AudioTrack playback params and float output so 16-bit PCM
                // flows through SilenceMonitorAudioProcessor -> VocalRemoverAudioProcessor
                // before SonicAudioProcessor.
                return DefaultAudioSink.Builder(context)
                    .setAudioProcessors(arrayOf(silenceMonitorProcessor, vocalRemoverProcessor))
                    .setEnableFloatOutput(false)
                    .setEnableAudioTrackPlaybackParams(false)
                    .build()
            }
        }

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                MIN_BUFFER_MS,
                MAX_BUFFER_MS,
                BUFFER_FOR_PLAYBACK_MS,
                BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
            )
            .setBackBuffer(BACK_BUFFER_DURATION_MS, /* retainBackBufferFromKeyframe = */ false)
            .setTargetBufferBytes(TARGET_BUFFER_BYTES)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()

        val audioAttributes = AudioAttributes.Builder()
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .setUsage(C.USAGE_MEDIA)
            .build()

        val created = ExoPlayer.Builder(context, renderersFactory)
            .setLoadControl(loadControl)
            .setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF)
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
        view.setResizeMode(currentVideoResizeMode)
        if (hasRenderedFirstFrame) {
            view.hideShutter()
        } else {
            view.showShutter()
        }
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
        silenceMonitorProcessor.monitoringEnabled = false
        silenceMonitorProcessor.resetWindow()
        soundboardPlayer.release()
        activeSurfaceView?.let { view ->
            player?.let { view.detachPlayer(it) }
        }
        activeSurfaceView = null
        hasRenderedFirstFrame = false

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
                    val vocalCut = call.argument<Boolean>("vocalCut") ?: vocalRemoverProcessor.vocalCutEnabled
                    val vocalVolume =
                        (call.argument<Number>("vocalVolume")?.toFloat() ?: vocalRemoverProcessor.vocalVolume)
                            .coerceIn(0f, 1f)
                    val lyricsActive = call.argument<Boolean>("lyricsActive") ?: this.lyricsActive
                    val startPositionMs =
                        call.argument<Number>("startPositionMs")?.toLong()?.coerceAtLeast(0L) ?: 0L
                    loadStream(
                        videoUrl,
                        audioUrl,
                        autoPlay,
                        semitones,
                        tempo,
                        vocalCut,
                        vocalVolume,
                        lyricsActive,
                        startPositionMs,
                    )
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
                    silenceMonitorProcessor.resetWindow()
                    updateSilenceMonitoringState()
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
                    silenceMonitorProcessor.resetWindow()
                    updateSilenceMonitoringState()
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

                "setVocalCut" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    vocalRemoverProcessor.vocalCutEnabled = enabled
                    call.argument<Number>("volume")?.toFloat()?.let {
                        vocalRemoverProcessor.vocalVolume = it.coerceIn(0f, 1f)
                    }
                    emitState()
                    result.success(null)
                }

                "setVocalVolume" -> {
                    val volume = (call.argument<Number>("volume")?.toFloat() ?: 0f).coerceIn(0f, 1f)
                    vocalRemoverProcessor.vocalVolume = volume
                    emitState()
                    result.success(null)
                }

                "setVocalBandGamma" -> {
                    val gamma = (
                        call.argument<Number>("gamma")?.toFloat()
                            ?: VocalRemoverAudioProcessor.DEFAULT_VOCAL_BAND_GAMMA
                        ).coerceIn(
                        VocalRemoverAudioProcessor.MIN_VOCAL_BAND_GAMMA,
                        VocalRemoverAudioProcessor.MAX_VOCAL_BAND_GAMMA,
                    )
                    vocalRemoverProcessor.vocalBandGamma = gamma
                    emitState()
                    result.success(null)
                }

                "setVocalBassKeepHz" -> {
                    val hz = (
                        call.argument<Number>("hz")?.toInt()
                            ?: VocalRemoverAudioProcessor.DEFAULT_BASS_KEEP_HZ
                        ).coerceIn(
                        VocalRemoverAudioProcessor.MIN_BASS_KEEP_HZ,
                        VocalRemoverAudioProcessor.MAX_BASS_KEEP_HZ,
                    )
                    vocalRemoverProcessor.vocalBassKeepHz = hz
                    emitState()
                    result.success(null)
                }

                "setSoundboardVolume" -> {
                    val volume = (call.argument<Number>("volume")?.toFloat() ?: 1.0f)
                        .coerceIn(0f, 1f)
                    soundboardPlayer.volume = volume
                    result.success(null)
                }

                "setVideoResizeMode" -> {
                    val rawMode = call.argument<String>("mode")?.trim()?.lowercase().orEmpty()
                    currentVideoResizeMode = if (rawMode == "fill") "fill" else "fit"
                    activeSurfaceView?.setResizeMode(currentVideoResizeMode)
                    result.success(null)
                }

                "setSilenceMonitorConfig" -> {
                    val thresholdDbfs = (
                        call.argument<Number>("thresholdDbfs")?.toDouble()
                            ?: SilenceMonitorAudioProcessor.DEFAULT_SILENCE_THRESHOLD_DBFS
                        ).coerceIn(-65.0, -25.0)
                    val requiredWindows = (
                        call.argument<Number>("requiredWindows")?.toInt()
                            ?: SilenceMonitorAudioProcessor.DEFAULT_REQUIRED_SILENT_WINDOWS
                        ).coerceIn(4, 40)
                    silenceMonitorProcessor.silenceThresholdDbfs = thresholdDbfs
                    silenceMonitorProcessor.requiredSilentWindows = requiredWindows
                    silenceMonitorProcessor.resetWindow()
                    result.success(null)
                }

                "setLyricsActive" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    lyricsActive = enabled
                    emitState()
                    if (isTicking) {
                        mainHandler.removeCallbacks(positionTickRunnable)
                        mainHandler.postDelayed(positionTickRunnable, currentTickIntervalMs())
                    }
                    result.success(null)
                }

                "setAvSyncOffset" -> {
                    val offsetMs = (call.argument<Number>("offsetMs")?.toInt() ?: 0)
                        .coerceIn(MIN_AV_SYNC_OFFSET_MS, MAX_AV_SYNC_OFFSET_MS)
                    currentAvSyncOffsetMs = offsetMs
                    emitState()
                    result.success(null)
                }

                "playSfx" -> {
                    val sfxId = call.argument<String>("sfxId")?.trim().orEmpty()
                    val played = soundboardPlayer.play(sfxId)
                    result.success(played)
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
        vocalCut: Boolean,
        vocalVolume: Float,
        lyricsActive: Boolean,
        startPositionMs: Long,
    ) {
        val exo = ensurePlayer()
        lastErrorMessage = null
        lastErrorCode = null
        lastErrorRecoverable = false
        videoWidth = 0
        videoHeight = 0
        hasRenderedFirstFrame = false
        loadStartedElapsedMs = SystemClock.elapsedRealtime()
        loggedReadyForCurrentLoad = false
        loggedFirstFrameForCurrentLoad = false
        activeSurfaceView?.showShutter()
        silenceMonitorProcessor.monitoringEnabled = false
        silenceMonitorProcessor.resetWindow()

        val videoSource = progressiveFactory.createMediaSource(MediaItem.fromUri(videoUrl))
        val mediaSource = if (!audioUrl.isNullOrBlank()) {
            val audioSource = progressiveFactory.createMediaSource(MediaItem.fromUri(audioUrl))
            isMergedStream = true
            MergingMediaSource(
                /* adjustPeriodTimeOffsets = */ true,
                /* clipDurations = */ true,
                videoSource,
                audioSource,
            )
        } else {
            isMergedStream = false
            videoSource
        }

        vocalRemoverProcessor.vocalCutEnabled = vocalCut
        vocalRemoverProcessor.vocalVolume = vocalVolume
        this.lyricsActive = lyricsActive
        applyPlaybackParameters(semitones, tempo)
        if (startPositionMs > 0L) {
            exo.setMediaSource(mediaSource, startPositionMs)
        } else {
            exo.setMediaSource(mediaSource)
        }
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
        lyricsActive = false
        silenceMonitorProcessor.monitoringEnabled = false
        silenceMonitorProcessor.resetWindow()
        lastErrorMessage = null
        lastErrorCode = null
        lastErrorRecoverable = false
        isMergedStream = false
        videoWidth = 0
        videoHeight = 0
        hasRenderedFirstFrame = false
        loadStartedElapsedMs = 0L
        loggedReadyForCurrentLoad = false
        loggedFirstFrameForCurrentLoad = false
        activeSurfaceView?.showShutter()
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
            lastErrorCode = null
            lastErrorRecoverable = false
        }
        if (playbackState == Player.STATE_READY &&
            !loggedReadyForCurrentLoad &&
            loadStartedElapsedMs > 0L
        ) {
            loggedReadyForCurrentLoad = true
            val elapsedMs = SystemClock.elapsedRealtime() - loadStartedElapsedMs
            Log.i(TAG, "Playback READY in ${elapsedMs}ms (merged=$isMergedStream)")
        }
        updateSilenceMonitoringState()
        emitState()
        updateTickerState()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        updateSilenceMonitoringState()
        emitState()
        updateTickerState()
    }

    override fun onRenderedFirstFrame() {
        hasRenderedFirstFrame = true
        if (!loggedFirstFrameForCurrentLoad && loadStartedElapsedMs > 0L) {
            loggedFirstFrameForCurrentLoad = true
            val elapsedMs = SystemClock.elapsedRealtime() - loadStartedElapsedMs
            Log.i(TAG, "First frame rendered in ${elapsedMs}ms (merged=$isMergedStream)")
        }
        activeSurfaceView?.hideShutter()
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
        silenceMonitorProcessor.monitoringEnabled = false
        silenceMonitorProcessor.resetWindow()
        lastErrorCode = error.errorCode
        lastErrorRecoverable = isRecoverableStreamError(error)
        lastErrorMessage = friendlyPlaybackError(error)
        stopTicker()
        emitState()
    }

    private fun isRecoverableStreamError(error: PlaybackException): Boolean {
        return when (error.errorCode) {
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_IO_UNSPECIFIED -> true
            else -> false
        }
    }

    private fun updateSilenceMonitoringState() {
        val exo = player
        val durationMs = exo?.duration?.takeIf { it != C.TIME_UNSET && it > 0L } ?: 0L
        val positionMs = exo?.currentPosition?.coerceAtLeast(0L) ?: 0L
        val enabled = exo != null &&
            exo.isPlaying &&
            durationMs >= MIN_OUTRO_TRACK_DURATION_MS &&
            positionMs >= (durationMs * OUTRO_START_RATIO).toLong()
        silenceMonitorProcessor.monitoringEnabled = enabled
    }

    private fun handleSilenceDetected(dbfs: Double, silentDurationMs: Long) {
        val exo = player ?: return
        if (!exo.isPlaying) return
        val durationMs = exo.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: return
        val positionMs = exo.currentPosition.coerceAtLeast(0L)
        if (durationMs < MIN_OUTRO_TRACK_DURATION_MS ||
            positionMs < (durationMs * OUTRO_START_RATIO).toLong()
        ) {
            return
        }
        eventSink?.success(
            mapOf(
                "event" to "onSilenceDetected",
                "dbfs" to dbfs,
                "silentDurationMs" to silentDurationMs,
                "positionMs" to positionMs,
                "durationMs" to durationMs,
            ),
        )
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
            mainHandler.postDelayed(positionTickRunnable, currentTickIntervalMs())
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
            "vocalCut" to vocalRemoverProcessor.vocalCutEnabled,
            "vocalVolume" to vocalRemoverProcessor.vocalVolume.toDouble(),
            "vocalBandGamma" to vocalRemoverProcessor.vocalBandGamma.toDouble(),
            "lyricsActive" to lyricsActive,
            "avSyncOffsetMs" to currentAvSyncOffsetMs,
            "errorMessage" to lastErrorMessage,
            "errorCode" to lastErrorCode,
            "isRecoverableError" to lastErrorRecoverable,
        )
    }
}
