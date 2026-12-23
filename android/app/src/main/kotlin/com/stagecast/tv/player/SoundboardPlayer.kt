package com.stagecast.tv.player

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.SystemClock
import android.util.Log
import io.flutter.FlutterInjector
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Random
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.tanh

/**
 * Low-latency SoundPool wrapper for party soundboard SFX (`applause`, `airhorn`,
 * `cheer`, `drumroll`).
 *
 * Uses USAGE_MEDIA + CONTENT_TYPE_SONIFICATION so triggers mix directly into
 * the TV audio output alongside Media3 ExoPlayer without requesting audio focus.
 * Checks bundled `.ogg`, `.wav`, then `.mp3` assets so custom `.ogg` drops
 * override the bundled defaults. If an asset is missing or fails to decode, a
 * compact built-in PCM WAV fallback is synthesized into `cacheDir/sfx/`.
 */
class SoundboardPlayer(
    private val context: Context,
) {
    companion object {
        private const val TAG = "SoundboardPlayer"
        private const val MAX_STREAMS = 4
        private const val PENDING_PLAY_WINDOW_MS = 1_500L
        private const val SYNTH_SAMPLE_RATE = 22_050
        private val SUPPORTED_SFX_IDS = setOf("applause", "airhorn", "cheer", "drumroll")
        private val ASSET_EXTENSIONS = listOf("ogg", "wav", "mp3")
    }

    private val released = AtomicBoolean(false)

    @Volatile
    var volume: Float = 1.0f

    private val soundIds = ConcurrentHashMap<String, Int>()
    private val sampleIdToSfxId = ConcurrentHashMap<Int, String>()
    private val loadedSoundIds = ConcurrentHashMap.newKeySet<Int>()
    private val pendingPlayDeadlineMs = ConcurrentHashMap<String, Long>()
    private val usedFallbackSynth = ConcurrentHashMap.newKeySet<String>()
    private val inFlightLoads = ConcurrentHashMap.newKeySet<String>()

    private val loaderExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "stagecast-sfx-loader").apply { isDaemon = true }
    }

    private val soundPool: SoundPool = SoundPool.Builder()
        .setMaxStreams(MAX_STREAMS)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        .build()
        .apply {
            setOnLoadCompleteListener { _, sampleId, status ->
                if (released.get()) return@setOnLoadCompleteListener
                val sfxId = sampleIdToSfxId[sampleId]
                if (status == 0) {
                    loadedSoundIds.add(sampleId)
                    if (sfxId != null) {
                        maybePlayPending(sfxId, sampleId)
                    }
                } else {
                    Log.w(TAG, "SoundPool failed to decode sfx='$sfxId' sampleId=$sampleId (status=$status)")
                    soundPool.unload(sampleId)
                    sampleIdToSfxId.remove(sampleId)
                    if (sfxId != null) {
                        soundIds.remove(sfxId, sampleId)
                        if (usedFallbackSynth.add(sfxId) && !released.get()) {
                            loaderExecutor.execute { loadSynthesizedFallback(sfxId) }
                        }
                    }
                }
            }
        }

    init {
        preloadAll()
    }

    private fun preloadAll() {
        loaderExecutor.execute {
            for (sfxId in SUPPORTED_SFX_IDS) {
                if (released.get()) break
                loadAsset(sfxId)
            }
        }
    }

    private fun loadAsset(sfxId: String) {
        if (released.get() || soundIds.containsKey(sfxId)) return
        if (!inFlightLoads.add(sfxId)) return
        try {
            for (ext in ASSET_EXTENSIONS) {
                if (released.get()) return
                val logicalPath = "assets/sfx/$sfxId.$ext"
                val primaryKey = try {
                    FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(logicalPath)
                } catch (t: Throwable) {
                    Log.i(TAG, "FlutterLoader unavailable while resolving $logicalPath", t)
                    "flutter_assets/$logicalPath"
                }

                val candidateKeys = linkedSetOf(primaryKey, "flutter_assets/$logicalPath")
                for (assetKey in candidateKeys) {
                    if (released.get()) return
                    if (tryLoadFromAssetKey(sfxId, ext, assetKey)) {
                        return
                    }
                }
            }

            Log.i(TAG, "No bundled SFX asset found for '$sfxId'; using built-in synth fallback")
            if (usedFallbackSynth.add(sfxId)) {
                loadSynthesizedFallback(sfxId)
            }
        } finally {
            inFlightLoads.remove(sfxId)
        }
    }

    private fun tryLoadFromAssetKey(sfxId: String, extension: String, assetKey: String): Boolean {
        // Fast path: uncompressed asset descriptor.
        try {
            context.assets.openFd(assetKey).use { afd ->
                if (released.get()) return true
                val sampleId = soundPool.load(afd, 1)
                if (sampleId > 0) {
                    registerSample(sfxId, sampleId, assetKey)
                    return true
                }
            }
        } catch (_: FileNotFoundException) {
            // Try compressed fallback or next key.
        } catch (_: IOException) {
            // Likely compressed inside APK; fall through to temp cache copy.
        }

        // Fallback: copy compressed asset to cacheDir/sfx/<id>.<ext>.
        return try {
            context.assets.open(assetKey).use { input ->
                val cacheDir = File(context.cacheDir, "sfx")
                if (!cacheDir.exists()) {
                    cacheDir.mkdirs()
                }
                val outFile = File(cacheDir, "$sfxId.$extension")
                outFile.outputStream().use { output ->
                    input.copyTo(output)
                }
                if (released.get()) return true
                val sampleId = soundPool.load(outFile.absolutePath, 1)
                if (sampleId > 0) {
                    registerSample(sfxId, sampleId, assetKey)
                    return true
                }
            }
            false
        } catch (_: FileNotFoundException) {
            false
        } catch (e: IOException) {
            Log.w(TAG, "Failed to read SFX asset '$assetKey'", e)
            false
        }
    }

    private fun registerSample(sfxId: String, sampleId: Int, sourceDescription: String) {
        soundIds[sfxId] = sampleId
        sampleIdToSfxId[sampleId] = sfxId
        Log.i(TAG, "Loaded SFX '$sfxId' from $sourceDescription (sampleId=$sampleId)")
        if (loadedSoundIds.contains(sampleId)) {
            maybePlayPending(sfxId, sampleId)
        }
    }

    private fun maybePlayPending(sfxId: String, sampleId: Int) {
        val deadline = pendingPlayDeadlineMs.remove(sfxId) ?: return
        if (released.get()) return
        val gain = volume.coerceIn(0f, 1f)
        if (gain <= 0.001f) return
        if (SystemClock.elapsedRealtime() <= deadline) {
            soundPool.play(sampleId, gain, gain, 1, 0, 1.0f)
        }
    }

    private fun loadSynthesizedFallback(sfxId: String) {
        if (released.get()) return
        try {
            val samples = when (sfxId) {
                "airhorn" -> synthAirhorn()
                "applause" -> synthApplause()
                "cheer" -> synthCheer()
                "drumroll" -> synthDrumroll()
                else -> return
            }
            val cacheDir = File(context.cacheDir, "sfx")
            if (!cacheDir.exists()) {
                cacheDir.mkdirs()
            }
            val outFile = File(cacheDir, "synth_$sfxId.wav")
            writeMonoPcmWav(outFile, samples, SYNTH_SAMPLE_RATE)
            if (released.get()) return
            val sampleId = soundPool.load(outFile.absolutePath, 1)
            if (sampleId > 0) {
                registerSample(sfxId, sampleId, "built-in synth fallback")
            }
        } catch (t: Throwable) {
            Log.w(TAG, "Failed to synthesize fallback SFX '$sfxId'", t)
        }
    }

    private fun synthAirhorn(): FloatArray {
        val n = (SYNTH_SAMPLE_RATE * 1.1).toInt()
        val out = FloatArray(n)
        val blasts = arrayOf(0.0f to 0.16f, 0.21f to 0.37f, 0.42f to 0.98f)
        val freqs = floatArrayOf(392.0f, 493.88f, 587.33f)
        val phases = FloatArray(freqs.size)
        for (i in 0 until n) {
            val t = i.toFloat() / SYNTH_SAMPLE_RATE
            var env = 0f
            for ((s, e) in blasts) {
                if (t in s..e) {
                    val atk = min(1f, (t - s) / 0.01f)
                    val rel = min(1f, (e - t) / 0.03f)
                    env = atk * rel
                    break
                }
            }
            var sum = 0f
            if (env > 0f) {
                for (k in freqs.indices) {
                    phases[k] = (phases[k] + freqs[k] / SYNTH_SAMPLE_RATE) % 1f
                    sum += (2f * phases[k] - 1f) * 0.33f
                }
            }
            out[i] = tanh((sum * env * 1.8f).toDouble()).toFloat()
        }
        return normalize(out)
    }

    private fun synthApplause(): FloatArray {
        val n = (SYNTH_SAMPLE_RATE * 1.5).toInt()
        val out = FloatArray(n)
        val rng = Random(202L)
        repeat(120) {
            val tStart = rng.nextFloat() * 1.38f
            val start = (tStart * SYNTH_SAMPLE_RATE).toInt()
            val len = min((SYNTH_SAMPLE_RATE * 0.06f).toInt(), n - start)
            val envScale = min(1f, tStart / 0.2f) *
                if (tStart < 1.0f) 1f else (1f - (tStart - 1.0f) / 0.5f).coerceAtLeast(0.1f)
            var lp = 0f
            for (j in 0 until len) {
                val t = j.toFloat() / SYNTH_SAMPLE_RATE
                val noise = rng.nextFloat() * 2f - 1f
                lp += 0.25f * (noise - lp)
                val env = exp((-t / 0.015f).toDouble()).toFloat() * envScale
                out[start + j] += (noise - lp * 0.5f) * env * 0.45f
            }
        }
        return normalize(out)
    }

    private fun synthCheer(): FloatArray {
        val n = (SYNTH_SAMPLE_RATE * 1.4).toInt()
        val out = FloatArray(n)
        val rng = Random(303L)
        var lp = 0f
        var p1 = 0f
        for (i in 0 until n) {
            val u = i.toFloat() / n
            val env = sin((u * PI).toDouble()).toFloat().pow(0.7f)
            val noise = rng.nextFloat() * 2f - 1f
            lp += 0.14f * (noise - lp)
            val f0 = 420f + 360f * sin((u * PI).toDouble()).toFloat()
            p1 = (p1 + f0 / SYNTH_SAMPLE_RATE) % 1f
            val voice = (2f * p1 - 1f) * 0.22f
            out[i] = (lp * 0.9f + voice) * env
        }
        return normalize(out)
    }

    private fun synthDrumroll(): FloatArray {
        val n = (SYNTH_SAMPLE_RATE * 1.5).toInt()
        val out = FloatArray(n)
        val rng = Random(404L)
        var t = 0.02f
        val rollEnd = 1.05f
        while (t < rollEnd) {
            val p = t / rollEnd
            val rate = 14f + 14f * p
            val start = (t * SYNTH_SAMPLE_RATE).toInt()
            val len = min((SYNTH_SAMPLE_RATE * 0.08f).toInt(), n - start)
            val amp = 0.2f + 0.65f * p
            var phase = 0f
            for (j in 0 until len) {
                val dt = j.toFloat() / SYNTH_SAMPLE_RATE
                phase += (2f * PI.toFloat() * 190f) / SYNTH_SAMPLE_RATE
                val body = sin(phase.toDouble()).toFloat() * exp((-dt / 0.025f).toDouble()).toFloat() * 0.5f
                val wire = (rng.nextFloat() * 2f - 1f) * exp((-dt / 0.035f).toDouble()).toFloat() * 0.7f
                out[start + j] += (body + wire) * amp
            }
            t += 1f / rate
        }
        val crashStart = (rollEnd * SYNTH_SAMPLE_RATE).toInt()
        val crashLen = n - crashStart
        var phase = 0f
        for (j in 0 until crashLen) {
            val dt = j.toFloat() / SYNTH_SAMPLE_RATE
            phase += (2f * PI.toFloat() * (60f + 120f * exp((-dt / 0.03f).toDouble()).toFloat())) / SYNTH_SAMPLE_RATE
            val kick = sin(phase.toDouble()).toFloat() * exp((-dt / 0.1f).toDouble()).toFloat()
            val cym = (rng.nextFloat() * 2f - 1f) * exp((-dt / 0.22f).toDouble()).toFloat() * 0.65f
            out[crashStart + j] += kick * 0.85f + cym
        }
        return normalize(out)
    }

    private fun normalize(samples: FloatArray): FloatArray {
        var peak = 0f
        for (s in samples) {
            val a = abs(s)
            if (a > peak) peak = a
        }
        if (peak < 1e-6f) return samples
        val gain = 0.85f / peak
        for (i in samples.indices) {
            samples[i] = (samples[i] * gain).coerceIn(-1f, 1f)
        }
        return samples
    }

    private fun writeMonoPcmWav(file: File, samples: FloatArray, sampleRate: Int) {
        val dataSize = samples.size * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt(36 + dataSize)
            put("WAVE".toByteArray(Charsets.US_ASCII))
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putInt(16) // PCM chunk size
            putShort(1) // PCM format
            putShort(1) // mono
            putInt(sampleRate)
            putInt(sampleRate * 2) // byte rate
            putShort(2) // block align
            putShort(16) // bits per sample
            put("data".toByteArray(Charsets.US_ASCII))
            putInt(dataSize)
        }
        val pcm = ByteBuffer.allocate(dataSize).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) {
            pcm.putShort((s.coerceIn(-1f, 1f) * 32767f).toInt().toShort())
        }
        file.outputStream().use { out ->
            out.write(header.array())
            out.write(pcm.array())
        }
    }

    /**
     * Plays a preloaded sound effect immediately. If the clip is still being
     * loaded or decoded asynchronously, queues a short-lived pending trigger
     * so early clicks play as soon as decode finishes.
     */
    fun play(rawSfxId: String): Boolean {
        if (released.get()) return false
        val sfxId = rawSfxId.trim().lowercase()
        if (!SUPPORTED_SFX_IDS.contains(sfxId)) return false

        val gain = volume.coerceIn(0f, 1f)
        if (gain <= 0.001f) return true

        val sampleId = soundIds[sfxId]
        if (sampleId != null && loadedSoundIds.contains(sampleId)) {
            val streamId = soundPool.play(sampleId, gain, gain, 1, 0, 1.0f)
            return streamId != 0
        }

        pendingPlayDeadlineMs[sfxId] = SystemClock.elapsedRealtime() + PENDING_PLAY_WINDOW_MS
        if (sampleId == null) {
            loaderExecutor.execute { loadAsset(sfxId) }
        }
        return true
    }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        loaderExecutor.shutdownNow()
        soundIds.clear()
        sampleIdToSfxId.clear()
        loadedSoundIds.clear()
        pendingPlayDeadlineMs.clear()
        usedFallbackSynth.clear()
        inFlightLoads.clear()
        soundPool.release()
    }
}
