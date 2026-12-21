package com.vyse.player.exoplayer

import android.util.Log
import androidx.media3.common.C
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.SeekPoint
import androidx.media3.extractor.TrackAwareSeekMap
import androidx.media3.extractor.TrackOutput
import java.util.concurrent.CopyOnWriteArrayList

@androidx.media3.common.util.UnstableApi
class CuelessSeekExtractorWrapper(
  private val delegate: Extractor
) : Extractor {

  companion object {
    private const val TAG = "CuelessSeek"

    private val CLUSTER_ID = byteArrayOf(0x1F, 0x43, 0xB6.toByte(), 0x75)
    private const val SCAN_BUFFER_SIZE = 8192

    private const val MAX_SCAN_BYTES = 1024 * 1024
  }

  private var inputLength: Long = C.LENGTH_UNSET.toLong()
  private var needsClusterResync = false
  private var isApproximateSeeking = false
  private var pendingSeekTimeUs: Long = C.TIME_UNSET

  private val registeredTracks = CopyOnWriteArrayList<Pair<Int, Int>>()

  override fun sniff(input: ExtractorInput): Boolean = delegate.sniff(input)

  override fun init(output: ExtractorOutput) {
    delegate.init(SeekInterceptingOutput(output))
  }

  override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int {
    if (inputLength == C.LENGTH_UNSET.toLong()) {
      inputLength = input.length
    }
    if (needsClusterResync) {
      needsClusterResync = false
      return scanForCluster(input, seekPosition)
    }
    return delegate.read(input, seekPosition)
  }

  override fun seek(position: Long, timeUs: Long) {
    if (isApproximateSeeking && position > 0) {
      needsClusterResync = true
      pendingSeekTimeUs = timeUs
    }
    delegate.seek(position, timeUs)
  }

  override fun release() = delegate.release()

  private fun scanForCluster(input: ExtractorInput, seekPosition: PositionHolder): Int {
    val buffer = ByteArray(SCAN_BUFFER_SIZE)
    var totalScanned = 0L
    var carry = ByteArray(0)

    while (totalScanned < MAX_SCAN_BYTES) {
      val toRead = minOf(SCAN_BUFFER_SIZE, (MAX_SCAN_BYTES - totalScanned).toInt())
      val bytesRead: Int
      try {
        bytesRead = input.read(buffer, 0, toRead)
      } catch (_: Exception) {
        break
      }
      if (bytesRead == C.RESULT_END_OF_INPUT) break

      val scanData = if (carry.isNotEmpty()) carry + buffer.copyOf(bytesRead) else buffer.copyOf(bytesRead)

      for (i in 0..scanData.size - 4) {
        if (scanData[i] == CLUSTER_ID[0] &&
          scanData[i + 1] == CLUSTER_ID[1] &&
          scanData[i + 2] == CLUSTER_ID[2] &&
          scanData[i + 3] == CLUSTER_ID[3]
        ) {
          val clusterPosition = input.position - bytesRead - carry.size + i
          Log.d(TAG, "Found Cluster at byte $clusterPosition (scanned ${totalScanned + i} bytes)")
          seekPosition.position = clusterPosition
          delegate.seek(clusterPosition, pendingSeekTimeUs)
          pendingSeekTimeUs = C.TIME_UNSET
          return Extractor.RESULT_SEEK
        }
      }

      carry = if (scanData.size >= 3) scanData.copyOfRange(scanData.size - 3, scanData.size) else scanData.copyOf()
      totalScanned += bytesRead
    }

    Log.w(TAG, "No Cluster found after scanning $totalScanned bytes, resetting to start")
    seekPosition.position = 0
    delegate.seek(0, 0)
    return Extractor.RESULT_SEEK
  }

  private inner class SeekInterceptingOutput(
    private val delegate: ExtractorOutput
  ) : ExtractorOutput {

    override fun track(id: Int, type: Int): TrackOutput {
      if (registeredTracks.none { it.first == id }) {
        registeredTracks.add(id to type)
      }
      return delegate.track(id, type)
    }

    override fun endTracks() = delegate.endTracks()

    override fun seekMap(seekMap: SeekMap) {
      if (seekMap is SeekMap.Unseekable) {
        val durationUs = seekMap.durationUs
        if (durationUs != C.TIME_UNSET && durationUs > 0) {
          Log.i(TAG, "Replacing Unseekable with approximate SeekMap (duration=${durationUs / 1_000_000}s)")
          isApproximateSeeking = true
          delegate.seekMap(ApproximateSeekMap(durationUs))
          return
        }
      } else if (!seekMap.isSeekable && seekMap is TrackAwareSeekMap) {
        Log.i(TAG, "Wrapping unseekable TrackAwareSeekMap with per-track cue seeking")
        isApproximateSeeking = false
        delegate.seekMap(TrackCueSeekMap(seekMap))
        return
      }
      isApproximateSeeking = false
      delegate.seekMap(seekMap)
    }
  }

  private inner class ApproximateSeekMap(
    private val durationUs: Long
  ) : SeekMap {

    override fun isSeekable(): Boolean = true

    override fun getDurationUs(): Long = durationUs

    override fun getSeekPoints(timeUs: Long): SeekMap.SeekPoints {
      val length = inputLength
      if (length == C.LENGTH_UNSET.toLong() || durationUs <= 0) {
        return SeekMap.SeekPoints(SeekPoint(0, 0))
      }
      val clampedTimeUs = timeUs.coerceIn(0, durationUs)
      val position = (clampedTimeUs.toDouble() / durationUs * length).toLong().coerceIn(0, length)
      return SeekMap.SeekPoints(SeekPoint(clampedTimeUs, position))
    }
  }

  private inner class TrackCueSeekMap(
    private val delegate: TrackAwareSeekMap
  ) : SeekMap {

    override fun isSeekable(): Boolean = delegate.isSeekable || seekableTrackId() != null

    override fun getDurationUs(): Long = delegate.durationUs

    override fun getSeekPoints(timeUs: Long): SeekMap.SeekPoints {
      if (delegate.isSeekable) return delegate.getSeekPoints(timeUs)
      val trackId = seekableTrackId() ?: return delegate.getSeekPoints(timeUs)
      return delegate.getSeekPoints(timeUs, trackId)
    }

    private fun seekableTrackId(): Int? {
      var audio: Int? = null
      var fallback: Int? = null
      for ((id, type) in registeredTracks) {
        if (!delegate.isSeekable(id)) continue
        when (type) {
          C.TRACK_TYPE_VIDEO -> return id
          C.TRACK_TYPE_AUDIO -> if (audio == null) audio = id
          else -> if (fallback == null) fallback = id
        }
      }
      return audio ?: fallback
    }
  }
}
