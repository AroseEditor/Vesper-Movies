package com.vyse.player.exoplayer

internal object ExternalSubtitleIds {
  private const val PREFIX = "external_"

  fun idFor(index: Int): String = "$PREFIX$index"

  fun isExternal(formatId: String?): Boolean = tagOf(formatId) != null

  fun indexOf(formatId: String?): Int? = tagOf(formatId)?.toIntOrNull()

  private fun tagOf(formatId: String?): String? {
    val segment = formatId?.substringAfterLast(':') ?: return null
    return if (segment.startsWith(PREFIX)) segment.removePrefix(PREFIX) else null
  }
}
