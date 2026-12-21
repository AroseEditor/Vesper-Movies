package com.vyse.player.exoplayer

import java.nio.ByteBuffer
internal class TrueHdMatPacker : IecCarrierPacker {

  internal companion object {
    const val MAT_FRAME_SIZE = 61424

    const val MAT_PKT_OFFSET = 61440

    private const val BURST_HEADER_SIZE = 8
    private const val SYNCWORD1 = 0xF872
    private const val SYNCWORD2 = 0x4E1F
    private const val IEC61937_TRUEHD = 0x16

    private const val MIN_ACCESS_UNIT_LENGTH = 10

    private val MAT_START_CODE = byteArrayOf(
      0x07, 0x9E.toByte(), 0x00, 0x03, 0x84.toByte(), 0x01, 0x01, 0x01, 0x80.toByte(), 0x00,
      0x56, 0xA5.toByte(), 0x3B, 0xF4.toByte(), 0x81.toByte(), 0x83.toByte(), 0x49, 0x80.toByte(),
      0x77, 0xE0.toByte()
    )
    private val MAT_MIDDLE_CODE = byteArrayOf(
      0xC3.toByte(), 0xC1.toByte(), 0x42, 0x49, 0x3B, 0xFA.toByte(), 0x82.toByte(), 0x83.toByte(),
      0x49, 0x80.toByte(), 0x77, 0xE0.toByte()
    )
    private val MAT_END_CODE = byteArrayOf(
      0xC3.toByte(), 0xC2.toByte(), 0xC0.toByte(), 0xC4.toByte(), 0x00, 0x00, 0x00, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00, 0x00, 0x97.toByte(), 0x11
    )

    private val MAT_CODES = arrayOf(MAT_START_CODE, MAT_MIDDLE_CODE, MAT_END_CODE)
    private val MAT_CODE_POSITIONS = intArrayOf(0, 30708, MAT_FRAME_SIZE - MAT_END_CODE.size)

    fun accessUnitLength(data: ByteArray, offset: Int, limit: Int): Int {
      if (offset + 2 > limit) return 0
      val words = ((data[offset].toInt() and 0x0F) shl 8) or (data[offset + 1].toInt() and 0xFF)
      val length = words * 2
      return if (length < 4 || offset + length > limit) 0 else length
    }

    private fun hasMajorSync(data: ByteArray, offset: Int, limit: Int): Boolean {
      if (offset + 8 > limit) return false
      return (data[offset + 4].toInt() and 0xFF) == 0xF8 &&
        (data[offset + 5].toInt() and 0xFF) == 0x72 &&
        (data[offset + 6].toInt() and 0xFF) == 0x6F
    }
  }

  private val matBuffers = Array(2) { ByteArray(MAT_FRAME_SIZE) }
  private val burstBacking = Array(2) { ByteArray(MAT_PKT_OFFSET) }
  private val burstBuffers = Array(2) {
    ByteBuffer.wrap(burstBacking[it]).order(java.nio.ByteOrder.LITTLE_ENDIAN)
  }
  private var burstIndex = 0
  private var matBufferIndex = 0
  private var matBufferFilled = 0
  private var previousTiming = 0
  private var previousSize = 0
  private var samplesPerFrame = 0

  override fun reset() {
    matBufferIndex = 0
    matBufferFilled = 0
    previousTiming = 0
    previousSize = 0
    samplesPerFrame = 0
    unsupportedStream = false
    java.util.Arrays.fill(matBuffers[0], 0)
    java.util.Arrays.fill(matBuffers[1], 0)
  }

  override var unsupportedStream: Boolean = false
    private set

  override fun accessUnitLength(data: ByteArray, offset: Int, limit: Int): Int = Companion.accessUnitLength(data, offset, limit)

  override fun packAccessUnit(data: ByteArray, offset: Int, length: Int): ByteBuffer? {
    if (length < MIN_ACCESS_UNIT_LENGTH) return null

    if (hasMajorSync(data, offset, offset + length)) {
      val rateBits = when (data[offset + 7].toInt() and 0xFF) {
        0xBA -> (data[offset + 8].toInt() and 0xFF) shr 4
        0xBB -> (data[offset + 9].toInt() and 0xFF) shr 4
        else -> return null
      }
      unsupportedStream = (rateBits and 8) != 0
      if (unsupportedStream) return null
      samplesPerFrame = 40 shl (rateBits and 3)
    }
    if (unsupportedStream || samplesPerFrame == 0) return null

    val inputTiming = ((data[offset + 2].toInt() and 0xFF) shl 8) or (data[offset + 3].toInt() and 0xFF)
    var paddingRemaining = 0
    if (previousSize != 0) {
      val deltaSamples = (inputTiming - previousTiming) and 0xFFFF
      val deltaBytes = deltaSamples * 2560 / samplesPerFrame
      paddingRemaining = deltaBytes - previousSize
      if (paddingRemaining < 0 || paddingRemaining >= MAT_FRAME_SIZE / 2) {
        paddingRemaining = 0
      }
    }

    var totalFrameSize = length
    var dataCursor = offset
    var dataRemaining = length
    var completed: ByteBuffer? = null

    var nextCodeIndex = MAT_CODE_POSITIONS.indexOfFirst { matBufferFilled <= it }
    if (nextCodeIndex < 0) return null

    while (paddingRemaining > 0 || dataRemaining > 0 || MAT_CODE_POSITIONS[nextCodeIndex] == matBufferFilled) {
      if (MAT_CODE_POSITIONS[nextCodeIndex] == matBufferFilled) {
        val code = MAT_CODES[nextCodeIndex]
        var codeLengthRemaining = code.size
        code.copyInto(matBuffers[matBufferIndex], matBufferFilled)
        matBufferFilled += code.size
        nextCodeIndex++

        if (nextCodeIndex == MAT_CODES.size) {
          nextCodeIndex = 0
          completed = toIec61937Burst(matBuffers[matBufferIndex])
          matBufferIndex = matBufferIndex xor 1
          matBufferFilled = 0
          codeLengthRemaining += MAT_PKT_OFFSET - MAT_FRAME_SIZE
        }

        if (paddingRemaining > 0) {
          val countedAsPadding = minOf(paddingRemaining, codeLengthRemaining)
          paddingRemaining -= countedAsPadding
          codeLengthRemaining -= countedAsPadding
        }
        if (codeLengthRemaining > 0) totalFrameSize += codeLengthRemaining
      }

      if (paddingRemaining > 0) {
        val padding = minOf(MAT_CODE_POSITIONS[nextCodeIndex] - matBufferFilled, paddingRemaining)
        java.util.Arrays.fill(matBuffers[matBufferIndex], matBufferFilled, matBufferFilled + padding, 0)
        matBufferFilled += padding
        paddingRemaining -= padding
        if (paddingRemaining > 0) continue
      }

      if (dataRemaining > 0) {
        val toCopy = minOf(MAT_CODE_POSITIONS[nextCodeIndex] - matBufferFilled, dataRemaining)
        data.copyInto(matBuffers[matBufferIndex], matBufferFilled, dataCursor, dataCursor + toCopy)
        matBufferFilled += toCopy
        dataCursor += toCopy
        dataRemaining -= toCopy
      }
    }

    previousSize = totalFrameSize
    previousTiming = inputTiming
    return completed
  }

  private fun toIec61937Burst(matFrame: ByteArray): ByteBuffer {
    burstIndex = burstIndex xor 1
    val burst = burstBuffers[burstIndex]
    val backing = burstBacking[burstIndex]
    putLittleEndianShort(backing, 0, SYNCWORD1)
    putLittleEndianShort(backing, 2, SYNCWORD2)
    putLittleEndianShort(backing, 4, IEC61937_TRUEHD)
    putLittleEndianShort(backing, 6, MAT_FRAME_SIZE)
    var source = 0
    var destination = BURST_HEADER_SIZE
    while (source < MAT_FRAME_SIZE) {
      backing[destination] = matFrame[source + 1]
      backing[destination + 1] = matFrame[source]
      source += 2
      destination += 2
    }
    burst.limit(MAT_PKT_OFFSET)
    burst.position(0)
    return burst
  }

  private fun putLittleEndianShort(target: ByteArray, offset: Int, value: Int) {
    target[offset] = (value and 0xFF).toByte()
    target[offset + 1] = ((value shr 8) and 0xFF).toByte()
  }
}
