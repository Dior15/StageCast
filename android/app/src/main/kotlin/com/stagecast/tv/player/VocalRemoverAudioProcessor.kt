package com.stagecast.tv.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Real-time STFT Wiener center-channel vocal suppressor for 16-bit PCM stereo streams.
 *
 * Uses a 1024-point dual-channel packed radix-2 FFT with 75% sqrt-Hann overlap-add
 * (256-sample hop), zero heap allocations during audio processing:
 * - Preserves kick/bass (<= 130 Hz) and upper air/cymbals (>= 10.5 kHz) with
 *   linear-phase raised-cosine transitions.
 * - Preserves natural stereo phase on panned/wide instruments so mono-summed PAs
 *   (e.g., Bose S1 Pro) never suffer anti-phase cancellation.
 * - Applies high-coherence side trimming only when center dominance is overwhelming
 *   (alpha > 0.85) to catch slightly off-center vocals / L-R gain imbalances.
 * - Detects persistent dual-mono tracks (L ≈ R) and backs off cut depth safely while
 *   latching once real stereo content is confirmed.
 * - Crossfades cleanly across OFF <-> ON toggles and applies a soft-knee limiter.
 *
 * Placed before SonicAudioProcessor in DefaultAudioSink's audio processor chain
 * so pitch/tempo shifting operates cleanly on the vocal-reduced signal.
 */
@OptIn(UnstableApi::class)
class VocalRemoverAudioProcessor : BaseAudioProcessor() {

    companion object {
        internal const val FFT_SIZE = 1024
        internal const val HOP_SIZE = 256
        private const val HALF_FFT = FFT_SIZE / 2
        private const val NUM_BINS = HALF_FFT + 1
        private const val OLA_DELAY = FFT_SIZE - HOP_SIZE // 768
        private const val WARMUP_HOPS = OLA_DELAY / HOP_SIZE // 3 hops before the 4th fills stftReady

        private const val BYPASS_THRESHOLD = 0.999f
        private const val FADE_OUT_DONE_THRESHOLD = 0.002f
        private const val PCM16_SCALE = 32768f
        private const val PCM16_MAX_SHORT = 32767f
        private const val EPS = 1e-10f

        const val MIN_BASS_KEEP_HZ = 80
        const val MAX_BASS_KEEP_HZ = 220
        const val DEFAULT_BASS_KEEP_HZ = 130
        private const val BASS_TRANSITION_SPAN_HZ = 90.0
        private const val AIR_ROLL_START_HZ = 6500.0
        private const val AIR_ROLL_END_HZ = 10500.0
        private const val AIR_FLOOR_WEIGHT = 0.20

        const val MIN_VOCAL_BAND_GAMMA = 1.0f
        const val MAX_VOCAL_BAND_GAMMA = 1.8f
        const val DEFAULT_VOCAL_BAND_GAMMA = 1.4f

        private const val VOCAL_GAMMA_LOW_HZ = 250.0
        private const val VOCAL_GAMMA_HIGH_HZ = 4500.0
        private const val GAMMA_OUTER_BAND = 1.8f

        private const val SIDE_TRIM_ALPHA_START = 0.85f
        private const val SIDE_TRIM_ALPHA_SPAN = 0.15f
        private const val SIDE_TRIM_MAX_REDUCTION = 0.55f // ~ -7 dB max at full cut

        private const val MONO_DETECT_LOW_HZ = 200.0
        private const val MONO_DETECT_HIGH_HZ = 6000.0
        private const val MONO_ACTIVE_MID_POWER_MIN = 3.16e-6f // ~ -55 dBFS RMS
        private const val STEREO_CONFIRM_RATIO = 0.015f
        private const val STEREO_CONFIRM_FRAMES = 10 // ~53 ms at 48 kHz
        private const val MONO_BACKOFF_MIN_ACTIVE_SEC = 2.0f
        private const val MONO_BACKOFF_RATIO = 0.003f
        private const val MONO_BACKOFF_FLOOR = 0.25f

        private const val LIMITER_KNEE = 0.95f
        private const val LIMITER_HEADROOM = 0.05f
    }

    private enum class Mode {
        BYPASS,
        WARMING_UP,
        CROSSFADE_IN,
        ACTIVE,
        FADING_OUT,
        CROSSFADE_OUT,
    }

    @Volatile
    var vocalCutEnabled: Boolean = false

    @Volatile
    var vocalVolume: Float = 0f

    @Volatile
    var vocalBandGamma: Float = DEFAULT_VOCAL_BAND_GAMMA

    @Volatile
    var vocalBassKeepHz: Int = DEFAULT_BASS_KEEP_HZ

    private var appliedBassKeepHz: Int = DEFAULT_BASS_KEEP_HZ
    private var configuredSampleRate: Int = 0

    private val fft = Radix2Fft(FFT_SIZE)
    private val analysisWindow = FloatArray(FFT_SIZE)
    private val synthesisWindow = FloatArray(FFT_SIZE)

    private val freqWeight = FloatArray(NUM_BINS)
    private val isVocalGammaBin = BooleanArray(NUM_BINS)

    private val inRingL = FloatArray(FFT_SIZE)
    private val inRingR = FloatArray(FFT_SIZE)
    private val inPendingL = FloatArray(HOP_SIZE)
    private val inPendingR = FloatArray(HOP_SIZE)
    private val olaOutL = FloatArray(FFT_SIZE)
    private val olaOutR = FloatArray(FFT_SIZE)
    private val stftReadyL = FloatArray(HOP_SIZE)
    private val stftReadyR = FloatArray(HOP_SIZE)

    private val fftRe = FloatArray(FFT_SIZE)
    private val fftIm = FloatArray(FFT_SIZE)
    private val midRe = FloatArray(NUM_BINS)
    private val midIm = FloatArray(NUM_BINS)
    private val sideRe = FloatArray(NUM_BINS)
    private val sideIm = FloatArray(NUM_BINS)
    private val rawPm = FloatArray(NUM_BINS)
    private val rawPs = FloatArray(NUM_BINS)
    private val smoothPm = FloatArray(NUM_BINS)
    private val smoothPs = FloatArray(NUM_BINS)

    private var powerAttackAlpha: Float = 0f
    private var powerReleaseAlpha: Float = 0f
    private var cutSmoothAlpha: Float = 0f
    private var monoBackoffDownAlpha: Float = 0f
    private var monoBackoffUpAlpha: Float = 0f
    private var monoRatioSmoothAlpha: Float = 0f
    private var hopSec: Float = 0f
    private var monoDetectStartBin: Int = 1
    private var monoDetectEndBin: Int = HALF_FFT - 1

    private var mode: Mode = Mode.BYPASS
    private var pendingInCount: Int = 0
    private var readyReadPos: Int = 0
    private var warmupHopsRemaining: Int = 0
    private var crossfadePos: Int = 0
    private var smoothedCutDepth: Float = 0f

    private var stereoDetected: Boolean = false
    private var stereoConfirmFrames: Int = 0
    private var activeAudioSec: Float = 0f
    private var smoothedStereoRatio: Float = 0.1f
    private var monoBackoffFactor: Float = 1.0f

    private var configured: Boolean = false

    init {
        val twoPiOverN = (2.0 * PI) / FFT_SIZE
        for (n in 0 until FFT_SIZE) {
            val hann = 0.5 * (1.0 - cos(twoPiOverN * n))
            val w = sqrt(hann).toFloat()
            analysisWindow[n] = w
            // With 75% overlap (4 overlapping frames), sum(hann) == 2.0 exactly.
            synthesisWindow[n] = w * 0.5f
        }
    }

    override fun onConfigure(
        inputAudioFormat: AudioProcessor.AudioFormat,
    ): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            inputAudioFormat.channelCount != 2 ||
            inputAudioFormat.sampleRate <= 0
        ) {
            configured = false
            return AudioProcessor.AudioFormat.NOT_SET
        }

        val sampleRate = inputAudioFormat.sampleRate
        configuredSampleRate = sampleRate
        val binHz = sampleRate.toDouble() / FFT_SIZE
        val targetBassKeepHz = vocalBassKeepHz.coerceIn(MIN_BASS_KEEP_HZ, MAX_BASS_KEEP_HZ)
        rebuildFreqWeights(sampleRate, targetBassKeepHz)
        for (k in 0 until NUM_BINS) {
            val f = k * binHz
            isVocalGammaBin[k] = f in VOCAL_GAMMA_LOW_HZ..VOCAL_GAMMA_HIGH_HZ
        }

        monoDetectStartBin = (MONO_DETECT_LOW_HZ / binHz).roundToInt().coerceIn(1, HALF_FFT - 1)
        monoDetectEndBin = (MONO_DETECT_HIGH_HZ / binHz).roundToInt().coerceIn(monoDetectStartBin, HALF_FFT - 1)

        val hopSeconds = HOP_SIZE.toDouble() / sampleRate
        hopSec = hopSeconds.toFloat()
        powerAttackAlpha = (1.0 - exp(-hopSeconds / 0.012)).toFloat()
        powerReleaseAlpha = (1.0 - exp(-hopSeconds / 0.040)).toFloat()
        cutSmoothAlpha = (1.0 - exp(-hopSeconds / 0.025)).toFloat()
        monoBackoffDownAlpha = (1.0 - exp(-hopSeconds / 0.300)).toFloat()
        monoBackoffUpAlpha = (1.0 - exp(-hopSeconds / 0.150)).toFloat()
        monoRatioSmoothAlpha = (1.0 - exp(-hopSeconds / 0.250)).toFloat()

        resetProcessingState()
        resetMonoDetector()
        configured = true
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0 || !configured) {
            return
        }

        val enabled = vocalCutEnabled
        val targetVol = vocalVolume.coerceIn(0f, 1f)
        val shouldBeActive = enabled && targetVol < BYPASS_THRESHOLD
        val activeCutTarget = if (shouldBeActive) 1.0f - targetVol else 0.0f

        val output = replaceOutputBuffer(remaining)

        if (mode == Mode.BYPASS && !shouldBeActive) {
            output.put(inputBuffer)
            output.flip()
            return
        }

        if (mode == Mode.BYPASS) {
            resetProcessingState()
            mode = Mode.WARMING_UP
            warmupHopsRemaining = WARMUP_HOPS
        }

        while (inputBuffer.remaining() >= 4) {
            val rawLShort = inputBuffer.short
            val rawRShort = inputBuffer.short
            val rawL = rawLShort.toFloat() / PCM16_SCALE
            val rawR = rawRShort.toFloat() / PCM16_SCALE

            when (mode) {
                Mode.BYPASS -> {
                    output.putShort(rawLShort)
                    output.putShort(rawRShort)
                }

                Mode.WARMING_UP -> {
                    output.putShort(rawLShort)
                    output.putShort(rawRShort)
                    inPendingL[pendingInCount] = rawL
                    inPendingR[pendingInCount] = rawR
                    pendingInCount++
                    if (pendingInCount == HOP_SIZE) {
                        pendingInCount = 0
                        if (warmupHopsRemaining > 0) {
                            processHop(targetCutDepth = 0.0f, emitToReady = false)
                            warmupHopsRemaining--
                        } else {
                            // 4th hop yields the first complete 4-window COLA frame.
                            processHop(targetCutDepth = activeCutTarget, emitToReady = true)
                            readyReadPos = 0
                            crossfadePos = 0
                            mode = Mode.CROSSFADE_IN
                        }
                    }
                }

                Mode.CROSSFADE_IN -> {
                    val fade = crossfadePos.toFloat() / HOP_SIZE
                    val outL = rawL * (1.0f - fade) + stftReadyL[readyReadPos] * fade
                    val outR = rawR * (1.0f - fade) + stftReadyR[readyReadPos] * fade
                    output.putShort(softLimitToPcm16(outL))
                    output.putShort(softLimitToPcm16(outR))
                    readyReadPos++
                    crossfadePos++
                    inPendingL[pendingInCount] = rawL
                    inPendingR[pendingInCount] = rawR
                    pendingInCount++
                    if (pendingInCount == HOP_SIZE) {
                        pendingInCount = 0
                        readyReadPos = 0
                        crossfadePos = 0
                        if (shouldBeActive) {
                            processHop(targetCutDepth = activeCutTarget, emitToReady = true)
                            mode = Mode.ACTIVE
                        } else {
                            processHop(targetCutDepth = 0.0f, emitToReady = true)
                            mode = Mode.FADING_OUT
                        }
                    }
                }

                Mode.ACTIVE -> {
                    output.putShort(softLimitToPcm16(stftReadyL[readyReadPos]))
                    output.putShort(softLimitToPcm16(stftReadyR[readyReadPos]))
                    readyReadPos++
                    inPendingL[pendingInCount] = rawL
                    inPendingR[pendingInCount] = rawR
                    pendingInCount++
                    if (pendingInCount == HOP_SIZE) {
                        pendingInCount = 0
                        readyReadPos = 0
                        if (!shouldBeActive) {
                            processHop(targetCutDepth = 0.0f, emitToReady = true)
                            mode = Mode.FADING_OUT
                        } else {
                            processHop(targetCutDepth = activeCutTarget, emitToReady = true)
                        }
                    }
                }

                Mode.FADING_OUT -> {
                    output.putShort(softLimitToPcm16(stftReadyL[readyReadPos]))
                    output.putShort(softLimitToPcm16(stftReadyR[readyReadPos]))
                    readyReadPos++
                    inPendingL[pendingInCount] = rawL
                    inPendingR[pendingInCount] = rawR
                    pendingInCount++
                    if (pendingInCount == HOP_SIZE) {
                        pendingInCount = 0
                        readyReadPos = 0
                        if (shouldBeActive) {
                            processHop(targetCutDepth = activeCutTarget, emitToReady = true)
                            mode = Mode.ACTIVE
                        } else if (smoothedCutDepth <= FADE_OUT_DONE_THRESHOLD) {
                            processHop(targetCutDepth = 0.0f, emitToReady = true)
                            crossfadePos = 0
                            mode = Mode.CROSSFADE_OUT
                        } else {
                            processHop(targetCutDepth = 0.0f, emitToReady = true)
                        }
                    }
                }

                Mode.CROSSFADE_OUT -> {
                    val fade = crossfadePos.toFloat() / HOP_SIZE
                    val outL = stftReadyL[readyReadPos] * (1.0f - fade) + rawL * fade
                    val outR = stftReadyR[readyReadPos] * (1.0f - fade) + rawR * fade
                    output.putShort(softLimitToPcm16(outL))
                    output.putShort(softLimitToPcm16(outR))
                    readyReadPos++
                    crossfadePos++
                    inPendingL[pendingInCount] = rawL
                    inPendingR[pendingInCount] = rawR
                    pendingInCount++
                    if (pendingInCount == HOP_SIZE) {
                        pendingInCount = 0
                        readyReadPos = 0
                        crossfadePos = 0
                        if (shouldBeActive) {
                            processHop(targetCutDepth = activeCutTarget, emitToReady = true)
                            mode = Mode.ACTIVE
                        } else {
                            resetProcessingState()
                            mode = Mode.BYPASS
                        }
                    }
                }
            }
        }

        if (inputBuffer.hasRemaining()) {
            inputBuffer.position(inputBuffer.limit())
        }

        output.flip()
    }

    override fun onQueueEndOfStream() {
        if (!configured) {
            return
        }
        if (mode != Mode.ACTIVE && mode != Mode.FADING_OUT && mode != Mode.CROSSFADE_IN && mode != Mode.CROSSFADE_OUT) {
            return
        }

        val totalTailFrames = FFT_SIZE + pendingInCount
        val output = replaceOutputBuffer(totalTailFrames * 4)
        val cutTarget = if (mode == Mode.ACTIVE && vocalCutEnabled) {
            val v = vocalVolume.coerceIn(0f, 1f)
            if (v < BYPASS_THRESHOLD) 1.0f - v else 0.0f
        } else {
            0.0f
        }

        for (i in 0 until totalTailFrames) {
            output.putShort(softLimitToPcm16(stftReadyL[readyReadPos]))
            output.putShort(softLimitToPcm16(stftReadyR[readyReadPos]))
            readyReadPos++
            inPendingL[pendingInCount] = 0.0f
            inPendingR[pendingInCount] = 0.0f
            pendingInCount++
            if (pendingInCount == HOP_SIZE) {
                pendingInCount = 0
                readyReadPos = 0
                processHop(targetCutDepth = cutTarget, emitToReady = true)
            }
        }

        output.flip()
        resetProcessingState()
        mode = Mode.BYPASS
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        resetProcessingState()
        resetMonoDetector()
        mode = Mode.BYPASS
    }

    override fun onReset() {
        resetProcessingState()
        resetMonoDetector()
        mode = Mode.BYPASS
        configured = false
    }

    private fun rebuildFreqWeights(sampleRate: Int, bassKeepHz: Int) {
        val clampedBass = bassKeepHz.coerceIn(MIN_BASS_KEEP_HZ, MAX_BASS_KEEP_HZ)
        val bassKeep = clampedBass.toDouble()
        val bassFullCut = bassKeep + BASS_TRANSITION_SPAN_HZ
        val binHz = sampleRate.toDouble() / FFT_SIZE
        for (k in 0 until NUM_BINS) {
            val f = k * binHz
            freqWeight[k] = when {
                f <= bassKeep -> 0.0f
                f < bassFullCut -> {
                    val t = (f - bassKeep) / BASS_TRANSITION_SPAN_HZ
                    (0.5 * (1.0 - cos(PI * t))).toFloat()
                }
                f <= AIR_ROLL_START_HZ -> 1.0f
                f < AIR_ROLL_END_HZ -> {
                    val t = (f - AIR_ROLL_START_HZ) / (AIR_ROLL_END_HZ - AIR_ROLL_START_HZ)
                    (AIR_FLOOR_WEIGHT + (1.0 - AIR_FLOOR_WEIGHT) * 0.5 * (1.0 + cos(PI * t))).toFloat()
                }
                else -> AIR_FLOOR_WEIGHT.toFloat()
            }
        }
        appliedBassKeepHz = clampedBass
    }

    private fun processHop(targetCutDepth: Float, emitToReady: Boolean) {
        val desiredBassKeep = vocalBassKeepHz.coerceIn(MIN_BASS_KEEP_HZ, MAX_BASS_KEEP_HZ)
        if (desiredBassKeep != appliedBassKeepHz && configuredSampleRate > 0) {
            rebuildFreqWeights(configuredSampleRate, desiredBassKeep)
        }

        // 1. Shift sliding input frame and append the new hop.
        System.arraycopy(inRingL, HOP_SIZE, inRingL, 0, OLA_DELAY)
        System.arraycopy(inRingR, HOP_SIZE, inRingR, 0, OLA_DELAY)
        System.arraycopy(inPendingL, 0, inRingL, OLA_DELAY, HOP_SIZE)
        System.arraycopy(inPendingR, 0, inRingR, OLA_DELAY, HOP_SIZE)

        // 2. Pack real stereo frame as z[n] = L[n] + j*R[n] with sqrt-Hann analysis window.
        for (n in 0 until FFT_SIZE) {
            val w = analysisWindow[n]
            fftRe[n] = inRingL[n] * w
            fftIm[n] = inRingR[n] * w
        }

        // 3. Single complex forward FFT.
        fft.forward(fftRe, fftIm)

        // 4. Unpack L[k], R[k] -> Mid/Side spectra and instantaneous powers.
        unpackStereoBin(0, fftRe[0], 0.0f, fftIm[0], 0.0f)
        unpackStereoBin(HALF_FFT, fftRe[HALF_FFT], 0.0f, fftIm[HALF_FFT], 0.0f)
        for (k in 1 until HALF_FFT) {
            val m = FFT_SIZE - k
            val reK = fftRe[k]
            val imK = fftIm[k]
            val reM = fftRe[m]
            val imM = fftIm[m]
            val lRe = 0.5f * (reK + reM)
            val lIm = 0.5f * (imK - imM)
            val rRe = 0.5f * (imK + imM)
            val rIm = 0.5f * (reM - reK)
            unpackStereoBin(k, lRe, lIm, rRe, rIm)
        }

        // 5. Update dual-mono detector across core vocal frequencies.
        updateMonoDetector()

        // 6. Smooth cut depth (~25 ms) and combine with mono safety backoff.
        smoothedCutDepth += cutSmoothAlpha * (targetCutDepth - smoothedCutDepth)
        val effectiveCut = (smoothedCutDepth * monoBackoffFactor).coerceIn(0.0f, 1.0f)

        // 7. 3-bin frequency smoothing [0.25, 0.50, 0.25] + asymmetric temporal smoothing.
        for (k in 0 until NUM_BINS) {
            val km = if (k > 0) k - 1 else 0
            val kp = if (k < HALF_FFT) k + 1 else HALF_FFT
            val fPm = 0.25f * rawPm[km] + 0.50f * rawPm[k] + 0.25f * rawPm[kp]
            val fPs = 0.25f * rawPs[km] + 0.50f * rawPs[k] + 0.25f * rawPs[kp]

            val aM = if (fPm > smoothPm[k]) powerAttackAlpha else powerReleaseAlpha
            val aS = if (fPs > smoothPs[k]) powerAttackAlpha else powerReleaseAlpha
            smoothPm[k] += aM * (fPm - smoothPm[k])
            smoothPs[k] += aS * (fPs - smoothPs[k])
        }

        // 8. Selective Wiener center-dominance mask + high-coherence side trim + repack.
        val activeVocalGamma = vocalBandGamma.coerceIn(MIN_VOCAL_BAND_GAMMA, MAX_VOCAL_BAND_GAMMA)
        for (k in 0 until NUM_BINS) {
            val pm = smoothPm[k]
            val ps = smoothPs[k]
            val gamma = if (isVocalGammaBin[k]) activeVocalGamma else GAMMA_OUTER_BAND
            val alpha = ((pm - gamma * ps) / (pm + EPS)).coerceIn(0.0f, 1.0f)
            val w = freqWeight[k]

            val midGain = 1.0f - effectiveCut * w * alpha
            val sideGain = if (alpha > SIDE_TRIM_ALPHA_START) {
                val t = ((alpha - SIDE_TRIM_ALPHA_START) / SIDE_TRIM_ALPHA_SPAN).coerceIn(0.0f, 1.0f)
                1.0f - effectiveCut * w * SIDE_TRIM_MAX_REDUCTION * t * t
            } else {
                1.0f
            }

            val mOutRe = midRe[k] * midGain
            val mOutIm = midIm[k] * midGain
            val sOutRe = sideRe[k] * sideGain
            val sOutIm = sideIm[k] * sideGain

            val lOutRe = mOutRe + sOutRe
            val lOutIm = mOutIm + sOutIm
            val rOutRe = mOutRe - sOutRe
            val rOutIm = mOutIm - sOutIm

            if (k == 0 || k == HALF_FFT) {
                fftRe[k] = lOutRe
                fftIm[k] = rOutRe
            } else {
                val m = FFT_SIZE - k
                fftRe[k] = lOutRe - rOutIm
                fftIm[k] = lOutIm + rOutRe
                fftRe[m] = lOutRe + rOutIm
                fftIm[m] = rOutRe - lOutIm
            }
        }

        // 9. Single complex inverse FFT.
        fft.inverse(fftRe, fftIm)

        // 10. Overlap-add with sqrt-Hann synthesis window and emit ready hop.
        for (n in 0 until FFT_SIZE) {
            val sw = synthesisWindow[n]
            olaOutL[n] += fftRe[n] * sw
            olaOutR[n] += fftIm[n] * sw
        }

        if (emitToReady) {
            System.arraycopy(olaOutL, 0, stftReadyL, 0, HOP_SIZE)
            System.arraycopy(olaOutR, 0, stftReadyR, 0, HOP_SIZE)
        }

        System.arraycopy(olaOutL, HOP_SIZE, olaOutL, 0, OLA_DELAY)
        System.arraycopy(olaOutR, HOP_SIZE, olaOutR, 0, OLA_DELAY)
        olaOutL.fill(0.0f, OLA_DELAY, FFT_SIZE)
        olaOutR.fill(0.0f, OLA_DELAY, FFT_SIZE)
    }

    private fun unpackStereoBin(k: Int, lRe: Float, lIm: Float, rRe: Float, rIm: Float) {
        val mRe = 0.5f * (lRe + rRe)
        val mIm = 0.5f * (lIm + rIm)
        val sRe = 0.5f * (lRe - rRe)
        val sIm = 0.5f * (lIm - rIm)
        midRe[k] = mRe
        midIm[k] = mIm
        sideRe[k] = sRe
        sideIm[k] = sIm
        rawPm[k] = mRe * mRe + mIm * mIm
        rawPs[k] = sRe * sRe + sIm * sIm
    }

    private fun updateMonoDetector() {
        var bandPm = 0.0f
        var bandPs = 0.0f
        for (k in monoDetectStartBin..monoDetectEndBin) {
            bandPm += rawPm[k]
            bandPs += rawPs[k]
        }

        val meanMidPower = bandPm / (FFT_SIZE.toFloat() * FFT_SIZE.toFloat())
        if (meanMidPower <= MONO_ACTIVE_MID_POWER_MIN) {
            return
        }

        val frameRatio = bandPs / (bandPm + EPS)
        activeAudioSec += hopSec
        smoothedStereoRatio += monoRatioSmoothAlpha * (frameRatio - smoothedStereoRatio)

        if (frameRatio > STEREO_CONFIRM_RATIO) {
            stereoConfirmFrames++
            if (stereoConfirmFrames >= STEREO_CONFIRM_FRAMES) {
                stereoDetected = true
            }
        } else {
            stereoConfirmFrames = 0
        }

        val targetBackoff = if (!stereoDetected &&
            activeAudioSec > MONO_BACKOFF_MIN_ACTIVE_SEC &&
            smoothedStereoRatio < MONO_BACKOFF_RATIO
        ) {
            MONO_BACKOFF_FLOOR
        } else {
            1.0f
        }

        val alpha = if (targetBackoff < monoBackoffFactor) {
            monoBackoffDownAlpha
        } else {
            monoBackoffUpAlpha
        }
        monoBackoffFactor += alpha * (targetBackoff - monoBackoffFactor)
    }

    private fun softLimitToPcm16(x: Float): Short {
        val ax = abs(x)
        val y = if (ax <= LIMITER_KNEE) {
            x
        } else {
            val ex = ax - LIMITER_KNEE
            val limited = LIMITER_KNEE + LIMITER_HEADROOM * (ex / (LIMITER_HEADROOM + ex))
            if (x >= 0.0f) limited else -limited
        }
        return (y * PCM16_MAX_SHORT).roundToInt().coerceIn(-32768, 32767).toShort()
    }

    private fun resetProcessingState() {
        inRingL.fill(0.0f)
        inRingR.fill(0.0f)
        inPendingL.fill(0.0f)
        inPendingR.fill(0.0f)
        olaOutL.fill(0.0f)
        olaOutR.fill(0.0f)
        stftReadyL.fill(0.0f)
        stftReadyR.fill(0.0f)
        smoothPm.fill(0.0f)
        smoothPs.fill(0.0f)
        pendingInCount = 0
        readyReadPos = 0
        warmupHopsRemaining = 0
        crossfadePos = 0
        smoothedCutDepth = 0.0f
    }

    private fun resetMonoDetector() {
        stereoDetected = false
        stereoConfirmFrames = 0
        activeAudioSec = 0.0f
        smoothedStereoRatio = 0.1f
        monoBackoffFactor = 1.0f
    }
}
