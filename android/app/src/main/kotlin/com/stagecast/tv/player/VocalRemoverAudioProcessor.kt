package com.stagecast.tv.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.exp

/**
 * Center-channel phase-cancellation vocal remover with ~150 Hz low-pass bass
 * preservation for 16-bit PCM stereo streams.
 *
 * Placed before SonicAudioProcessor in DefaultAudioSink's audio processor chain
 * so pitch/tempo shifting operates cleanly on the vocal-reduced signal.
 */
@OptIn(UnstableApi::class)
class VocalRemoverAudioProcessor : BaseAudioProcessor() {

    companion object {
        private const val CUTOFF_HZ = 150.0
        private const val SIDE_COMPENSATION_DELTA = 0.41421356f // sqrt(2) - 1
        private const val SMOOTH_TIME_SEC = 0.005
        private const val BYPASS_THRESHOLD = 0.999f
        private const val PCM16_MIN = -32768f
        private const val PCM16_MAX = 32767f
    }

    @Volatile
    var vocalCutEnabled: Boolean = false

    @Volatile
    var vocalVolume: Float = 0f

    private var lpAlpha: Float = 0f
    private var smoothAlpha: Float = 0f
    private var lowPassState: Float = 0f
    private var smoothedVocalVolume: Float = 0f
    private var wasEnabled: Boolean = false

    override fun onConfigure(
        inputAudioFormat: AudioProcessor.AudioFormat,
    ): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            inputAudioFormat.channelCount != 2 ||
            inputAudioFormat.sampleRate <= 0
        ) {
            // Gracefully bypass non-stereo or non-PCM16 streams without throwing.
            return AudioProcessor.AudioFormat.NOT_SET
        }

        lpAlpha = (1.0 - exp(-2.0 * PI * CUTOFF_HZ / inputAudioFormat.sampleRate)).toFloat()
        smoothAlpha = (1.0 - exp(-1.0 / (SMOOTH_TIME_SEC * inputAudioFormat.sampleRate))).toFloat()
        lowPassState = 0f
        smoothedVocalVolume = 0f
        wasEnabled = false
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) {
            return
        }

        val enabled = vocalCutEnabled
        val targetVol = vocalVolume.coerceIn(0f, 1f)
        val output = replaceOutputBuffer(remaining)

        if (!enabled || targetVol >= BYPASS_THRESHOLD) {
            if (wasEnabled) {
                lowPassState = 0f
                wasEnabled = false
            }
            output.put(inputBuffer)
            output.flip()
            return
        }

        if (!wasEnabled) {
            lowPassState = 0f
            smoothedVocalVolume = targetVol
            wasEnabled = true
        }

        while (inputBuffer.remaining() >= 4) {
            val left = inputBuffer.short.toFloat()
            val right = inputBuffer.short.toFloat()

            val mid = (left + right) * 0.5f
            val side = (left - right) * 0.5f

            // Preserve centered low-end (kick/bass) below ~150 Hz via single-pole LPF.
            lowPassState += lpAlpha * (mid - lowPassState)
            val midHigh = mid - lowPassState

            // Smooth vocal attenuation transitions (~5 ms) to avoid zipper noise.
            smoothedVocalVolume += smoothAlpha * (targetVol - smoothedVocalVolume)
            val v = smoothedVocalVolume
            val sideGain = 1.0f + SIDE_COMPENSATION_DELTA * (1.0f - v)
            val midOut = lowPassState + midHigh * v
            val scaledSide = side * sideGain

            val outLeft = (midOut + scaledSide)
                .coerceIn(PCM16_MIN, PCM16_MAX)
                .toInt()
                .toShort()
            val outRight = (midOut - scaledSide)
                .coerceIn(PCM16_MIN, PCM16_MAX)
                .toInt()
                .toShort()

            output.putShort(outLeft)
            output.putShort(outRight)
        }

        if (inputBuffer.hasRemaining()) {
            inputBuffer.position(inputBuffer.limit())
        }

        output.flip()
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        lowPassState = 0f
        smoothedVocalVolume = 0f
        wasEnabled = false
    }

    override fun onReset() {
        lowPassState = 0f
        smoothedVocalVolume = 0f
        wasEnabled = false
        lpAlpha = 0f
        smoothAlpha = 0f
    }
}
