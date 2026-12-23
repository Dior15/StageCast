package com.stagecast.tv.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * Lightweight pass-through RMS tap for smart outro silence detection.
 *
 * Placed BEFORE [VocalRemoverAudioProcessor] in DefaultAudioSink so mono or
 * center-panned outros are never falsely flagged as silent when Vocal Cut is ON.
 *
 * While [monitoringEnabled] is true (during the final 20% of a track), computes
 * RMS every 250 ms. When 16 consecutive windows (4.0 s) fall below -45 dBFS,
 * invokes [onSilenceDetected] once until reset.
 */
@OptIn(UnstableApi::class)
class SilenceMonitorAudioProcessor(
    private val onSilenceDetected: (dbfs: Double, silentDurationMs: Long) -> Unit,
) : BaseAudioProcessor() {

    companion object {
        private const val WINDOW_DURATION_MS = 250L
        const val DEFAULT_SILENCE_THRESHOLD_DBFS = -45.0
        const val DEFAULT_REQUIRED_SILENT_WINDOWS = 16 // 16 * 250 ms = 4.0 s
        private const val PCM16_FULL_SCALE = 32768.0
        private const val SILENCE_FLOOR_RMS = 1e-9
        private const val SILENCE_FLOOR_DBFS = -120.0
    }

    @Volatile
    var monitoringEnabled: Boolean = false

    @Volatile
    var silenceThresholdDbfs: Double = DEFAULT_SILENCE_THRESHOLD_DBFS

    @Volatile
    var requiredSilentWindows: Int = DEFAULT_REQUIRED_SILENT_WINDOWS

    @Volatile
    private var resetRequested: Boolean = false

    private var samplesPerWindow: Int = 0
    private var accumulatedSqSum: Double = 0.0
    private var accumulatedSamples: Int = 0
    private var consecutiveSilentWindows: Int = 0
    private var silenceEventEmitted: Boolean = false
    private var wasMonitoring: Boolean = false

    /** Thread-safe request to reset RMS window accumulators on the audio thread. */
    fun resetWindow() {
        resetRequested = true
    }

    override fun onConfigure(
        inputAudioFormat: AudioProcessor.AudioFormat,
    ): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            inputAudioFormat.channelCount < 1 ||
            inputAudioFormat.sampleRate <= 0
        ) {
            return AudioProcessor.AudioFormat.NOT_SET
        }

        samplesPerWindow = (
            (inputAudioFormat.sampleRate.toLong() *
                inputAudioFormat.channelCount *
                WINDOW_DURATION_MS) / 1000L
            ).toInt().coerceAtLeast(1)
        resetAccumulators()
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) {
            return
        }

        if (resetRequested) {
            resetRequested = false
            resetAccumulators()
        }

        val enabled = monitoringEnabled && samplesPerWindow > 0
        if (!enabled) {
            if (wasMonitoring) {
                resetAccumulators()
            }
            wasMonitoring = false
        } else {
            if (!wasMonitoring) {
                resetAccumulators()
                wasMonitoring = true
            }
            measureSamples(inputBuffer)
        }

        // Pass audio samples through completely unmodified.
        val output = replaceOutputBuffer(remaining)
        output.put(inputBuffer)
        output.flip()
    }

    private fun measureSamples(inputBuffer: ByteBuffer) {
        var pos = inputBuffer.position()
        val end = inputBuffer.limit() - 1
        while (pos < end) {
            val sample = inputBuffer.getShort(pos).toDouble() / PCM16_FULL_SCALE
            accumulatedSqSum += sample * sample
            accumulatedSamples++
            pos += 2

            if (accumulatedSamples >= samplesPerWindow) {
                val rms = sqrt(accumulatedSqSum / accumulatedSamples)
                val dbfs = if (rms <= SILENCE_FLOOR_RMS) {
                    SILENCE_FLOOR_DBFS
                } else {
                    20.0 * log10(rms)
                }
                accumulatedSqSum = 0.0
                accumulatedSamples = 0

                val thresholdDbfs = silenceThresholdDbfs.coerceIn(-65.0, -25.0)
                val requiredWindows = requiredSilentWindows.coerceIn(4, 40)
                if (dbfs < thresholdDbfs) {
                    consecutiveSilentWindows++
                    if (consecutiveSilentWindows >= requiredWindows &&
                        !silenceEventEmitted
                    ) {
                        silenceEventEmitted = true
                        onSilenceDetected(
                            dbfs,
                            consecutiveSilentWindows * WINDOW_DURATION_MS,
                        )
                    }
                } else {
                    consecutiveSilentWindows = 0
                }
            }
        }
    }

    private fun resetAccumulators() {
        accumulatedSqSum = 0.0
        accumulatedSamples = 0
        consecutiveSilentWindows = 0
        silenceEventEmitted = false
        wasMonitoring = false
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        resetAccumulators()
    }

    override fun onReset() {
        resetAccumulators()
        samplesPerWindow = 0
        resetRequested = false
    }
}
