package com.stagecast.tv.player

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.DataSpec
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Timeout
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicLong

class YouTubeChunkedDataSourceTest {

    private fun mockUri(rawUrl: String): Uri {
        val uri = mock(Uri::class.java)
        `when`(uri.toString()).thenReturn(rawUrl)
        return uri
    }

    private fun readAll(dataSource: YouTubeChunkedDataSource): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        while (true) {
            val read = dataSource.read(buf, 0, buf.size)
            if (read == C.RESULT_END_OF_INPUT) break
            out.write(buf, 0, read)
        }
        return out.toByteArray()
    }

    private class FakeCallFactory(
        private val handler: (Request) -> Response,
    ) : Call.Factory {
        val requests = mutableListOf<Request>()

        override fun newCall(request: Request): Call {
            requests.add(request)
            return object : Call {
                private var executed = false
                private var canceled = false

                override fun request(): Request = request

                override fun execute(): Response {
                    executed = true
                    return handler(request)
                }

                override fun enqueue(responseCallback: Callback) {
                    throw UnsupportedOperationException("Async enqueue not used")
                }

                override fun cancel() {
                    canceled = true
                }

                override fun isExecuted(): Boolean = executed

                override fun isCanceled(): Boolean = canceled

                override fun timeout(): Timeout = Timeout.NONE

                override fun clone(): Call = newCall(request)
            }
        }
    }

    private fun buildBytesResponse(
        request: Request,
        code: Int,
        payload: ByteArray,
        extraHeaders: Map<String, String> = emptyMap(),
    ): Response {
        val builder = Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_2)
            .code(code)
            .message(if (code in 200..299) "OK" else "ERR")
            .body(payload.toResponseBody("application/octet-stream".toMediaType()))
        for ((k, v) in extraHeaders) {
            builder.header(k, v)
        }
        return builder.build()
    }

    @Test
    fun isYouTubePlaybackUrl_matchesGoogleVideoHostsOnly() {
        assertTrue(YouTubeChunkedDataSource.isYouTubePlaybackUrl("https://rr1---sn-abc.googlevideo.com/videoplayback".toHttpUrl()))
        assertTrue(YouTubeChunkedDataSource.isYouTubePlaybackUrl("https://googlevideo.com/videoplayback".toHttpUrl()))
        assertFalse(YouTubeChunkedDataSource.isYouTubePlaybackUrl("https://notgooglevideo.com/videoplayback".toHttpUrl()))
        assertFalse(YouTubeChunkedDataSource.isYouTubePlaybackUrl("https://example.com/video.mp4".toHttpUrl()))
    }

    @Test
    fun parseContentLengthParam_parsesPositiveIntegersOnly() {
        assertEquals(
            123456L,
            YouTubeChunkedDataSource.parseContentLengthParam("https://rr1.googlevideo.com/videoplayback?clen=123456".toHttpUrl()),
        )
        assertNull(
            YouTubeChunkedDataSource.parseContentLengthParam("https://rr1.googlevideo.com/videoplayback".toHttpUrl()),
        )
        assertNull(
            YouTubeChunkedDataSource.parseContentLengthParam("https://rr1.googlevideo.com/videoplayback?clen=0".toHttpUrl()),
        )
        assertNull(
            YouTubeChunkedDataSource.parseContentLengthParam("https://rr1.googlevideo.com/videoplayback?clen=abc".toHttpUrl()),
        )
    }

    @Test
    fun buildChunkedYouTubeUrl_replacesRangeAndRnAndPreservesOtherParams() {
        val base = "https://rr1---sn-abc.googlevideo.com/videoplayback?expire=999999&sig=abc&n=xyz&clen=5000000&range=0-10&rn=99".toHttpUrl()
        val updated = YouTubeChunkedDataSource.buildChunkedYouTubeUrl(
            baseUrl = base,
            start = 524288L,
            endInclusive = 2621439L,
            rn = 2L,
        )

        assertEquals("524288-2621439", updated.queryParameter("range"))
        assertEquals("2", updated.queryParameter("rn"))
        assertEquals(1, updated.queryParameterValues("range").size)
        assertEquals(1, updated.queryParameterValues("rn").size)
        assertEquals("999999", updated.queryParameter("expire"))
        assertEquals("abc", updated.queryParameter("sig"))
        assertEquals("xyz", updated.queryParameter("n"))
        assertEquals("5000000", updated.queryParameter("clen"))
    }

    @Test
    fun openAndRead_uses512KbInitialThen2MbSteadyChunksClampedToClen() {
        val initialSize = 512 * 1024
        val steadySize = 2 * 1024 * 1024
        val totalSize = initialSize + steadySize + 100
        val expected = ByteArray(totalSize) { idx -> (idx % 251).toByte() }
        val url = "https://rr1---sn-abc.googlevideo.com/videoplayback?itag=137&c=WEB&clen=$totalSize"

        val callFactory = FakeCallFactory { req ->
            val range = req.url.queryParameter("range")!!
            val parts = range.split("-")
            val start = parts[0].toInt()
            val end = parts[1].toInt()
            buildBytesResponse(req, 200, expected.copyOfRange(start, end + 1))
        }

        val dataSource = YouTubeChunkedDataSource(
            callFactory = callFactory,
            requestCounter = AtomicLong(0L),
        )
        val spec = DataSpec.Builder().setUri(mockUri(url)).setPosition(0L).build()
        val returnedLength = dataSource.open(spec)
        val actual = readAll(dataSource)
        dataSource.close()

        assertEquals(totalSize.toLong(), returnedLength)
        assertArrayEquals(expected, actual)
        assertEquals(3, callFactory.requests.size)

        // Chunk 0: 512 KB initial burst, no HTTP Range header, rn=0
        val req0 = callFactory.requests[0]
        assertEquals("0-${initialSize - 1}", req0.url.queryParameter("range"))
        assertEquals("0", req0.url.queryParameter("rn"))
        assertNull(req0.header("Range"))
        assertEquals("https://www.youtube.com", req0.header("Origin"))
        assertEquals("https://www.youtube.com/", req0.header("Referer"))
        assertEquals(YouTubeChunkedDataSource.WEB_USER_AGENT, req0.header("User-Agent"))

        // Chunk 1: 2 MB steady chunk, rn=1
        val req1 = callFactory.requests[1]
        assertEquals("$initialSize-${initialSize + steadySize - 1}", req1.url.queryParameter("range"))
        assertEquals("1", req1.url.queryParameter("rn"))
        assertNull(req1.header("Range"))

        // Chunk 2: final 100 bytes clamped to clen - 1, rn=2
        val req2 = callFactory.requests[2]
        assertEquals("${initialSize + steadySize}-${totalSize - 1}", req2.url.queryParameter("range"))
        assertEquals("2", req2.url.queryParameter("rn"))
        assertNull(req2.header("Range"))
    }

    @Test
    fun seekFromNonZeroPosition_startsWithSteadyChunkSizeAndAndroidHeaders() {
        val totalSize = 3 * 1024 * 1024
        val startPos = 1024 * 1024
        val expected = ByteArray(totalSize) { idx -> (idx % 199).toByte() }
        val url = "https://rr2---sn-xyz.googlevideo.com/videoplayback?itag=251&c=ANDROID_VR&clen=$totalSize"

        val callFactory = FakeCallFactory { req ->
            val range = req.url.queryParameter("range")!!
            val parts = range.split("-")
            val start = parts[0].toInt()
            val end = parts[1].toInt()
            buildBytesResponse(req, 200, expected.copyOfRange(start, end + 1))
        }

        val dataSource = YouTubeChunkedDataSource(callFactory = callFactory)
        val spec = DataSpec.Builder().setUri(mockUri(url)).setPosition(startPos.toLong()).build()
        val returnedLength = dataSource.open(spec)
        val actual = readAll(dataSource)
        dataSource.close()

        assertEquals((totalSize - startPos).toLong(), returnedLength)
        assertArrayEquals(expected.copyOfRange(startPos, totalSize), actual)
        assertEquals(1, callFactory.requests.size)

        val req = callFactory.requests[0]
        assertEquals("$startPos-${totalSize - 1}", req.url.queryParameter("range"))
        assertEquals(YouTubeChunkedDataSource.ANDROID_USER_AGENT, req.header("User-Agent"))
        assertNull(req.header("Origin"))
        assertNull(req.header("Range"))
    }

    @Test
    fun http403OnQueryRange_fallsBackToHttpRangeHeaderAndSucceeds() {
        val totalSize = 1024
        val expected = ByteArray(totalSize) { idx -> (idx % 127).toByte() }
        val url = "https://rr1---sn-abc.googlevideo.com/videoplayback?itag=140&c=WEB&clen=$totalSize"

        val callFactory = FakeCallFactory { req ->
            if (req.url.queryParameter("range") != null) {
                buildBytesResponse(req, 403, ByteArray(0))
            } else {
                val header = req.header("Range")!!
                val bounds = header.removePrefix("bytes=").split("-")
                val start = bounds[0].toInt()
                val end = bounds[1].toInt()
                buildBytesResponse(req, 206, expected.copyOfRange(start, end + 1))
            }
        }

        val dataSource = YouTubeChunkedDataSource(
            callFactory = callFactory,
            initialChunkBytes = 512L,
            chunkBytes = 512L,
        )
        val spec = DataSpec.Builder().setUri(mockUri(url)).setPosition(0L).build()
        val returnedLength = dataSource.open(spec)
        val actual = readAll(dataSource)
        dataSource.close()

        assertEquals(totalSize.toLong(), returnedLength)
        assertArrayEquals(expected, actual)
        // First query-range attempt returns 403 -> fallback chunk 0 uses header -> chunk 1 uses header directly.
        assertEquals(3, callFactory.requests.size)
        assertEquals("0-511", callFactory.requests[0].url.queryParameter("range"))
        assertNull(callFactory.requests[1].url.queryParameter("range"))
        assertEquals("bytes=0-511", callFactory.requests[1].header("Range"))
        assertNull(callFactory.requests[2].url.queryParameter("range"))
        assertEquals("bytes=512-1023", callFactory.requests[2].header("Range"))
    }

    @Test
    fun nonYouTubeUrl_passesThroughWithStandardHttpRangeHeader() {
        val payload = "hello stagecast".toByteArray()
        val url = "https://cdn.example.com/assets/sample.mp4"

        val callFactory = FakeCallFactory { req ->
            buildBytesResponse(req, 206, payload)
        }

        val dataSource = YouTubeChunkedDataSource(callFactory = callFactory)
        val spec = DataSpec.Builder()
            .setUri(mockUri(url))
            .setPosition(100L)
            .setLength(payload.size.toLong())
            .build()
        val returnedLength = dataSource.open(spec)
        val actual = readAll(dataSource)
        dataSource.close()

        assertEquals(payload.size.toLong(), returnedLength)
        assertArrayEquals(payload, actual)
        assertEquals(1, callFactory.requests.size)
        val req = callFactory.requests[0]
        assertEquals(url, req.url.toString())
        assertNull(req.url.queryParameter("range"))
        assertNull(req.url.queryParameter("rn"))
        assertEquals("bytes=100-${100 + payload.size - 1}", req.header("Range"))
    }
}
