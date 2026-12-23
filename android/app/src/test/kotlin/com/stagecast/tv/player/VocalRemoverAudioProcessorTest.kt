package com.stagecast.tv.player

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

class VocalRemoverAudioProcessorTest {

    companion object {
        private const val SAMPLE_RATE = 48_000
        private val STEREO_PCM16_48K = AudioProcessor.AudioFormat(
            SAMPLE_RATE,
            2,
            C.ENCODING_PCM_16BIT,
        )
    }

    private data class StereoSignal(val left: FloatArray, val right: FloatArray) {
        val frames: Int get() = left.size
    }

    private fun toPcm16Buffer(signal: StereoSignal): ByteBuffer {
        val buf = ByteBuffer.allocateDirect(signal.frames * 4).order(ByteOrder.nativeOrder())
        for (i in 0 until signal.frames) {
            val l = (signal.left[i] * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
            val r = (signal.right[i] * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
            buf.putShort(l)
            buf.putShort(r)
        }
        buf.flip()
        return buf
    }

    private fun readStereo(buffer: ByteBuffer): StereoSignal {
        val frames = buffer.remaining() / 4
        val left = FloatArray(frames)
        val right = FloatArray(frames)
        for (i in 0 until frames) {
            left[i] = buffer.short.toFloat() / 32768f
            right[i] = buffer.short.toFloat() / 32768f
        }
        return StereoSignal(left, right)
    }

    private fun appendOutput(
        processor: VocalRemoverAudioProcessor,
        outL: MutableList<Float>,
        outR: MutableList<Float>,
    ) {
        val out = processor.output
        while (out.remaining() >= 4) {
            outL.add(out.short.toFloat() / 32768f)
            outR.add(out.short.toFloat() / 32768f)
        }
    }

    private fun runProcessor(
        processor: VocalRemoverAudioProcessor,
        input: StereoSignal,
        chunkFrames: Int = 512,
        queueEndOfStream: Boolean = false,
    ): StereoSignal {
        val outL = ArrayList<Float>(input.frames + VocalRemoverAudioProcessor.FFT_SIZE)
        val outR = ArrayList<Float>(input.frames + VocalRemoverAudioProcessor.FFT_SIZE)
        var offset = 0
        while (offset < input.frames) {
            val end = (offset + chunkFrames).coerceAtMost(input.frames)
            val slice = StereoSignal(
                input.left.copyOfRange(offset, end),
                input.right.copyOfRange(offset, end),
            )
            processor.queueInput(toPcm16Buffer(slice))
            appendOutput(processor, outL, outR)
            offset = end
        }
        if (queueEndOfStream) {
            processor.queueEndOfStream()
            appendOutput(processor, outL, outR)
        }
        return StereoSignal(outL.toFloatArray(), outR.toFloatArray())
    }

    private fun rms(samples: FloatArray, start: Int = 0, end: Int = samples.size): Double {
        var sumSq = 0.0
        val count = (end - start).coerceAtLeast(1)
        for (i in start until end) {
            val s = samples[i].toDouble()
            sumSq += s * s
        }
        return sqrt(sumSq / count)
    }

    private fun stereoRms(signal: StereoSignal, start: Int, end: Int): Double {
        var sumSq = 0.0
        val count = ((end - start) * 2).coerceAtLeast(1)
        for (i in start until end) {
            val l = signal.left[i].toDouble()
            val r = signal.right[i].toDouble()
            sumSq += l * l + r * r
        }
        return sqrt(sumSq / count)
    }

    private fun monoSumRms(signal: StereoSignal, start: Int, end: Int): Double {
        var sumSq = 0.0
        val count = (end - start).coerceAtLeast(1)
        for (i in start until end) {
            val m = 0.5 * (signal.left[i].toDouble() + signal.right[i].toDouble())
            sumSq += m * m
        }
        return sqrt(sumSq / count)
    }

    private fun dbDiff(outRms: Double, inRms: Double): Double {
        val ratio = (outRms / inRms.coerceAtLeast(1e-12)).coerceAtLeast(1e-12)
        return 20.0 * log10(ratio)
    }

    private fun goertzelPower(samples: FloatArray, start: Int, end: Int, freqHz: Double): Double {
        val n = end - start
        val omega = 2.0 * PI * freqHz / SAMPLE_RATE
        val coeff = 2.0 * cos(omega)
        var s0: Double
        var s1 = 0.0
        var s2 = 0.0
        for (i in start until end) {
            s0 = samples[i].toDouble() + coeff * s1 - s2
            s2 = s1
            s1 = s0
        }
        val power = s1 * s1 + s2 * s2 - coeff * s1 * s2
        return sqrt((power.coerceAtLeast(0.0) * 2.0) / (n.toDouble() * n.toDouble()))
    }

    private fun sine(freqHz: Double, amp: Float, frames: Int, phase: Double = 0.0): FloatArray {
        return FloatArray(frames) { n ->
            (amp * sin(2.0 * PI * freqHz * n / SAMPLE_RATE + phase)).toFloat()
        }
    }

    @Test
    fun radix2Fft_roundTripAccuracy() {
        val n = VocalRemoverAudioProcessor.FFT_SIZE
        val fft = Radix2Fft(n)
        val rng = Random(42)
        val origRe = FloatArray(n) { rng.nextFloat() * 2f - 1f }
        val origIm = FloatArray(n) { rng.nextFloat() * 2f - 1f }
        val re = origRe.copyOf()
        val im = origIm.copyOf()

        fft.forward(re, im)
        fft.inverse(re, im)

        var sumSqErr = 0.0
        for (i in 0 until n) {
            val dr = (re[i] - origRe[i]).toDouble()
            val di = (im[i] - origIm[i]).toDouble()
            sumSqErr += dr * dr + di * di
        }
        val rmsErr = sqrt(sumSqErr / (2.0 * n))
        assertTrue("Expected FFT round-trip RMS error < 1e-5, got $rmsErr", rmsErr < 1e-5)
    }

    @Test
    fun unityReconstruction_passesSignalThroughCleanly() {
        val frames = SAMPLE_RATE // 1.0 s
        val left = sine(440.0, 0.45f, frames)
        val right = sine(660.0, 0.35f, frames, phase = 0.7)
        val input = StereoSignal(left, right)

        val processor = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.99f
            flush()
        }

        val output = runProcessor(processor, input, chunkFrames = 370)
        assertEquals(frames, output.frames)

        val start = 8192
        val end = frames - 1024
        val inLevel = stereoRms(input, start, end)
        val outLevel = stereoRms(output, start, end)
        val diffDb = abs(dbDiff(outLevel, inLevel))
        assertTrue("Expected < 0.2 dB reconstruction error, got $diffDb dB", diffDb < 0.2)
    }

    @Test
    fun centeredVocalBand_attenuatedStronglyAndTracksVocalVolume() {
        val frames = SAMPLE_RATE // 1.0 s
        val v1 = sine(300.0, 0.15f, frames)
        val v2 = sine(1000.0, 0.15f, frames)
        val v3 = sine(3000.0, 0.15f, frames)
        val instL = sine(520.0, 0.15f, frames)
        val instR = sine(780.0, 0.15f, frames)
        val input = StereoSignal(
            FloatArray(frames) { i -> v1[i] + v2[i] + v3[i] + instL[i] },
            FloatArray(frames) { i -> v1[i] + v2[i] + v3[i] + instR[i] },
        )

        // Disabled -> bit-identical passthrough
        val bypassProc = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = false
            vocalVolume = 0.0f
            flush()
        }
        val inBuf = toPcm16Buffer(input)
        val inCopy = inBuf.duplicate()
        bypassProc.queueInput(inBuf)
        val bypassOut = bypassProc.output
        assertEquals(inCopy.remaining(), bypassOut.remaining())
        while (inCopy.hasRemaining()) {
            assertEquals(inCopy.get(), bypassOut.get())
        }

        // Full cut (vocalVolume = 0.0)
        val fullCutProc = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val fullOut = runProcessor(fullCutProc, input, chunkFrames = 512)
        val start = 24_000
        val end = frames - 1024
        for (freq in listOf(300.0, 1000.0, 3000.0)) {
            val inMag = goertzelPower(input.left, start, end, freq)
            val outMag = goertzelPower(fullOut.left, start, end, freq)
            val attenDb = dbDiff(outMag, inMag)
            assertTrue("Expected vocal $freq Hz cut < -25 dB, got $attenDb dB", attenDb < -25.0)
        }

        // Partial cut (vocalVolume = 0.5 -> ~ -6 dB)
        val halfProc = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.5f
            flush()
        }
        val halfOut = runProcessor(halfProc, input, chunkFrames = 512)
        for (freq in listOf(300.0, 1000.0, 3000.0)) {
            val inMag = goertzelPower(input.left, start, end, freq)
            val outMag = goertzelPower(halfOut.left, start, end, freq)
            val attenDb = dbDiff(outMag, inMag)
            assertTrue("Expected partial vocal $freq Hz in [-8, -4] dB, got $attenDb dB", attenDb in -8.0..-4.0)
        }
    }

    @Test
    fun bassPreservation_keepsLowEndIntact() {
        val frames = SAMPLE_RATE
        val bass60 = sine(60.0, 0.30f, frames)
        val bass100 = sine(100.0, 0.30f, frames)
        val mixed = FloatArray(frames) { i -> bass60[i] + bass100[i] }
        val input = StereoSignal(mixed, mixed.copyOf())

        val processor = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val output = runProcessor(processor, input, chunkFrames = 256)
        val start = 24_000
        val end = frames - 1024
        for (freq in listOf(60.0, 100.0)) {
            val inMag = goertzelPower(input.left, start, end, freq)
            val outMag = goertzelPower(output.left, start, end, freq)
            val diffDb = dbDiff(outMag, inMag)
            assertTrue("Expected bass $freq Hz > -0.5 dB, got $diffDb dB", diffDb > -0.5)
        }
    }

    @Test
    fun trebleAirPreservation_keepsHighEndBrightness() {
        val frames = SAMPLE_RATE
        val air = sine(12_000.0, 0.35f, frames)
        val input = StereoSignal(air, air.copyOf())

        val processor = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val output = runProcessor(processor, input, chunkFrames = 256)
        val start = 24_000
        val end = frames - 1024
        val inMag = goertzelPower(input.left, start, end, 12_000.0)
        val outMag = goertzelPower(output.left, start, end, 12_000.0)
        val diffDb = dbDiff(outMag, inMag)
        assertTrue("Expected 12 kHz air > -3.0 dB, got $diffDb dB", diffDb > -3.0)
    }

    @Test
    fun boseS1ProMonoSum_preservesHardPannedAndWideStereoInstruments() {
        val frames = SAMPLE_RATE
        val start = 24_000
        val end = frames - 1024

        // 1. Hard-panned guitar (L = 0.5, R = 0)
        val guitarL = sine(1000.0, 0.5f, frames)
        val hardPanned = StereoSignal(guitarL, FloatArray(frames))
        val proc1 = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val out1 = runProcessor(proc1, hardPanned, chunkFrames = 512)
        val stereoLoss1 = dbDiff(stereoRms(out1, start, end), stereoRms(hardPanned, start, end))
        val monoLoss1 = dbDiff(monoSumRms(out1, start, end), monoSumRms(hardPanned, start, end))
        assertTrue("Expected hard-panned stereo loss > -1.0 dB, got $stereoLoss1 dB", stereoLoss1 > -1.0)
        assertTrue("Expected hard-panned mono-sum loss > -1.0 dB, got $monoLoss1 dB", monoLoss1 > -1.0)

        // 2. Wide decorrelated stereo signal (90 deg quadrature at distinct freqs)
        val wideL = FloatArray(frames) { i ->
            (0.25f * sin(2.0 * PI * 800.0 * i / SAMPLE_RATE) +
                0.25f * sin(2.0 * PI * 1600.0 * i / SAMPLE_RATE)).toFloat()
        }
        val wideR = FloatArray(frames) { i ->
            (0.25f * cos(2.0 * PI * 800.0 * i / SAMPLE_RATE) -
                0.25f * cos(2.0 * PI * 1600.0 * i / SAMPLE_RATE)).toFloat()
        }
        val wideStereo = StereoSignal(wideL, wideR)
        val proc2 = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val out2 = runProcessor(proc2, wideStereo, chunkFrames = 512)
        val stereoLoss2 = dbDiff(stereoRms(out2, start, end), stereoRms(wideStereo, start, end))
        val monoLoss2 = dbDiff(monoSumRms(out2, start, end), monoSumRms(wideStereo, start, end))
        assertTrue("Expected wide stereo loss > -1.0 dB, got $stereoLoss2 dB", stereoLoss2 > -1.0)
        assertTrue("Expected wide mono-sum loss > -1.0 dB, got $monoLoss2 dB", monoLoss2 > -1.0)
    }

    @Test
    fun slightlyOffCenterVocal_suppressedByHighCoherenceTrim() {
        val frames = SAMPLE_RATE
        val base = sine(1000.0, 0.40f, frames)
        val input = StereoSignal(
            FloatArray(frames) { i -> base[i] * 1.10f },
            FloatArray(frames) { i -> base[i] * 0.90f },
        )

        val processor = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val output = runProcessor(processor, input, chunkFrames = 512)
        val start = 24_000
        val end = frames - 1024
        val diffDb = dbDiff(stereoRms(output, start, end), stereoRms(input, start, end))
        assertTrue("Expected off-center vocal cut < -20 dB, got $diffDb dB", diffDb < -20.0)
    }

    @Test
    fun dualMonoProtection_backsOffOnMonoTrackButNotStereoTrack() {
        // Part 1: Pure dual-mono track for 3.5 s -> should back off cut depth.
        val monoFrames = (SAMPLE_RATE * 3.5).toInt()
        val mono = FloatArray(monoFrames) { i ->
            (0.18f * sin(2.0 * PI * 440.0 * i / SAMPLE_RATE) +
                0.18f * sin(2.0 * PI * 1000.0 * i / SAMPLE_RATE) +
                0.18f * sin(2.0 * PI * 2500.0 * i / SAMPLE_RATE)).toFloat()
        }
        val monoInput = StereoSignal(mono, mono.copyOf())

        val monoProc = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val monoOut = runProcessor(monoProc, monoInput, chunkFrames = 1024)
        val lateStart = (SAMPLE_RATE * 3.0).toInt()
        val lateEnd = monoFrames - 1024
        val monoDiffDb = dbDiff(stereoRms(monoOut, lateStart, lateEnd), stereoRms(monoInput, lateStart, lateEnd))
        assertTrue("Expected dual-mono backoff > -14 dB, got $monoDiffDb dB", monoDiffDb > -14.0)

        // Part 2: Stereo intro (0.5 s) followed by dry centered vocal (3.0 s) -> stays latched and cuts.
        val introFrames = SAMPLE_RATE / 2
        val bodyFrames = SAMPLE_RATE * 3
        val totalFrames = introFrames + bodyFrames
        val stL = FloatArray(totalFrames)
        val stR = FloatArray(totalFrames)
        for (i in 0 until introFrames) {
            stL[i] = (0.4f * sin(2.0 * PI * 700.0 * i / SAMPLE_RATE)).toFloat()
            stR[i] = (0.4f * sin(2.0 * PI * 1100.0 * i / SAMPLE_RATE)).toFloat()
        }
        for (i in introFrames until totalFrames) {
            val v = (0.4f * sin(2.0 * PI * 1000.0 * i / SAMPLE_RATE)).toFloat()
            stL[i] = v
            stR[i] = v
        }
        val stereoInput = StereoSignal(stL, stR)

        val stereoProc = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = true
            vocalVolume = 0.0f
            flush()
        }
        val stereoOut = runProcessor(stereoProc, stereoInput, chunkFrames = 1024)
        val cutStart = totalFrames - SAMPLE_RATE
        val cutEnd = totalFrames - 1024
        val stereoVocalDiffDb = dbDiff(
            stereoRms(stereoOut, cutStart, cutEnd),
            stereoRms(stereoInput, cutStart, cutEnd),
        )
        assertTrue(
            "Expected stereo-latched track vocal cut < -20 dB, got $stereoVocalDiffDb dB",
            stereoVocalDiffDb < -20.0,
        )
    }

    @Test
    fun toggleTransitions_clickFreeAndCleanLifecycle() {
        // Non-stereo & float PCM bypass safely
        val monoProc = VocalRemoverAudioProcessor()
        val monoFmt = monoProc.configure(AudioProcessor.AudioFormat(SAMPLE_RATE, 1, C.ENCODING_PCM_16BIT))
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, monoFmt)
        assertFalse(monoProc.isActive)

        val floatProc = VocalRemoverAudioProcessor()
        val floatFmt = floatProc.configure(AudioProcessor.AudioFormat(SAMPLE_RATE, 2, C.ENCODING_PCM_FLOAT))
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, floatFmt)
        assertFalse(floatProc.isActive)

        // Toggle OFF -> ON -> OFF mid-stream and verify no spikes/NaNs and clean return to passthrough
        val processor = VocalRemoverAudioProcessor().apply {
            configure(STEREO_PCM16_48K)
            vocalCutEnabled = false
            vocalVolume = 0.0f
            flush()
        }

        val chunkFrames = 512
        val totalChunks = 40
        val outL = ArrayList<Float>()
        val outR = ArrayList<Float>()
        val allInL = ArrayList<Float>()
        var sampleIdx = 0

        for (c in 0 until totalChunks) {
            if (c == 5) processor.vocalCutEnabled = true
            if (c == 20) processor.vocalCutEnabled = false

            val cL = FloatArray(chunkFrames)
            val cR = FloatArray(chunkFrames)
            for (i in 0 until chunkFrames) {
                val s = (0.35 * sin(2.0 * PI * 880.0 * sampleIdx / SAMPLE_RATE)).toFloat()
                cL[i] = s
                cR[i] = s
                allInL.add(s)
                sampleIdx++
            }
            processor.queueInput(toPcm16Buffer(StereoSignal(cL, cR)))
            appendOutput(processor, outL, outR)
        }

        // Verify no NaN/infinite or huge sample-to-sample clicks
        var maxDelta = 0f
        for (i in 1 until outL.size) {
            assertTrue("Output must be finite", outL[i].isFinite() && outR[i].isFinite())
            val d = abs(outL[i] - outL[i - 1])
            if (d > maxDelta) maxDelta = d
        }
        // For a 0.35 amp 880 Hz sine at 48 kHz, max normal delta is ~0.04; allow generous margin for toggle
        assertTrue("Expected click-free transition (maxDelta < 0.25), got $maxDelta", maxDelta < 0.25f)

        // Tail chunks after OFF fade completes should match input exactly (passthrough)
        val tailStart = outL.size - 1024
        var maxTailErr = 0f
        for (i in tailStart until outL.size) {
            val err = abs(outL[i] - allInL[i])
            if (err > maxTailErr) maxTailErr = err
        }
        assertTrue("Expected return to bit-identical passthrough after OFF fade, maxTailErr=$maxTailErr", maxTailErr < 1e-4f)

        // Enable, push audio, then queueEndOfStream() drains tail cleanly
        processor.vocalCutEnabled = true
        val activeSignal = StereoSignal(sine(1000.0, 0.3f, 4096), sine(1000.0, 0.3f, 4096))
        val drained = runProcessor(processor, activeSignal, chunkFrames = 512, queueEndOfStream = true)
        assertEquals(4096 + VocalRemoverAudioProcessor.FFT_SIZE, drained.frames)

        // Flush clears stale energy completely
        processor.vocalCutEnabled = true
        processor.flush()
        val silent = StereoSignal(FloatArray(4096), FloatArray(4096))
        val silentOut = runProcessor(processor, silent, chunkFrames = 512)
        val silentRms = stereoRms(silentOut, 0, silentOut.frames)
        assertTrue("Expected zero stale energy after flush, got $silentRms", silentRms < 1e-5)
    }

    @Test
    fun vocalBandGamma_controlsAggressivenessInCollisionMix() {
        val frames = SAMPLE_RATE
        val vocal = sine(1000.0, 0.35f, frames)
        val sideCollision = sine(1000.0, 0.25f, frames)
        val input = StereoSignal(
            FloatArray(frames) { i -> vocal[i] + sideCollision[i] },
            FloatArray(frames) { i -> vocal[i] - sideCollision[i] },
        )

        val start = 24_000
        val end = frames - 1024
        val inMidRms = monoSumRms(input, start, end)

        fun runWithGamma(gamma: Float): Double {
            val proc = VocalRemoverAudioProcessor().apply {
                configure(STEREO_PCM16_48K)
                vocalCutEnabled = true
                vocalVolume = 0.0f
                vocalBandGamma = gamma
                flush()
            }
            val out = runProcessor(proc, input, chunkFrames = 512)
            return dbDiff(monoSumRms(out, start, end), inMidRms)
        }

        val aggressiveDb = runWithGamma(VocalRemoverAudioProcessor.MIN_VOCAL_BAND_GAMMA)
        val gentleDb = runWithGamma(VocalRemoverAudioProcessor.MAX_VOCAL_BAND_GAMMA)
        assertTrue(
            "Expected gamma=1.0 ($aggressiveDb dB) to cut colliding center > 3 dB harder than gamma=1.8 ($gentleDb dB)",
            aggressiveDb < gentleDb - 3.0,
        )

        // Out-of-range values clamp safely to [MIN, MAX]
        val belowMinDb = runWithGamma(0.1f)
        val aboveMaxDb = runWithGamma(5.0f)
        assertTrue(
            "Expected below-min gamma ($belowMinDb dB) to clamp to min ($aggressiveDb dB)",
            abs(belowMinDb - aggressiveDb) < 0.05,
        )
        assertTrue(
            "Expected above-max gamma ($aboveMaxDb dB) to clamp to max ($gentleDb dB)",
            abs(aboveMaxDb - gentleDb) < 0.05,
        )
    }

    @Test
    fun vocalBassKeepHz_adjustsBassPreservationCutoff() {
        val frames = SAMPLE_RATE
        // 150 Hz centered tone sits between 100 Hz (cut/transition) and 180 Hz (kept intact).
        val bassTone = sine(150.0, 0.4f, frames)
        val input = StereoSignal(bassTone, bassTone)
        val start = 24_000
        val end = frames - 1024
        val inMidRms = monoSumRms(input, start, end)

        fun runWithBassKeep(hz: Int): Double {
            val proc = VocalRemoverAudioProcessor().apply {
                configure(STEREO_PCM16_48K)
                vocalCutEnabled = true
                vocalVolume = 0.0f
                vocalBassKeepHz = hz
                flush()
            }
            val out = runProcessor(proc, input, chunkFrames = 512)
            return dbDiff(monoSumRms(out, start, end), inMidRms)
        }

        val keep100Db = runWithBassKeep(100)
        val keep180Db = runWithBassKeep(180)
        assertTrue(
            "Expected bassKeep=180 Hz ($keep180Db dB) to preserve 150 Hz significantly more than bassKeep=100 Hz ($keep100Db dB)",
            keep180Db > keep100Db + 3.0,
        )
    }
}
