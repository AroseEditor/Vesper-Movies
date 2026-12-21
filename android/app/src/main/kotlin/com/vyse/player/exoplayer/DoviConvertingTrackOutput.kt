package com.vyse.player.exoplayer

import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.extractor.TrackOutput

class DoviConvertingTrackOutput(
  delegate: TrackOutput,
  private val dvMode: DvConversionMode = DvConversionMode.HEVC_STRIP,
  private val emitLog: ((String, String, String) -> Unit)? = null
) : BufferedTransformingTrackOutput(delegate, INITIAL_BUFFER_SIZE) {

  companion object {
    private const val TAG = "DoviConvertTrack"
    private const val NAL_TYPE_UNSPEC62 = 62
    private const val NAL_TYPE_UNSPEC63 = 63
    private const val LIBDOVI_MODE_TO_81 = 2
    private const val INITIAL_BUFFER_SIZE = 256 * 1024
    private const val MAX_CONVERTED_RPU_SIZE = 16 * 1024
    private val ANNEX_B_START_CODE = byteArrayOf(0, 0, 0, 1)
  }

  var conversionActive = false
    private set
  var strippedNalCount = 0L
    private set
  var strippedRpuNalCount = 0L
    private set
  var strippedElNalCount = 0L
    private set
  var strippedInitNalCount = 0L
    private set
  var convertedRpuCount = 0L
    private set
  var rpuConversionFailureCount = 0L
    private set
  var rpuOutputTooSmallCount = 0L
    private set
  val averageRpuConversionTimeUs: Long
    get() = if (rpuConversionCallCount > 0) totalRpuConversionTimeUs / rpuConversionCallCount else 0L
  val averageSampleProcessingTimeUs: Long
    get() = if (sampleCount > 0) totalSampleProcessingTimeUs / sampleCount else 0L

  private var outputBuf = ByteArray(INITIAL_BUFFER_SIZE)
  private var outputLen = 0

  private var sampleCount = 0L
  private var rpuConversionCallCount = 0L
  private var totalRpuConversionTimeUs = 0L
  private var totalSampleProcessingTimeUs = 0L
  private var loggedSupplementalWrapper = false
  private var loggedEncryptedSupplementalPassthrough = false
  private var outputIsProcessed = false

  override fun format(format: Format) {
    if (!conversionActive) {
      val codecs = format.codecs
      if (isDvProfile7Codec(codecs)) {
        val codecString = codecs ?: ""
        conversionActive = true
        logInfo("DV Profile 7 detected ($codecString), mode=$dvMode")
        when (dvMode) {
          DvConversionMode.DV81 -> logInfo("DV81: Kodi-style libdovi conversion (convert RPU type 62, drop EL type 63)")
          DvConversionMode.HEVC_STRIP -> logInfo("HEVC_STRIP: Kodi-compatible strip (drop RPU type 62 and EL type 63 only)")
          else -> Unit
        }
        logInfo(
          "Original format: mime=${format.sampleMimeType}, codecs=$codecString, " +
            "initData=${format.initializationData.size} entries " +
            "(${format.initializationData.mapIndexed { i, d -> "$i:${d.size}B" }.joinToString()})"
        )
        val strippedInitializationData = stripInitializationData(format.initializationData)

        val newFormat = when (dvMode) {
          DvConversionMode.DV81 -> {
            val level = codecString.split('.').getOrNull(2)?.toIntOrNull() ?: 6
            val newCodecs = "dvhe.08.%02d".format(level)
            val dvConfigRecord = buildDv81ConfigRecord(level)
            logInfo("DV81: rewriting to $newCodecs, config=${dvConfigRecord.size}B")

            format.buildUpon()
              .setSampleMimeType(MimeTypes.VIDEO_DOLBY_VISION)
              .setCodecs(newCodecs)
              .setInitializationData(strippedInitializationData + dvConfigRecord)
              .build()
          }
          else -> {
            logInfo("HEVC_STRIP: rewriting to video/hevc")
            format.buildUpon()
              .setSampleMimeType(MimeTypes.VIDEO_H265)
              .setCodecs(null)
              .setInitializationData(strippedInitializationData)
              .build()
          }
        }

        logInfo(
          "Rewritten format: mime=${newFormat.sampleMimeType}, " +
            "codecs=${newFormat.codecs}, initData=${newFormat.initializationData.size} entries"
        )
        delegate.format(newFormat)
        return
      }
    }
    delegate.format(format)
  }

  override val transformEnabled: Boolean
    get() = conversionActive

  override val transformedBuffer: ByteArray
    get() = if (outputIsProcessed) outputBuf else inputBuffer

  override fun transformSample(inputLength: Int, flags: Int): Int {
    val processStartNs = System.nanoTime()
    if ((flags and C.BUFFER_FLAG_ENCRYPTED) != 0) {
      outputIsProcessed = false
      if (!loggedEncryptedSupplementalPassthrough && (flags and C.BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA) != 0) {
        loggedEncryptedSupplementalPassthrough = true
        logWarn("Encrypted supplemental sample encountered, passing raw sample")
      }
      return if (inputLength == 0) -1 else inputLength
    }

    return try {
      if (!processSampleData(flags, inputLength)) {
        outputIsProcessed = true
        -1
      } else {
        outputIsProcessed = true
        recordSampleProcessing((System.nanoTime() - processStartNs) / 1_000L)
        if (outputLen == 0) -1 else outputLen
      }
    } catch (e: Exception) {
      outputIsProcessed = false
      logError("NAL processing failed, passing raw sample", e)
      if (inputLength == 0) -1 else inputLength
    }
  }

  private fun processSampleData(flags: Int, dataLen: Int): Boolean {
    if ((flags and C.BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA) == 0) {
      processNalUnits(0, dataLen)
      return true
    }

    if (dataLen < 4) {
      logWarn("Bad supplemental sample: ${dataLen}B is too small; dropping sample")
      return false
    }

    val mainSampleLen = readInt32BE(inputBuffer, 0)
    if (mainSampleLen < 0 || mainSampleLen > dataLen - 4) {
      logWarn("Bad supplemental sample: mainLen=$mainSampleLen total=$dataLen; dropping sample")
      return false
    }

    val supplementalLen = dataLen - 4 - mainSampleLen
    if (!loggedSupplementalWrapper) {
      loggedSupplementalWrapper = true
      logDebug(
        "Supplemental wrapper detected: total=${dataLen}B, main=${mainSampleLen}B, " +
          "supplemental=${supplementalLen}B, innerFirstBytes=${formatBytes(inputBuffer, 4, 8)}"
      )
    }

    processNalUnits(4, mainSampleLen)

    val processedMainLen = outputLen
    if (processedMainLen == 0) return true

    ensureOutputCapacity(4 + processedMainLen + supplementalLen)
    System.arraycopy(outputBuf, 0, outputBuf, 4, processedMainLen)
    writeInt32BE(outputBuf, 0, processedMainLen)
    if (supplementalLen > 0) {
      System.arraycopy(inputBuffer, 4 + mainSampleLen, outputBuf, 4 + processedMainLen, supplementalLen)
    }
    outputLen = 4 + processedMainLen + supplementalLen

    if (sampleCount <= 3 || (sampleCount % 500 == 0L)) {
      logDebug(
        "Sample #$sampleCount (Supplemental): main=${mainSampleLen}B -> ${processedMainLen}B, " +
          "supplemental=${supplementalLen}B, total=${dataLen}B -> ${outputLen}B"
      )
    }
    return true
  }

  private fun processNalUnits(dataOffset: Int, dataLen: Int) {
    outputLen = 0
    if (dataLen < 4) {
      ensureOutputCapacity(dataLen)
      System.arraycopy(inputBuffer, dataOffset, outputBuf, 0, dataLen)
      outputLen = dataLen
      return
    }

    val isAnnexB = (
      dataLen >= 4 &&
        inputBuffer[dataOffset] == 0.toByte() &&
        inputBuffer[dataOffset + 1] == 0.toByte() &&
        inputBuffer[dataOffset + 2] == 0.toByte() &&
        inputBuffer[dataOffset + 3] == 1.toByte()
      ) ||
      (
        dataLen >= 3 &&
          inputBuffer[dataOffset] == 0.toByte() &&
          inputBuffer[dataOffset + 1] == 0.toByte() &&
          inputBuffer[dataOffset + 2] == 1.toByte()
        )

    if (sampleCount == 0L) {
      logDebug(
        "NAL format detected: ${if (isAnnexB) "Annex B" else "length-prefixed"}, " +
          "first bytes: ${formatBytes(inputBuffer, dataOffset, 8)}"
      )
    }

    if (isAnnexB) processAnnexBNals(dataOffset, dataLen) else processLengthPrefixedNals(dataOffset, dataLen)
  }

  private fun processAnnexBNals(dataOffset: Int, dataLen: Int) {
    ensureOutputCapacity(dataLen)
    val dataEnd = dataOffset + dataLen
    var kept = 0
    var stripped = 0

    var scEnd = -1
    var i = dataOffset
    while (i < dataEnd - 2) {
      if (inputBuffer[i] == 0.toByte() && inputBuffer[i + 1] == 0.toByte()) {
        if (i + 3 < dataEnd && inputBuffer[i + 2] == 0.toByte() && inputBuffer[i + 3] == 1.toByte()) {
          scEnd = i + 4
          break
        } else if (inputBuffer[i + 2] == 1.toByte()) {
          scEnd = i + 3
          break
        }
      }
      i++
    }

    if (scEnd < 0) {
      System.arraycopy(inputBuffer, dataOffset, outputBuf, 0, dataLen)
      outputLen = dataLen
      sampleCount++
      return
    }

    var nalStart = scEnd

    while (nalStart < dataEnd) {
      var nalEnd = dataEnd
      i = nalStart
      while (i < dataEnd - 2) {
        if (inputBuffer[i] == 0.toByte() && inputBuffer[i + 1] == 0.toByte()) {
          if (i + 3 < dataEnd && inputBuffer[i + 2] == 0.toByte() && inputBuffer[i + 3] == 1.toByte()) {
            nalEnd = i
            break
          } else if (inputBuffer[i + 2] == 1.toByte()) {
            nalEnd = i
            break
          }
        }
        i++
      }

      val nalLen = nalEnd - nalStart
      if (nalLen > 0) {
        val action = processNalInline(nalStart, nalLen)
        if (action == NalAction.KEEP) {
          ensureOutputCapacity(outputLen + 4 + nalLen)
          System.arraycopy(ANNEX_B_START_CODE, 0, outputBuf, outputLen, 4)
          outputLen += 4
          System.arraycopy(inputBuffer, nalStart, outputBuf, outputLen, nalLen)
          outputLen += nalLen
          kept++
        } else if (action == NalAction.CONVERT) {
          val convertedLen = convertRpuIntoOutput(nalStart, nalLen, outputLen + 4)
          if (convertedLen >= 0) {
            System.arraycopy(ANNEX_B_START_CODE, 0, outputBuf, outputLen, 4)
            outputLen += 4
            outputLen += convertedLen
            convertedRpuCount++
            kept++
          } else {
            recordStrippedNal(action)
            stripped++
          }
        } else {
          recordStrippedNal(action)
          stripped++
        }
      }

      if (nalEnd >= dataEnd) break
      nalStart = if (nalEnd + 3 < dataEnd && inputBuffer[nalEnd + 2] == 0.toByte() && inputBuffer[nalEnd + 3] == 1.toByte()) {
        nalEnd + 4
      } else {
        nalEnd + 3
      }
    }

    sampleCount++
    if (sampleCount <= 3 || (sampleCount % 500 == 0L)) {
      logDebug(
        "Sample #$sampleCount (AnnexB): ${dataLen}B -> ${outputLen}B, " +
          "kept=$kept stripped=$stripped NALs"
      )
    }
  }

  private fun processLengthPrefixedNals(dataOffset: Int, dataLen: Int) {
    ensureOutputCapacity(dataLen)
    val dataEnd = dataOffset + dataLen
    var pos = dataOffset
    var kept = 0
    var stripped = 0

    while (pos + 4 <= dataEnd) {
      val nalLen = ((inputBuffer[pos].toInt() and 0xFF) shl 24) or
        ((inputBuffer[pos + 1].toInt() and 0xFF) shl 16) or
        ((inputBuffer[pos + 2].toInt() and 0xFF) shl 8) or
        (inputBuffer[pos + 3].toInt() and 0xFF)

      if (nalLen <= 0 || pos + 4 + nalLen > dataEnd) {
        if (sampleCount < 5) {
          logWarn("Bad NAL length $nalLen at pos ${pos - dataOffset} (data.size=$dataLen)")
        }
        break
      }

      val nalStart = pos + 4
      val action = processNalInline(nalStart, nalLen)
      if (action == NalAction.KEEP) {
        ensureOutputCapacity(outputLen + 4 + nalLen)
        writeInt32BE(outputBuf, outputLen, nalLen)
        outputLen += 4
        System.arraycopy(inputBuffer, nalStart, outputBuf, outputLen, nalLen)
        outputLen += nalLen
        kept++
      } else if (action == NalAction.CONVERT) {
        val convertedLen = convertRpuIntoOutput(nalStart, nalLen, outputLen + 4)
        if (convertedLen >= 0) {
          writeInt32BE(outputBuf, outputLen, convertedLen)
          outputLen += 4
          outputLen += convertedLen
          convertedRpuCount++
          kept++
        } else {
          recordStrippedNal(action)
          stripped++
        }
      } else {
        recordStrippedNal(action)
        stripped++
      }

      pos += 4 + nalLen
    }

    sampleCount++
    if (sampleCount <= 3 || (sampleCount % 500 == 0L)) {
      logDebug(
        "Sample #$sampleCount (LenPrefix): ${dataLen}B -> ${outputLen}B, " +
          "kept=$kept stripped=$stripped NALs"
      )
    }
  }

  private enum class NalAction { KEEP, STRIP_RPU, STRIP_EL, CONVERT }

  private fun recordStrippedNal(action: NalAction) {
    strippedNalCount++
    when (action) {
      NalAction.STRIP_RPU, NalAction.CONVERT -> strippedRpuNalCount++
      NalAction.STRIP_EL -> strippedElNalCount++
      NalAction.KEEP -> Unit
    }
  }

  private fun convertRpuIntoOutput(nalStart: Int, nalLen: Int, outputOffset: Int): Int {
    ensureOutputCapacity(outputOffset + MAX_CONVERTED_RPU_SIZE)

    var retriedAfterResize = false
    while (true) {
      val startNs = System.nanoTime()
      val written = DoviBridge.convertRpuNalu(
        payload = inputBuffer,
        payloadOffset = nalStart,
        payloadLength = nalLen,
        output = outputBuf,
        outputOffset = outputOffset,
        outputCapacity = outputBuf.size,
        mode = LIBDOVI_MODE_TO_81
      )
      totalRpuConversionTimeUs += (System.nanoTime() - startNs) / 1_000L
      rpuConversionCallCount++

      if (written >= 0) return written

      if (written == DoviBridge.DESTINATION_TOO_SMALL) {
        rpuOutputTooSmallCount++
        if (!retriedAfterResize) {
          val doubled = if (outputBuf.size <= Int.MAX_VALUE / 2) outputBuf.size * 2 else Int.MAX_VALUE
          ensureOutputCapacity(maxOf(doubled, outputOffset + MAX_CONVERTED_RPU_SIZE))
          retriedAfterResize = true
          continue
        }
      }

      rpuConversionFailureCount++
      return written
    }
  }

  private fun recordSampleProcessing(elapsedUs: Long) {
    totalSampleProcessingTimeUs += elapsedUs
    if (sampleCount <= 3 || (sampleCount > 0 && sampleCount % 500 == 0L)) {
      logDebug(
        "Perf: avgSample=${averageSampleProcessingTimeUs}us, " +
          "avgRpu=${averageRpuConversionTimeUs}us, converted=$convertedRpuCount, " +
          "rpuFailures=$rpuConversionFailureCount, rpuTooSmall=$rpuOutputTooSmallCount"
      )
    }
  }

  private fun stripInitializationData(initializationData: List<ByteArray>): List<ByteArray> {
    if (initializationData.isEmpty()) return emptyList()

    val stripped = ArrayList<ByteArray>(initializationData.size)
    var beforeBytes = 0
    var afterBytes = 0
    var droppedBuffers = 0

    for (data in initializationData) {
      beforeBytes += data.size
      val processed = stripInitializationAnnexB(data)
      if (processed == null) {
        droppedBuffers++
        continue
      }
      if (processed.isEmpty()) {
        droppedBuffers++
        continue
      }
      afterBytes += processed.size
      stripped.add(processed)
    }

    logInfo(
      "Init data stripped: ${initializationData.size} entries/${beforeBytes}B -> " +
        "${stripped.size} entries/${afterBytes}B, strippedNals=$strippedInitNalCount, " +
        "droppedBuffers=$droppedBuffers"
    )

    return stripped
  }

  private fun stripInitializationAnnexB(data: ByteArray): ByteArray? {
    if (data.isEmpty()) return data

    val firstStartCodeEnd = findStartCodeEnd(data, 0) ?: return null
    ensureOutputCapacity(data.size)
    outputLen = 0

    var kept = 0
    var stripped = 0
    var nalStart = firstStartCodeEnd

    while (nalStart < data.size) {
      val nalEnd = findNextStartCodeOffset(data, nalStart) ?: data.size
      val nalLen = nalEnd - nalStart
      if (nalLen > 0) {
        when (classifyNal(data, nalStart, nalLen, convertRpu = false)) {
          NalAction.KEEP -> {
            ensureOutputCapacity(outputLen + 4 + nalLen)
            System.arraycopy(ANNEX_B_START_CODE, 0, outputBuf, outputLen, 4)
            outputLen += 4
            System.arraycopy(data, nalStart, outputBuf, outputLen, nalLen)
            outputLen += nalLen
            kept++
          }
          else -> {
            strippedInitNalCount++
            stripped++
          }
        }
      }

      if (nalEnd >= data.size) break
      nalStart = findStartCodeEnd(data, nalEnd) ?: break
    }

    logDebug("Init data sample: ${data.size}B -> ${outputLen}B, kept=$kept stripped=$stripped NALs")
    return outputBuf.copyOf(outputLen)
  }

  private fun findStartCodeEnd(data: ByteArray, from: Int): Int? {
    var i = from
    while (i < data.size - 2) {
      if (data[i] == 0.toByte() && data[i + 1] == 0.toByte()) {
        if (i + 3 < data.size && data[i + 2] == 0.toByte() && data[i + 3] == 1.toByte()) {
          return i + 4
        } else if (data[i + 2] == 1.toByte()) {
          return i + 3
        }
      }
      i++
    }
    return null
  }

  private fun findNextStartCodeOffset(data: ByteArray, from: Int): Int? {
    var i = from
    while (i < data.size - 2) {
      if (data[i] == 0.toByte() && data[i + 1] == 0.toByte()) {
        if (i + 3 < data.size && data[i + 2] == 0.toByte() && data[i + 3] == 1.toByte()) {
          return i
        } else if (data[i + 2] == 1.toByte()) {
          return i
        }
      }
      i++
    }
    return null
  }

  private fun processNalInline(offset: Int, len: Int): NalAction = classifyNal(inputBuffer, offset, len, convertRpu = dvMode == DvConversionMode.DV81)

  private fun isDvProfile7Codec(codecs: String?): Boolean {
    val normalized = codecs?.lowercase() ?: return false
    return normalized.startsWith("dvhe.07") || normalized.startsWith("dvh1.07")
  }

  private fun classifyNal(data: ByteArray, offset: Int, len: Int, convertRpu: Boolean): NalAction {
    if (len < 2) return NalAction.KEEP
    val nalType = (data[offset].toInt() ushr 1) and 0x3F
    return when {
      nalType == NAL_TYPE_UNSPEC62 && convertRpu -> NalAction.CONVERT
      nalType == NAL_TYPE_UNSPEC62 -> NalAction.STRIP_RPU
      nalType == NAL_TYPE_UNSPEC63 -> NalAction.STRIP_EL
      else -> NalAction.KEEP
    }
  }

  private fun writeInt32BE(buf: ByteArray, offset: Int, value: Int) {
    buf[offset] = ((value ushr 24) and 0xFF).toByte()
    buf[offset + 1] = ((value ushr 16) and 0xFF).toByte()
    buf[offset + 2] = ((value ushr 8) and 0xFF).toByte()
    buf[offset + 3] = (value and 0xFF).toByte()
  }

  private fun readInt32BE(buf: ByteArray, offset: Int): Int = ((buf[offset].toInt() and 0xFF) shl 24) or
    ((buf[offset + 1].toInt() and 0xFF) shl 16) or
    ((buf[offset + 2].toInt() and 0xFF) shl 8) or
    (buf[offset + 3].toInt() and 0xFF)

  private fun formatBytes(data: ByteArray, offset: Int, length: Int): String {
    val end = minOf(data.size, offset + length)
    if (offset >= end) return ""
    return (offset until end).joinToString(" ") { "%02X".format(data[it]) }
  }

  private fun ensureOutputCapacity(needed: Int) {
    if (outputBuf.size < needed) {
      outputBuf = outputBuf.copyOf(maxOf(needed, outputBuf.size * 2))
    }
  }

  private fun logDebug(message: String) {
    Log.d(TAG, message)
    emitLog?.invoke("debug", "dv-convert", message)
  }

  private fun logInfo(message: String) {
    Log.i(TAG, message)
    emitLog?.invoke("info", "dv-convert", message)
  }

  private fun logWarn(message: String) {
    Log.w(TAG, message)
    emitLog?.invoke("warn", "dv-convert", message)
  }

  private fun logError(message: String, throwable: Throwable) {
    Log.e(TAG, message, throwable)
    emitLog?.invoke("error", "dv-convert", "$message: ${throwable.message}")
  }

  private fun buildDv81ConfigRecord(level: Int): ByteArray {
    val record = ByteArray(24)
    record[0] = 0x01
    record[1] = 0x00
    record[2] = ((8 shl 1) or ((level ushr 5) and 0x01)).toByte()
    record[3] = (((level and 0x1F) shl 3) or 0x05).toByte()
    record[4] = (1 shl 4).toByte()
    return record
  }
}
