package com.vyse.player.mpv

import android.opengl.EGL14

internal object EglHdrCaps {
  private const val EGL_COLOR_COMPONENT_TYPE_EXT = 0x3339
  private const val EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT = 0x333B

  private object Unprobed

  @Volatile private var cached: Any? = Unprobed

  fun pqOutputFormat(): String? {
    val value = cached
    if (value !== Unprobed) return value as String?
    return probe().also { cached = it }
  }

  private fun probe(): String? {
    val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    if (display == EGL14.EGL_NO_DISPLAY) return null
    val version = IntArray(2)
    if (!EGL14.eglInitialize(display, version, 0, version, 1)) return null
    val extensions = EGL14.eglQueryString(display, EGL14.EGL_EXTENSIONS) ?: return null
    if (!extensions.contains("EGL_EXT_gl_colorspace_bt2020_pq")) return null
    if (hasWindowConfig(display, intArrayOf(EGL14.EGL_RED_SIZE, 10, EGL14.EGL_GREEN_SIZE, 10, EGL14.EGL_BLUE_SIZE, 10, EGL14.EGL_ALPHA_SIZE, 2))) {
      return "rgb10_a2"
    }
    if (extensions.contains("EGL_EXT_pixel_format_float") &&
      hasWindowConfig(
        display,
        intArrayOf(
          EGL14.EGL_RED_SIZE,
          16,
          EGL14.EGL_GREEN_SIZE,
          16,
          EGL14.EGL_BLUE_SIZE,
          16,
          EGL_COLOR_COMPONENT_TYPE_EXT,
          EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT
        )
      )
    ) {
      return "rgba16f"
    }
    return null
  }

  private fun hasWindowConfig(display: android.opengl.EGLDisplay, extra: IntArray): Boolean {
    val attribs = intArrayOf(
      EGL14.EGL_SURFACE_TYPE,
      EGL14.EGL_WINDOW_BIT,
      EGL14.EGL_RENDERABLE_TYPE,
      EGL14.EGL_OPENGL_ES2_BIT
    ) + extra + intArrayOf(EGL14.EGL_NONE)
    val numConfigs = IntArray(1)
    if (!EGL14.eglChooseConfig(display, attribs, 0, null, 0, 0, numConfigs, 0)) return false
    return numConfigs[0] > 0
  }
}
