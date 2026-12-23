package com.stagecast.tv.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpUtil
import okhttp3.Call
import okhttp3.Headers
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.atomic.AtomicLong

/**
 * OkHttp-backed Media3 [DataSource] that fetches YouTube `googlevideo.com` adaptive
 * streams using bounded `&range=<start>-<end>&rn=<n>` chunk requests.
 *
 * Avoids bare unbounded byte-0 GETs (which YouTube throttles heavily after the
 * initial header bytes) so playback starts on the first fast burst instead of
 * stalling in `STATE_BUFFERING` until a seek forces a range request.
 */
@OptIn(UnstableApi::class)
class YouTubeChunkedDataSource(
    private val callFactory: Call.Factory,
    private val requestCounter: AtomicLong = AtomicLong(0L),
    private val initialChunkBytes: Long = DEFAULT_INITIAL_CHUNK_BYTES,
    private val chunkBytes: Long = DEFAULT_CHUNK_BYTES,
) : BaseDataSource(/* isNetwork = */ true) {

    class Factory(
        private val callFactory: Call.Factory,
        private val initialChunkBytes: Long = DEFAULT_INITIAL_CHUNK_BYTES,
        private val chunkBytes: Long = DEFAULT_CHUNK_BYTES,
    ) : DataSource.Factory {
        private val sharedRequestCounter = AtomicLong(0L)

        override fun createDataSource(): DataSource {
            return YouTubeChunkedDataSource(
                callFactory = callFactory,
                requestCounter = sharedRequestCounter,
                initialChunkBytes = initialChunkBytes,
                chunkBytes = chunkBytes,
            )
        }
    }

    companion object {
        const val DEFAULT_INITIAL_CHUNK_BYTES = 512L * 1024L // 512 KB fast initial burst
        const val DEFAULT_CHUNK_BYTES = 2L * 1024L * 1024L // 2 MB steady-state chunks

        const val WEB_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
        const val ANDROID_USER_AGENT =
            "com.google.android.youtube/19.29.37 (Linux; U; Android 14) gzip"

        private val CONTENT_RANGE_TOTAL_REGEX = Regex("""bytes\s+\d+-\d+/(\d+)""", RegexOption.IGNORE_CASE)

        fun isYouTubePlaybackUrl(url: HttpUrl): Boolean {
            val host = url.host.lowercase()
            return host == "googlevideo.com" || host.endsWith(".googlevideo.com")
        }

        fun parseContentLengthParam(url: HttpUrl): Long? {
            return url.queryParameter("clen")?.toLongOrNull()?.takeIf { it > 0L }
        }

        fun parseContentRangeTotal(headerValue: String?): Long? {
            if (headerValue.isNullOrBlank()) return null
            val match = CONTENT_RANGE_TOTAL_REGEX.find(headerValue.trim()) ?: return null
            return match.groupValues[1].toLongOrNull()?.takeIf { it > 0L }
        }

        fun buildChunkedYouTubeUrl(
            baseUrl: HttpUrl,
            start: Long,
            endInclusive: Long,
            rn: Long,
        ): HttpUrl {
            return baseUrl.newBuilder()
                .removeAllQueryParameters("range")
                .removeAllQueryParameters("rn")
                .addQueryParameter("range", "$start-$endInclusive")
                .addQueryParameter("rn", rn.toString())
                .build()
        }

        fun headersForYouTubeUrl(url: HttpUrl): Map<String, String> {
            val client = url.queryParameter("c")?.uppercase().orEmpty()
            return if (client.startsWith("ANDROID")) {
                mapOf(
                    "Accept-Encoding" to "identity",
                    "User-Agent" to ANDROID_USER_AGENT,
                )
            } else {
                mapOf(
                    "Accept-Encoding" to "identity",
                    "User-Agent" to WEB_USER_AGENT,
                    "Origin" to "https://www.youtube.com",
                    "Referer" to "https://www.youtube.com/",
                )
            }
        }

        fun selectChunkSize(
            requestedStart: Long,
            isFirstChunkOfOpen: Boolean,
            initialChunkBytes: Long = DEFAULT_INITIAL_CHUNK_BYTES,
            steadyChunkBytes: Long = DEFAULT_CHUNK_BYTES,
        ): Long {
            return if (isFirstChunkOfOpen && requestedStart == 0L) {
                initialChunkBytes
            } else {
                steadyChunkBytes
            }
        }
    }

    private var currentDataSpec: DataSpec? = null
    private var currentUri: Uri? = null
    private var currentBaseUrl: HttpUrl? = null
    private var activeCall: Call? = null
    private var currentResponse: Response? = null
    private var currentInputStream: InputStream? = null
    private var responseHeaders: Map<String, List<String>> = emptyMap()

    private var isYouTubeChunkedStream: Boolean = false
    private var useHeaderRangeFallback: Boolean = false
    private var isFirstChunk: Boolean = false
    private var knownContentLength: Long? = null
    private var totalBytesRemaining: Long = C.LENGTH_UNSET.toLong()
    private var nextChunkPosition: Long = 0L
    private var currentChunkRequestedBytes: Long = 0L
    private var currentChunkBytesRead: Long = 0L
    private var currentChunkContentLength: Long? = null
    private var reachedEof: Boolean = false
    private var opened: Boolean = false

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)

        val httpUrl = dataSpec.uri.toString().toHttpUrlOrNull()
            ?: throw HttpDataSource.HttpDataSourceException(
                "Invalid URL",
                dataSpec,
                PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )

        currentDataSpec = dataSpec
        currentUri = dataSpec.uri
        currentBaseUrl = httpUrl
        responseHeaders = emptyMap()
        reachedEof = false

        if (isYouTubePlaybackUrl(httpUrl)) {
            isYouTubeChunkedStream = true
            knownContentLength = parseContentLengthParam(httpUrl)
            val clen = knownContentLength
            if (clen != null) {
                if (dataSpec.position > clen) {
                    throw DataSourceException(
                        PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE,
                    )
                }
                if (dataSpec.position == clen) {
                    totalBytesRemaining = 0L
                    reachedEof = true
                    opened = true
                    transferStarted(dataSpec)
                    return 0L
                }
                val remaining = clen - dataSpec.position
                totalBytesRemaining = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
                    minOf(dataSpec.length, remaining)
                } else {
                    remaining
                }
            } else {
                totalBytesRemaining = dataSpec.length
            }

            nextChunkPosition = dataSpec.position
            useHeaderRangeFallback = false
            isFirstChunk = true
            openNextYouTubeChunk(dataSpec, isOpening = true)
            opened = true
            transferStarted(dataSpec)
            return totalBytesRemaining
        }

        // Branch B: Non-YouTube URL passthrough with standard HTTP Range header.
        isYouTubeChunkedStream = false
        val headersBuilder = Headers.Builder()
        headersBuilder.set("Accept-Encoding", "identity")
        for ((key, value) in dataSpec.httpRequestHeaders) {
            headersBuilder.set(key, value)
        }
        val rangeHeader = HttpUtil.buildRangeRequestHeader(dataSpec.position, dataSpec.length)
        if (rangeHeader != null) {
            headersBuilder.set("Range", rangeHeader)
        }

        val request = Request.Builder()
            .url(httpUrl)
            .headers(headersBuilder.build())
            .get()
            .build()

        val response = try {
            callFactory.newCall(request).also { activeCall = it }.execute()
        } catch (e: IOException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }

        if (response.code < 200 || response.code >= 300) {
            val headers = response.headers.toMultimap()
            val code = response.code
            val message = response.message
            response.close()
            activeCall = null
            throw HttpDataSource.InvalidResponseCodeException(
                code,
                message,
                null,
                headers,
                dataSpec,
                Util.EMPTY_BYTE_ARRAY,
            )
        }

        currentResponse = response
        responseHeaders = response.headers.toMultimap()
        currentInputStream = response.body?.byteStream()
        totalBytesRemaining = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            dataSpec.length
        } else {
            response.body?.contentLength()?.takeIf { it >= 0L } ?: C.LENGTH_UNSET.toLong()
        }

        opened = true
        transferStarted(dataSpec)
        return totalBytesRemaining
    }

    private fun openNextYouTubeChunk(dataSpec: DataSpec, isOpening: Boolean): Boolean {
        val baseUrl = currentBaseUrl ?: return false
        var chunkSize = selectChunkSize(
            requestedStart = nextChunkPosition,
            isFirstChunkOfOpen = isFirstChunk,
            initialChunkBytes = initialChunkBytes,
            steadyChunkBytes = chunkBytes,
        )
        if (totalBytesRemaining != C.LENGTH_UNSET.toLong()) {
            chunkSize = minOf(chunkSize, totalBytesRemaining)
        }
        if (chunkSize <= 0L) {
            reachedEof = true
            return false
        }

        val endInclusive = nextChunkPosition + chunkSize - 1L
        val errorType = if (isOpening) {
            HttpDataSource.HttpDataSourceException.TYPE_OPEN
        } else {
            HttpDataSource.HttpDataSourceException.TYPE_READ
        }

        var response = try {
            executeYouTubeChunkRequest(
                baseUrl = baseUrl,
                dataSpec = dataSpec,
                start = nextChunkPosition,
                endInclusive = endInclusive,
                useHeaderRange = useHeaderRangeFallback,
            )
        } catch (e: IOException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(e, dataSpec, errorType)
        }

        // Automatically fall back once to HTTP Range header if `&range=` is rejected.
        if (!useHeaderRangeFallback && (response.code == 400 || response.code == 403)) {
            response.close()
            activeCall = null
            useHeaderRangeFallback = true
            response = try {
                executeYouTubeChunkRequest(
                    baseUrl = baseUrl,
                    dataSpec = dataSpec,
                    start = nextChunkPosition,
                    endInclusive = endInclusive,
                    useHeaderRange = true,
                )
            } catch (e: IOException) {
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    e,
                    dataSpec,
                    errorType,
                )
            }
        }

        if (!isOpening && response.code == 416) {
            response.close()
            activeCall = null
            reachedEof = true
            return false
        }

        if (response.code < 200 || response.code >= 300) {
            val headers = response.headers.toMultimap()
            val code = response.code
            val message = response.message
            response.close()
            activeCall = null
            throw HttpDataSource.InvalidResponseCodeException(
                code,
                message,
                null,
                headers,
                dataSpec,
                Util.EMPTY_BYTE_ARRAY,
            )
        }

        if (knownContentLength == null) {
            val totalFromRange = parseContentRangeTotal(response.header("Content-Range"))
            if (totalFromRange != null) {
                knownContentLength = totalFromRange
                val remainingFromPos = (totalFromRange - nextChunkPosition).coerceAtLeast(0L)
                totalBytesRemaining = if (totalBytesRemaining != C.LENGTH_UNSET.toLong()) {
                    minOf(totalBytesRemaining, remainingFromPos)
                } else {
                    remainingFromPos
                }
            }
        }

        currentResponse = response
        responseHeaders = response.headers.toMultimap()
        currentInputStream = response.body?.byteStream()
        currentChunkRequestedBytes = chunkSize
        currentChunkBytesRead = 0L
        currentChunkContentLength = response.body?.contentLength()?.takeIf { it >= 0L }
        return true
    }

    private fun executeYouTubeChunkRequest(
        baseUrl: HttpUrl,
        dataSpec: DataSpec,
        start: Long,
        endInclusive: Long,
        useHeaderRange: Boolean,
    ): Response {
        val headersBuilder = Headers.Builder()
        for ((key, value) in headersForYouTubeUrl(baseUrl)) {
            headersBuilder.set(key, value)
        }
        for ((key, value) in dataSpec.httpRequestHeaders) {
            if (!key.equals("Range", ignoreCase = true)) {
                headersBuilder.set(key, value)
            }
        }

        val targetUrl: HttpUrl
        if (useHeaderRange) {
            targetUrl = baseUrl
            headersBuilder.set("Range", "bytes=$start-$endInclusive")
        } else {
            targetUrl = buildChunkedYouTubeUrl(
                baseUrl = baseUrl,
                start = start,
                endInclusive = endInclusive,
                rn = requestCounter.getAndIncrement(),
            )
        }

        val request = Request.Builder()
            .url(targetUrl)
            .headers(headersBuilder.build())
            .get()
            .build()

        return callFactory.newCall(request).also { activeCall = it }.execute()
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (reachedEof || totalBytesRemaining == 0L) return C.RESULT_END_OF_INPUT

        val dataSpec = currentDataSpec ?: return C.RESULT_END_OF_INPUT

        while (true) {
            val stream = currentInputStream ?: run {
                reachedEof = true
                return C.RESULT_END_OF_INPUT
            }

            val bytesToRead = if (totalBytesRemaining != C.LENGTH_UNSET.toLong()) {
                minOf(length.toLong(), totalBytesRemaining).toInt()
            } else {
                length
            }

            val bytesRead = try {
                stream.read(buffer, offset, bytesToRead)
            } catch (e: IOException) {
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    e,
                    dataSpec,
                    HttpDataSource.HttpDataSourceException.TYPE_READ,
                )
            }

            if (bytesRead > 0) {
                nextChunkPosition += bytesRead
                currentChunkBytesRead += bytesRead
                if (totalBytesRemaining != C.LENGTH_UNSET.toLong()) {
                    totalBytesRemaining -= bytesRead
                }
                bytesTransferred(bytesRead)
                return bytesRead
            }

            if (bytesRead == -1) {
                if (!isYouTubeChunkedStream) {
                    reachedEof = true
                    return C.RESULT_END_OF_INPUT
                }

                val chunkBytesRead = currentChunkBytesRead
                val chunkRequested = currentChunkRequestedBytes
                closeCurrentConnection()

                if (totalBytesRemaining == 0L) {
                    reachedEof = true
                    return C.RESULT_END_OF_INPUT
                }
                if (chunkBytesRead == 0L ||
                    (totalBytesRemaining == C.LENGTH_UNSET.toLong() && chunkBytesRead < chunkRequested)
                ) {
                    reachedEof = true
                    return C.RESULT_END_OF_INPUT
                }

                isFirstChunk = false
                if (!openNextYouTubeChunk(dataSpec, isOpening = false)) {
                    return C.RESULT_END_OF_INPUT
                }
            }
        }
    }

    override fun getUri(): Uri? = currentUri

    override fun getResponseHeaders(): Map<String, List<String>> = responseHeaders

    override fun close() {
        closeCurrentConnection()
        responseHeaders = emptyMap()
        currentDataSpec = null
        currentUri = null
        currentBaseUrl = null
        isYouTubeChunkedStream = false
        useHeaderRangeFallback = false
        isFirstChunk = false
        knownContentLength = null
        totalBytesRemaining = C.LENGTH_UNSET.toLong()
        nextChunkPosition = 0L
        currentChunkRequestedBytes = 0L
        currentChunkBytesRead = 0L
        currentChunkContentLength = null
        reachedEof = false

        if (opened) {
            opened = false
            transferEnded()
        }
    }

    private fun closeCurrentConnection() {
        activeCall?.cancel()
        activeCall = null
        try {
            currentInputStream?.close()
        } catch (_: IOException) {
            // Ignore stream close errors during teardown.
        }
        currentInputStream = null
        try {
            currentResponse?.close()
        } catch (_: Throwable) {
            // Ignore response close errors during teardown.
        }
        currentResponse = null
    }
}
