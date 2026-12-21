package com.stagecast.tv.player

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.util.Log
import io.flutter.FlutterInjector
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Low-latency SoundPool wrapper for party soundboard SFX (`applause`, `airhorn`,
 * `cheer`, `drumroll`).
 *
 * Uses USAGE_MEDIA + CONTENT_TYPE_SONIFICATION so triggers mix directly into
 * the TV audio output alongside Media3 ExoPlayer without requesting audio focus.
 * Missing `.ogg` assets are skipped gracefully so builds and runtime never fail.
 */
class SoundboardPlayer(
    private val context: Context,
) {
    companion object {
        private const val TAG = "SoundboardPlayer"
        private const val MAX_STREAMS = 4
        private val SUPPORTED_SFX_IDS = setOf("applause", "airhorn", "cheer", "drumroll")
    }

    private val released = AtomicBoolean(false)
    private val soundIds = ConcurrentHashMap<String, Int>()
    private val loadedSoundIds = ConcurrentHashMap.newKeySet<Int>()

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
                if (status == 0) {
                    loadedSoundIds.add(sampleId)
                } else {
                    Log.w(TAG, "SoundPool failed to decode sampleId=$sampleId (status=$status)")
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
        val logicalPath = "assets/sfx/$sfxId.ogg"
        val primaryKey = try {
            FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(logicalPath)
        } catch (t: Throwable) {
            Log.i(TAG, "FlutterLoader unavailable while resolving $logicalPath", t)
            "flutter_assets/$logicalPath"
        }

        val candidateKeys = linkedSetOf(primaryKey, "flutter_assets/$logicalPath")
        for (assetKey in candidateKeys) {
            if (released.get()) return
            if (tryLoadFromAssetKey(sfxId, assetKey)) {
                return
            }
        }
        Log.i(TAG, "SFX asset not bundled yet (skipping): $logicalPath")
    }

    private fun tryLoadFromAssetKey(sfxId: String, assetKey: String): Boolean {
        // Fast path: uncompressed asset descriptor.
        try {
            context.assets.openFd(assetKey).use { afd ->
                if (released.get()) return true
                val sampleId = soundPool.load(afd, 1)
                if (sampleId > 0) {
                    soundIds[sfxId] = sampleId
                    return true
                }
            }
        } catch (_: FileNotFoundException) {
            // Try compressed fallback or next key.
        } catch (_: IOException) {
            // Likely compressed inside APK; fall through to temp cache copy.
        }

        // Fallback: copy compressed asset to cacheDir/sfx/<id>.ogg.
        return try {
            context.assets.open(assetKey).use { input ->
                val cacheDir = File(context.cacheDir, "sfx")
                if (!cacheDir.exists()) {
                    cacheDir.mkdirs()
                }
                val outFile = File(cacheDir, "$sfxId.ogg")
                outFile.outputStream().use { output ->
                    input.copyTo(output)
                }
                if (released.get()) return true
                val sampleId = soundPool.load(outFile.absolutePath, 1)
                if (sampleId > 0) {
                    soundIds[sfxId] = sampleId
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

    /**
     * Plays a preloaded sound effect immediately. Returns `true` if a stream started,
     * or `false` if the ID is unknown, missing, or not yet decoded.
     */
    fun play(rawSfxId: String): Boolean {
        if (released.get()) return false
        val sfxId = rawSfxId.trim().lowercase()
        if (!SUPPORTED_SFX_IDS.contains(sfxId)) return false

        val sampleId = soundIds[sfxId] ?: return false
        if (!loadedSoundIds.contains(sampleId)) return false

        val streamId = soundPool.play(sampleId, 1.0f, 1.0f, 1, 0, 1.0f)
        return streamId != 0
    }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        loaderExecutor.shutdownNow()
        soundIds.clear()
        loadedSoundIds.clear()
        soundPool.release()
    }
}
