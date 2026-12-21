package com.vyse.player.shared

import android.os.Build

object DeviceQuirks {
  val isEWaste: Boolean
    get() = isGooglePixelDevice || isGoogleTensorDevice

  const val MAX_UNRELIABLE_TUNNELED_FPS = 30f

  fun hasUnreliableTunneledPlayback(contentFrameRate: Float): Boolean = hasUnreliableTunneledPlayback(Build.MANUFACTURER, Build.MODEL, contentFrameRate)

  internal fun hasUnreliableTunneledPlayback(
    manufacturer: String,
    model: String,
    contentFrameRate: Float
  ): Boolean = manufacturer.equals("Amazon", ignoreCase = true) &&
    model.equals("AFTMM", ignoreCase = true) &&
    contentFrameRate > 0f &&
    contentFrameRate <= MAX_UNRELIABLE_TUNNELED_FPS

  val raisesGraphicsBlackInDolbyVision: Boolean
    get() = raisesGraphicsBlackInDolbyVision(
      socManufacturer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MANUFACTURER else null,
      manufacturer = Build.MANUFACTURER
    )

  internal fun raisesGraphicsBlackInDolbyVision(socManufacturer: String?, manufacturer: String): Boolean = socManufacturer.equals("Amlogic", ignoreCase = true) &&
    !manufacturer.equals("Amazon", ignoreCase = true)

  fun videoPlaneLagsGraphics(isTv: Boolean): Boolean = videoPlaneLagsGraphics(
    socManufacturer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MANUFACTURER else null,
    isTv = isTv
  )

  internal fun videoPlaneLagsGraphics(socManufacturer: String?, isTv: Boolean): Boolean = isTv &&
    (socManufacturer.equals("Amlogic", ignoreCase = true) || socManufacturer.equals("Mediatek", ignoreCase = true))

  private val isGooglePixelDevice: Boolean
    get() = (
      Build.MANUFACTURER.equals("Google", ignoreCase = true) ||
        Build.BRAND.equals("google", ignoreCase = true)
      ) &&
      Build.MODEL.contains("Pixel", ignoreCase = true)

  private val isGoogleTensorDevice: Boolean
    get() {
      if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
      val soc = Build.SOC_MODEL
      return soc.startsWith("Tensor", ignoreCase = true) ||
        soc.startsWith("GS", ignoreCase = true)
    }
}
