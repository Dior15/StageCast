package com.stagecast.tv.extractor

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.InfoItem
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.Page
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.exceptions.AgeRestrictedContentException
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException
import org.schabi.newpipe.extractor.exceptions.GeographicRestrictionException
import org.schabi.newpipe.extractor.exceptions.PaidContentException
import org.schabi.newpipe.extractor.exceptions.ParsingException
import org.schabi.newpipe.extractor.exceptions.PrivateContentException
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import org.schabi.newpipe.extractor.linkhandler.LinkHandlerFactory
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.search.SearchInfo
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeSearchQueryHandlerFactory
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.stream.SubtitlesStream
import org.schabi.newpipe.extractor.stream.VideoStream
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Native YouTube metadata & stream extractor plugin backed by NewPipeExtractor.
 *
 * Exposes `search` and `resolveStreams` over [METHOD_CHANNEL] so Dart keeps
 * dongle-safe stream selection (`<= 1080p`, `<= 30fps`, H.264/VP9 preference,
 * highest-bitrate audio) completely decoupled from extraction.
 */
class NewPipeExtractorPlugin private constructor() : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "NewPipeExtractor"
        const val METHOD_CHANNEL = "com.stagecast.tv/extractor"
        private const val YOUTUBE_WATCH_PREFIX = "https://www.youtube.com/watch?v="
        private val ALLOWED_CAPTION_HOST_SUFFIXES = listOf(
            "youtube.com",
            "googlevideo.com",
            "googleusercontent.com",
            "ytimg.com",
        )

        private val initLock = Any()
        @Volatile
        private var initialized = false

        fun register(flutterEngine: FlutterEngine): NewPipeExtractorPlugin {
            val plugin = NewPipeExtractorPlugin()
            plugin.attachToEngine(flutterEngine)
            return plugin
        }

        private fun ensureInitialized() {
            if (initialized) return
            synchronized(initLock) {
                if (!initialized) {
                    NewPipe.init(OkHttpDownloader.instance, Localization.DEFAULT)
                    initialized = true
                }
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newFixedThreadPool(2) { runnable ->
        Thread(runnable, "stagecast-newpipe").apply { isDaemon = true }
    }

    private var methodChannel: MethodChannel? = null
    @Volatile
    private var disposed = false

    private fun attachToEngine(flutterEngine: FlutterEngine) {
        methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        ).also {
            it.setMethodCallHandler(this)
        }
    }

    fun dispose() {
        disposed = true
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        executor.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "search" -> {
                val query = call.argument<String>("query")?.trim().orEmpty()
                val limit = (call.argument<Number>("limit")?.toInt() ?: 20).coerceIn(1, 50)
                if (query.isEmpty()) {
                    result.success(emptyList<Map<String, Any?>>())
                    return
                }
                executor.execute {
                    try {
                        ensureInitialized()
                        val tracks = searchYouTube(query, limit)
                        postSuccess(result, tracks)
                    } catch (t: Throwable) {
                        Log.w(TAG, "YouTube search failed for query='$query'", t)
                        postError(
                            result,
                            "SEARCH_ERROR",
                            friendlyErrorMessage(t, "YouTube search failed. Please try again."),
                        )
                    }
                }
            }

            "searchPage" -> {
                val query = call.argument<String>("query")?.trim().orEmpty()
                val limit = (call.argument<Number>("limit")?.toInt() ?: 20).coerceIn(1, 50)
                val pageToken = call.argument<String>("pageToken")?.trim()
                if (query.isEmpty()) {
                    result.success(
                        mapOf(
                            "items" to emptyList<Map<String, Any?>>(),
                            "nextPageToken" to null,
                        ),
                    )
                    return
                }
                executor.execute {
                    try {
                        ensureInitialized()
                        val payload = searchYouTubePage(query, limit, pageToken)
                        postSuccess(result, payload)
                    } catch (e: IllegalArgumentException) {
                        Log.w(TAG, "Invalid search page token for query='$query'", e)
                        postError(result, "INVALID_ARGS", "Invalid search page token.")
                    } catch (t: Throwable) {
                        Log.w(TAG, "YouTube paginated search failed for query='$query'", t)
                        postError(
                            result,
                            "SEARCH_ERROR",
                            friendlyErrorMessage(t, "YouTube search failed. Please try again."),
                        )
                    }
                }
            }

            "resolveStreams" -> {
                val videoId = call.argument<String>("videoId")?.trim().orEmpty()
                if (videoId.isEmpty()) {
                    result.error("INVALID_ARGS", "videoId must not be empty", null)
                    return
                }
                executor.execute {
                    try {
                        ensureInitialized()
                        val payload = resolveYouTubeStreams(videoId)
                        postSuccess(result, payload)
                    } catch (t: Throwable) {
                        Log.w(TAG, "Stream extraction failed for videoId='$videoId'", t)
                        postError(
                            result,
                            "EXTRACTION_ERROR",
                            friendlyErrorMessage(t, "Couldn't load this video. Please try another song."),
                        )
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun searchYouTube(query: String, limit: Int): List<Map<String, Any?>> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.VIDEOS),
            "",
        )
        val searchInfo = SearchInfo.getInfo(youtube, handler)
        return mapSearchItems(searchInfo.relatedItems, limit, youtube.streamLHFactory)
    }

    private fun searchYouTubePage(
        query: String,
        limit: Int,
        pageToken: String?,
    ): Map<String, Any?> {
        val youtube = ServiceList.YouTube
        val handler = youtube.searchQHFactory.fromQuery(
            query,
            listOf(YoutubeSearchQueryHandlerFactory.VIDEOS),
            "",
        )
        val items: List<InfoItem>
        val nextPage: Page?
        if (pageToken.isNullOrBlank()) {
            val searchInfo = SearchInfo.getInfo(youtube, handler)
            items = searchInfo.relatedItems
            nextPage = if (searchInfo.hasNextPage()) searchInfo.nextPage else null
        } else {
            val page = deserializePage(pageToken)
            if (!Page.isValid(page)) {
                throw IllegalArgumentException("Invalid search page token.")
            }
            val more = SearchInfo.getMoreItems(youtube, handler, page)
            items = more.items
            nextPage = if (more.hasNextPage()) more.nextPage else null
        }
        return mapOf(
            "items" to mapSearchItems(items, limit, youtube.streamLHFactory),
            "nextPageToken" to serializePage(nextPage),
        )
    }

    private fun mapSearchItems(
        items: List<InfoItem>,
        limit: Int,
        linkFactory: LinkHandlerFactory,
    ): List<Map<String, Any?>> {
        val results = ArrayList<Map<String, Any?>>(limit)
        for (item in items) {
            if (results.size >= limit) break
            if (item !is StreamInfoItem) continue
            if (item.streamType == StreamType.LIVE_STREAM ||
                item.streamType == StreamType.AUDIO_LIVE_STREAM
            ) {
                continue
            }
            val videoId = try {
                linkFactory.getId(item.url)
            } catch (_: Throwable) {
                null
            } ?: continue

            results.add(
                mapOf(
                    "videoId" to videoId,
                    "title" to item.name.orEmpty(),
                    "channelName" to item.uploaderName.orEmpty(),
                    "durationSec" to item.duration.coerceAtLeast(0L).toInt(),
                    "thumbnailUrl" to selectThumbnailUrl(item.thumbnails),
                ),
            )
        }
        return results
    }

    private fun serializePage(page: Page?): String? {
        if (!Page.isValid(page)) return null
        val json = JSONObject()
        if (page!!.url != null) {
            json.put("url", page.url)
        }
        if (page.id != null) {
            json.put("id", page.id)
        }
        val ids = page.ids
        if (ids != null) {
            val idsArray = JSONArray()
            for (entry in ids) {
                idsArray.put(entry)
            }
            json.put("ids", idsArray)
        }
        val cookies = page.cookies
        if (cookies != null) {
            val cookiesObj = JSONObject()
            for ((k, v) in cookies) {
                cookiesObj.put(k, v)
            }
            json.put("cookies", cookiesObj)
        }
        val body = page.body
        if (body != null) {
            json.put("body", Base64.encodeToString(body, Base64.NO_WRAP))
        }
        return json.toString()
    }

    private fun deserializePage(token: String): Page {
        return try {
            val json = JSONObject(token)
            val url = if (json.has("url") && !json.isNull("url")) json.getString("url") else null
            val id = if (json.has("id") && !json.isNull("id")) json.getString("id") else null
            val ids = if (json.has("ids") && !json.isNull("ids")) {
                val arr = json.getJSONArray("ids")
                List(arr.length()) { index -> arr.getString(index) }
            } else {
                null
            }
            val cookies = if (json.has("cookies") && !json.isNull("cookies")) {
                val obj = json.getJSONObject("cookies")
                val map = LinkedHashMap<String, String>(obj.length())
                val keys = obj.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    map[key] = obj.getString(key)
                }
                map
            } else {
                null
            }
            val body = if (json.has("body") && !json.isNull("body")) {
                Base64.decode(json.getString("body"), Base64.NO_WRAP)
            } else {
                null
            }
            Page(url, id, ids, cookies, body)
        } catch (e: JSONException) {
            throw IllegalArgumentException("Malformed search page token.", e)
        } catch (e: IllegalArgumentException) {
            throw IllegalArgumentException("Malformed search page token.", e)
        }
    }

    private fun resolveYouTubeStreams(videoId: String): Map<String, Any?> {
        val watchUrl = "$YOUTUBE_WATCH_PREFIX$videoId"
        val info = StreamInfo.getInfo(ServiceList.YouTube, watchUrl)

        val videoOnly = info.videoOnlyStreams
            .mapNotNull { stream -> mapVideoStream(stream, isMuxed = false) }
        val audioOnly = info.audioStreams
            .mapNotNull { stream -> mapAudioStream(stream) }
        val muxed = info.videoStreams
            .mapNotNull { stream -> mapVideoStream(stream, isMuxed = true) }
        val subtitles = info.subtitles.orEmpty()
            .mapNotNull { stream -> mapSubtitleStream(stream) }

        return mapOf(
            "videoId" to videoId,
            "videoOnly" to videoOnly,
            "audioOnly" to audioOnly,
            "muxed" to muxed,
            "subtitles" to subtitles,
        )
    }

    private fun mapVideoStream(stream: VideoStream, isMuxed: Boolean): Map<String, Any?>? {
        if (!stream.isUrl) return null
        val url = stream.content?.trim().orEmpty()
        if (!isValidHttpUrl(url)) return null

        val width = stream.width.coerceAtLeast(0)
        val height = stream.height.coerceAtLeast(0)
        val fps = if (stream.fps > 0) stream.fps else 30
        val codec = stream.codec?.takeIf { it.isNotBlank() }
            ?: stream.format?.mimeType.orEmpty()

        return mapOf(
            "url" to url,
            "width" to width,
            "height" to height,
            "fps" to fps,
            "codec" to codec,
            "bitrateBps" to stream.bitrate.coerceAtLeast(0),
            "isMuxed" to isMuxed,
        )
    }

    private fun mapAudioStream(stream: AudioStream): Map<String, Any?>? {
        if (!stream.isUrl) return null
        val url = stream.content?.trim().orEmpty()
        if (!isValidHttpUrl(url)) return null

        val bitrateBps = when {
            stream.bitrate > 0 -> stream.bitrate
            stream.averageBitrate > 0 -> stream.averageBitrate * 1000
            else -> 0
        }
        val codec = stream.codec?.takeIf { it.isNotBlank() }
            ?: stream.format?.mimeType.orEmpty()
        val isDefaultTrack =
            stream.audioTrackType == null || stream.audioTrackType == AudioTrackType.ORIGINAL

        return mapOf(
            "url" to url,
            "codec" to codec,
            "bitrateBps" to bitrateBps,
            "isDefaultTrack" to isDefaultTrack,
        )
    }

    private fun mapSubtitleStream(stream: SubtitlesStream): Map<String, Any?>? {
        if (!stream.isUrl) return null
        val url = stream.content?.trim().orEmpty()
        if (!isValidHttpsCaptionUrl(url)) return null

        return mapOf(
            "url" to url,
            "languageTag" to stream.languageTag.orEmpty(),
            "displayLanguageName" to stream.displayLanguageName.orEmpty(),
            "extension" to stream.extension.orEmpty(),
            "isAutoGenerated" to stream.isAutoGenerated,
        )
    }

    private fun isValidHttpsCaptionUrl(rawUrl: String?): Boolean {
        if (rawUrl.isNullOrBlank()) return false
        val uri = Uri.parse(rawUrl)
        if (uri.scheme?.lowercase() != "https") return false
        if (!uri.userInfo.isNullOrEmpty()) return false
        val host = uri.host?.lowercase().orEmpty()
        if (host.isEmpty()) return false
        return ALLOWED_CAPTION_HOST_SUFFIXES.any { suffix ->
            host == suffix || host.endsWith(".$suffix")
        }
    }

    private fun selectThumbnailUrl(images: List<Image>): String {
        val valid = images.filter { isValidHttpUrl(it.url) }
        if (valid.isEmpty()) return ""
        val medium = valid
            .filter { it.width >= 320 }
            .minByOrNull { it.width }
        return (medium ?: valid.maxByOrNull { it.width } ?: valid.first()).url
    }

    private fun isValidHttpUrl(rawUrl: String?): Boolean {
        if (rawUrl.isNullOrBlank()) return false
        val uri = Uri.parse(rawUrl)
        val scheme = uri.scheme?.lowercase()
        return (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
    }

    private fun friendlyErrorMessage(throwable: Throwable, fallback: String): String {
        return when (throwable) {
            is ReCaptchaException ->
                "YouTube temporarily limited requests. Try again in a moment."
            is AgeRestrictedContentException ->
                "This video is age-restricted and can't be played."
            is GeographicRestrictionException ->
                "This video isn't available in your region."
            is PrivateContentException ->
                "This video is private."
            is PaidContentException ->
                "This video requires purchase or membership."
            is ContentNotAvailableException ->
                "This video isn't available on YouTube."
            is UnknownHostException ->
                "No internet connection. Check your TV's Wi-Fi."
            is SocketTimeoutException ->
                "Connection timed out. Please try again."
            is IOException ->
                "Network error while contacting YouTube. Please try again."
            is ParsingException ->
                "Couldn't read YouTube data right now. Please try again."
            else -> fallback
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        if (disposed) return
        mainHandler.post {
            if (!disposed) {
                result.success(value)
            }
        }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        if (disposed) return
        mainHandler.post {
            if (!disposed) {
                result.error(code, message, null)
            }
        }
    }
}
