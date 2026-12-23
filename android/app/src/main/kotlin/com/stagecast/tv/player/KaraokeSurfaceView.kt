package com.stagecast.tv.player

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * Native PlatformView wrapping an Android SurfaceView inside an AspectRatioFrameLayout.
 * Strictly avoids TextureView so Amlogic hardware video decoders composite directly
 * to the display hardware plane.
 */
@OptIn(UnstableApi::class)
class KaraokeSurfaceView(
    context: Context,
    private val plugin: KaraokePlayerPlugin,
) : PlatformView {

    private val rootContainer: FrameLayout = FrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
        isFocusable = false
        isFocusableInTouchMode = false
        descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
    }

    private val aspectRatioLayout: AspectRatioFrameLayout = AspectRatioFrameLayout(context).apply {
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        isFocusable = false
        isFocusableInTouchMode = false
        descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
            Gravity.CENTER,
        )
    }

    val surfaceView: SurfaceView = SurfaceView(context).apply {
        isFocusable = false
        isFocusableInTouchMode = false
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
            Gravity.CENTER,
        )
    }

    private val shutterView: View = View(context).apply {
        setBackgroundColor(Color.BLACK)
        isFocusable = false
        isFocusableInTouchMode = false
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
    }

    init {
        aspectRatioLayout.addView(surfaceView)
        rootContainer.addView(aspectRatioLayout)
        rootContainer.addView(shutterView)
        plugin.attachSurfaceView(this)
    }

    override fun getView(): View = rootContainer

    fun showShutter() {
        shutterView.visibility = View.VISIBLE
    }

    fun hideShutter() {
        shutterView.visibility = View.INVISIBLE
    }

    fun setResizeMode(mode: String) {
        aspectRatioLayout.resizeMode = if (mode == "fill") {
            AspectRatioFrameLayout.RESIZE_MODE_ZOOM
        } else {
            AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
    }

    fun attachPlayer(player: ExoPlayer) {
        player.setVideoSurfaceView(surfaceView)
        val size = player.videoSize
        updateVideoAspectRatio(size.width, size.height, size.pixelWidthHeightRatio)
    }

    fun detachPlayer(player: ExoPlayer) {
        player.clearVideoSurfaceView(surfaceView)
    }

    fun updateVideoAspectRatio(width: Int, height: Int, pixelWidthHeightRatio: Float) {
        if (width > 0 && height > 0) {
            val ratio = (width.toFloat() * pixelWidthHeightRatio) / height.toFloat()
            if (ratio.isFinite() && ratio > 0f) {
                aspectRatioLayout.setAspectRatio(ratio)
            }
        }
    }

    override fun dispose() {
        plugin.detachSurfaceView(this)
    }
}

class KaraokeSurfaceViewFactory(
    private val plugin: KaraokePlayerPlugin,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return KaraokeSurfaceView(context, plugin)
    }
}
