package com.vyse.player.mpv

internal class DecoderOptions {
  private val app = LinkedHashMap<String, String>()
  private var user: String? = null

  fun put(vararg entries: Pair<String, String?>) = putAll(entries.asIterable())

  fun putAll(entries: Iterable<Pair<String, String?>>) {
    for ((key, value) in entries) {
      if (value == null) app.remove(key) else app[key] = value
    }
  }

  fun setUser(text: String?) {
    user = text?.trim()?.takeIf { it.isNotEmpty() }
  }

  fun compose(): String {
    val own = app.entries.joinToString(",") { "${it.key}=${it.value}" }
    return listOfNotNull(own.takeIf { it.isNotEmpty() }, user).joinToString(",")
  }
}
