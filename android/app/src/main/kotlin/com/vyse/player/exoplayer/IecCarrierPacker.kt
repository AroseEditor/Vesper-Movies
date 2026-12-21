package com.vyse.player.exoplayer

import java.nio.ByteBuffer

internal object IecCarrier {
  const val SAMPLE_RATE = 192_000
  const val CHANNEL_COUNT = 8
  const val BYTES_PER_FRAME = CHANNEL_COUNT * 2
}

internal interface IecCarrierPacker {

  fun accessUnitLength(data: ByteArray, offset: Int, limit: Int): Int

  fun packAccessUnit(data: ByteArray, offset: Int, length: Int): ByteBuffer?

  val unsupportedStream: Boolean

  fun reset()
}
