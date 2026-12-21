package com.vyse.player

import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration

object TvDetection {
  fun isTv(context: Context): Boolean {
    val pm = context.packageManager
    val uiModeType = context.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK

    if (pm.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE)) return false

    @Suppress("DEPRECATION")
    return uiModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
      pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION) ||
      pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
      pm.hasSystemFeature("amazon.hardware.fire_tv") ||
      !pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN)
  }
}
