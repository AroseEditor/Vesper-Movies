package com.vyse.player.exoplayer

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource

@OptIn(UnstableApi::class)
internal class DirectFileHttpFactory(
  private val cronet: HttpDataSource.Factory,
  private val plain: HttpDataSource.Factory
) : HttpDataSource.Factory {

  @Volatile
  private var usePlain = false

  val label: String get() = if (usePlain) "HTTP/1.1" else "Cronet"

  fun useFor(uri: String, isLive: Boolean) {
    usePlain = isDirectFile(uri, isLive)
  }

  override fun createDataSource(): HttpDataSource = if (usePlain) plain.createDataSource() else cronet.createDataSource()

  override fun setDefaultRequestProperties(defaultRequestProperties: Map<String, String>): HttpDataSource.Factory {
    cronet.setDefaultRequestProperties(defaultRequestProperties)
    plain.setDefaultRequestProperties(defaultRequestProperties)
    return this
  }

  companion object {
    private val LOCAL_HOSTS = setOf("127.0.0.1", "localhost", "::1", "[::1]")
    private val MANIFEST_ENDINGS = listOf(".m3u8", ".m3u", ".mpd", ".ism", ".isml")

    fun isDirectFile(uri: String, isLive: Boolean): Boolean {
      if (isLive) return false
      val parsed = runCatching { Uri.parse(uri) }.getOrNull() ?: return false
      val scheme = parsed.scheme?.lowercase() ?: return false
      if (scheme != "http" && scheme != "https") return false
      val host = parsed.host?.lowercase() ?: return false
      if (host in LOCAL_HOSTS) return false
      val path = parsed.path?.lowercase() ?: ""
      if (MANIFEST_ENDINGS.any { path.endsWith(it) } || path.contains("/manifest")) return false
      return true
    }
  }
}
