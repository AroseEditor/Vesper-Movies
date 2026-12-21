package com.vyse.libass.media

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.MimeTypes.TEXT_SSA
import androidx.media3.common.Player.Listener
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.video.VideoFrameMetadataListener
import com.vyse.libass.Ass
import com.vyse.libass.AssRender
import com.vyse.libass.AssTrack
import com.vyse.libass.media.parser.AssHeaderParser
import com.vyse.libass.media.widget.AssAtlasPipelineConfig

internal class AssFontStore {
  private val pendingFonts = mutableListOf<Pair<String, ByteArray>>()

  @Synchronized
  fun add(
    name: String,
    data: ByteArray,
    nativeReady: Boolean,
    addToNative: (String, ByteArray) -> Unit
  ) {
    if (nativeReady) {
      addToNative(name, data)
    } else {
      pendingFonts.add(name to data)
    }
  }

  @Synchronized
  fun flush(addToNative: (String, ByteArray) -> Unit) {
    pendingFonts.forEach { (name, data) -> addToNative(name, data) }
    pendingFonts.clear()
  }

  @Synchronized
  fun reset(nativeInitialized: Boolean, clearNative: () -> Unit) {
    pendingFonts.clear()
    if (nativeInitialized) clearNative()
  }

  @Synchronized
  internal fun pendingSnapshot(): List<Pair<String, ByteArray>> = pendingFonts.toList()
}

@OptIn(UnstableApi::class)
class AssHandler(
  val config: AssHandlerConfig = AssHandlerConfig()
) : Listener {

  private val assDelegate = lazy { Ass() }
  val ass by assDelegate

  var render: AssRender? = null
    private set

  var renderCallback: ((AssRender?) -> Unit)? = null

  var track: AssTrack? = null
    private set

  private val availableTracks = mutableMapOf<String, AssTrack>()

  internal val fontStore = AssFontStore()

  var videoSize = Size.ZERO
    private set

  var surfaceSize = Size.ZERO
    private set

  private var overlaySizeFromWidget = false

  private var margins: IntArray? = null

  private var useMargins = false

  var videoFrameCallback: ((presentationTimeUs: Long, releaseTimeNs: Long) -> Unit)? = null

  private val videoFrameMetadataListener = VideoFrameMetadataListener { pts, releaseNs, _, _ ->
    videoFrameCallback?.invoke(pts, releaseNs)
  }

  private var player: ExoPlayer? = null

  private var format: Format? = null

  fun init(player: ExoPlayer) {
    this.player = player
    player.addListener(this)
    player.setVideoFrameMetadataListener(videoFrameMetadataListener)
  }

  override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
    super.onMediaItemTransition(mediaItem, reason)
    Log.i("AssHandler", "onMediaItemTransition: item = $mediaItem, reason = $reason")
    resetMediaState(releaseNative = true)
  }

  @Synchronized
  private fun resetMediaState(releaseNative: Boolean) {
    val oldRender = render
    val oldTracks = availableTracks.values.toList()

    render = null
    track = null
    format = null
    availableTracks.clear()
    videoSize = Size.ZERO
    renderCallback?.invoke(null)

    if (releaseNative) {
      oldRender?.release()
      oldTracks.forEach { it.release() }
    }
    fontStore.reset(assDelegate.isInitialized()) { ass.clearFonts() }
  }

  override fun onTracksChanged(tracks: Tracks) {
    Log.i("AssHandler", "onTracksChanged $tracks")

    val selectedVideoTrack = getSelectedVideoTrack(tracks)
    if (selectedVideoTrack != null) {
      setVideoSize(selectedVideoTrack.width, selectedVideoTrack.height)
    }

    format = getSelectedAssTrack(tracks)
    if (format == null) {
      Log.i("AssHandler", "subtitle track disabled")
      track = null
      render?.setTrack(null)
      return
    }

    updateTrack()
  }

  private fun updateTrack() {
    val track = availableTracks.firstNotNullOfOrNull {
      if (format?.id?.substringAfter(":") == it.key) {
        it.value
      } else {
        null
      }
    }
    if (track == null || this.track == track) return

    Log.i("AssHandler", "subtitle track changed to $format")
    this.track = track
    val render = requireNotNull(render)
    applyRenderState(render)
    render.setTrack(track)
  }

  private fun applyRenderState(render: AssRender) {
    if (videoSize.isValid) render.setStorageSize(videoSize.width, videoSize.height)
    when {
      surfaceSize.isValid -> render.setFrameSize(scaledForRender(surfaceSize.width), scaledForRender(surfaceSize.height))
      videoSize.isValid -> render.setFrameSize(scaledForRender(videoSize.width), scaledForRender(videoSize.height))
    }
    margins?.let { m -> render.setMargins(scaledForRender(m[0]), scaledForRender(m[1]), scaledForRender(m[2]), scaledForRender(m[3])) }
    render.setUseMargins(useMargins)
  }

  override fun onSurfaceSizeChanged(width: Int, height: Int) {
    super.onSurfaceSizeChanged(width, height)
    Log.i("AssHandler", "onSurfaceSizeChanged: width = $width, height = $height")
    if (overlaySizeFromWidget) return
    if (surfaceSize.width == width && surfaceSize.height == height) return
    surfaceSize = Size(width, height)
  }

  fun setOverlaySurfaceSize(width: Int, height: Int) {
    overlaySizeFromWidget = true
    if (surfaceSize.width == width && surfaceSize.height == height) return
    Log.i("AssHandler", "setOverlaySurfaceSize: width = $width, height = $height")
    surfaceSize = Size(width, height)
    render?.setFrameSize(scaledForRender(width), scaledForRender(height))
  }

  fun setMargins(top: Int, bottom: Int, left: Int, right: Int) {
    margins = intArrayOf(top, bottom, left, right)
    render?.setMargins(scaledForRender(top), scaledForRender(bottom), scaledForRender(left), scaledForRender(right))
  }

  private fun scaledForRender(px: Int): Int = AssAtlasPipelineConfig.scaledForRender(px)

  fun setUseMargins(use: Boolean) {
    useMargins = use
    render?.setUseMargins(use)
  }

  override fun onVideoSizeChanged(videoSize: VideoSize) {
    super.onVideoSizeChanged(videoSize)
    this.videoSize = Size(videoSize.width, videoSize.height)
    Log.i("AssHandler", "onVideoSizeChanged: width = ${videoSize.width}, height = ${videoSize.height}")
  }

  fun setVideoSize(width: Int, height: Int) {
    Log.i("AssHandler", "setVideoSize: width = $width, height = $height")
    videoSize = Size(width, height)
  }

  fun hasTracks(): Boolean = availableTracks.isNotEmpty()

  @Synchronized
  fun addFont(name: String, data: ByteArray) {
    fontStore.add(name, data, hasTracks()) { fontName, fontData ->
      ass.addFont(fontName, fontData)
    }
  }

  @Synchronized
  fun createTrack(format: Format): AssTrack {
    Log.i("AssHandler", "createTrack: format = $format")
    createRenderIfNeeded()

    fontStore.flush { name, data -> ass.addFont(name, data) }

    val track = ass.createTrack()
    if (format.initializationData.size > 0) {
      val header = AssHeaderParser.parse(format)
      track.readBuffer(header)
    }
    availableTracks[format.id!!] = track

    updateTrack()

    return track
  }

  private fun createRenderIfNeeded() {
    if (render != null) return
    Log.i("AssHandler", "createRender (cacheSize: ${config.cacheSize}MB, glyphSize: ${config.glyphSize})")
    render = ass.createRender().also { render ->
      render.setCacheLimit(config.glyphSize, config.cacheSize)
      applyRenderState(render)
    }
    renderCallback?.invoke(render)
  }

  fun readTrackDialogue(
    trackId: String?,
    start: Long,
    duration: Long,
    data: ByteArray,
    offset: Int = 0,
    length: Int = data.size
  ) {
    val t = availableTracks[trackId] ?: return
    t.readChunk(start, duration, data, offset, length)
  }

  private fun getSelectedVideoTrack(tracks: Tracks): Format? = tracks.groups.find { group ->
    if (group.isSelected) {
      (0 until group.length).any { index ->
        val track = group.getTrackFormat(index)
        MimeTypes.isVideo(track.sampleMimeType)
      }
    } else {
      false
    }
  }?.getTrackFormat(0)

  private fun getSelectedAssTrack(tracks: Tracks): Format? = tracks.groups.find { group ->
    if (group.isSelected) {
      (0 until group.length).any { index ->
        val track = group.getTrackFormat(index)
        track.sampleMimeType == TEXT_SSA || track.codecs == TEXT_SSA
      }
    } else {
      false
    }
  }?.getTrackFormat(0)

  @Synchronized
  fun release() {
    videoFrameCallback = null
    player?.clearVideoFrameMetadataListener(videoFrameMetadataListener)
    player = null
    resetMediaState(releaseNative = true)
    if (assDelegate.isInitialized()) {
      ass.release()
    }
  }

  private val Size.isValid
    get() = width > 0 && height > 0

  companion object {
    fun setRenderScale(scale: Float) {
      AssAtlasPipelineConfig.renderScale = scale.coerceIn(0.2f, 1.0f)
    }
  }
}
