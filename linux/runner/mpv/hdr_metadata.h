#ifndef VYSE_LINUX_MPV_HDR_METADATA_H_
#define VYSE_LINUX_MPV_HDR_METADATA_H_

#include <cstdint>

namespace mpv {

enum class SourceTransfer { kSdr, kPq, kHlg };

enum class SourcePrimaries { kOther, kBt2020 };

struct HdrMetadata {
  SourceTransfer transfer = SourceTransfer::kSdr;
  SourcePrimaries primaries = SourcePrimaries::kOther;
  uint32_t max_cll = 0;
  uint32_t max_fall = 0;
  uint32_t max_luminance = 0;
  double min_luminance = 0.0;
};

inline bool operator==(const HdrMetadata& a, const HdrMetadata& b) {
  return a.transfer == b.transfer && a.primaries == b.primaries && a.max_cll == b.max_cll && a.max_fall == b.max_fall &&
         a.max_luminance == b.max_luminance && a.min_luminance == b.min_luminance;
}

inline bool operator!=(const HdrMetadata& a, const HdrMetadata& b) { return !(a == b); }

inline bool SourceIsHdr(const HdrMetadata& metadata) { return metadata.transfer != SourceTransfer::kSdr; }

enum class HdrToneMapping { kCompositor, kPlayer };

constexpr uint32_t kPqMaxLuminanceNits = 10000;
constexpr uint32_t kHlgMaxLuminanceNits = 1000;

constexpr uint32_t kMinLuminanceScale = 10000;

constexpr uint32_t kPrimaryVolumeMinScaled = 50;

inline uint32_t PrimaryVolumeMaxNits(SourceTransfer transfer) {
  switch (transfer) {
    case SourceTransfer::kHlg:
      return kHlgMaxLuminanceNits;
    case SourceTransfer::kPq:
    case SourceTransfer::kSdr:
      break;
  }
  return kPqMaxLuminanceNits;
}

struct CompositorLuminanceSupport {
  bool mastering = false;
  bool extended_target_volume = false;
  uint32_t interface_version = 1;
};

struct HdrLuminancePlan {
  bool send_mastering = false;
  uint32_t mastering_min_scaled = 0;
  uint32_t mastering_max = 0;
  bool send_max_cll = false;
  uint32_t max_cll = 0;
  bool send_max_fall = false;
  uint32_t max_fall = 0;
};

inline uint32_t ScaleMinLuminance(double nits) {
  if (!(nits > 0.0)) return 0;
  const double scaled = nits * static_cast<double>(kMinLuminanceScale) + 0.5;
  if (scaled >= static_cast<double>(UINT32_MAX)) return UINT32_MAX;
  return static_cast<uint32_t>(scaled);
}

inline bool LuminanceInMasteringRange(uint32_t value_nits, uint32_t min_lum_scaled, uint32_t max_lum_nits) {
  if (value_nits > max_lum_nits) return false;
  return static_cast<uint64_t>(value_nits) * kMinLuminanceScale > min_lum_scaled;
}

inline HdrLuminancePlan PlanHdrLuminance(const HdrMetadata& metadata, const CompositorLuminanceSupport& support) {
  HdrLuminancePlan plan;

  const uint32_t volume_max = PrimaryVolumeMaxNits(metadata.transfer);

  const uint32_t mastering_ceiling = support.extended_target_volume ? kPqMaxLuminanceNits : volume_max;
  const uint32_t mastering_floor_scaled = support.extended_target_volume ? 0 : kPrimaryVolumeMinScaled;
  uint32_t mastering_max = metadata.max_luminance;
  if (mastering_max > mastering_ceiling) mastering_max = mastering_ceiling;
  uint32_t mastering_min_scaled = ScaleMinLuminance(metadata.min_luminance);
  if (mastering_min_scaled < mastering_floor_scaled) mastering_min_scaled = mastering_floor_scaled;
  if (support.mastering && mastering_max > 0 &&
      static_cast<uint64_t>(mastering_max) * kMinLuminanceScale > mastering_min_scaled) {
    plan.send_mastering = true;
    plan.mastering_min_scaled = mastering_min_scaled;
    plan.mastering_max = mastering_max;
  }

  plan.send_max_cll = metadata.max_cll > 0;
  plan.max_cll = metadata.max_cll;
  plan.send_max_fall = metadata.max_fall > 0;
  plan.max_fall = metadata.max_fall;

  const uint32_t range_max = plan.send_mastering ? plan.mastering_max : volume_max;
  const uint32_t range_min_scaled = plan.send_mastering ? plan.mastering_min_scaled : 0;

  if (plan.send_max_cll && plan.max_cll > volume_max) plan.send_max_cll = false;
  if (plan.send_max_fall && plan.max_fall > volume_max) plan.send_max_fall = false;

  if (support.interface_version < 2) {
    if (plan.send_max_cll && !LuminanceInMasteringRange(plan.max_cll, range_min_scaled, range_max)) {
      plan.send_max_cll = false;
    }
    if (plan.send_max_fall && !LuminanceInMasteringRange(plan.max_fall, range_min_scaled, range_max)) {
      plan.send_max_fall = false;
    }
  }

  if (plan.send_max_cll && plan.send_max_fall && plan.max_fall > plan.max_cll) {
    plan.send_max_fall = false;
  }
  return plan;
}

inline HdrMetadata DescribeTonemappedTo(const HdrMetadata& source, uint32_t peak_nits) {
  HdrMetadata described = source;
  if (peak_nits == 0) return described;
  const uint32_t volume_max = PrimaryVolumeMaxNits(source.transfer);
  if (peak_nits > volume_max) peak_nits = volume_max;
  described.max_luminance = peak_nits;
  described.max_cll = peak_nits;
  described.max_fall = (source.max_fall > 0 && source.max_fall <= peak_nits) ? source.max_fall : 0;
  return described;
}

inline bool OutputHasHdrHeadroom(uint32_t max_luminance, uint32_t reference_luminance) {
  if (reference_luminance == 0) return false;
  return static_cast<uint64_t>(max_luminance) * 2 >= static_cast<uint64_t>(reference_luminance) * 3;
}

struct CompositorColorSupport {
  bool bt2020 = false;
  bool pq = false;
  bool hlg = false;
};

inline bool SourceIsDescribable(const HdrMetadata& metadata, const CompositorColorSupport& support) {
  if (!SourceIsHdr(metadata)) return false;
  if (metadata.primaries != SourcePrimaries::kBt2020 || !support.bt2020) return false;
  switch (metadata.transfer) {
    case SourceTransfer::kPq:
      return support.pq;
    case SourceTransfer::kHlg:
      return support.hlg;
    case SourceTransfer::kSdr:
      break;
  }
  return false;
}

struct HdrInputs {
  bool allowed = false;
  bool client_can_describe = false;
  bool output_is_hdr = false;
  bool source_describable = false;
  HdrToneMapping requested = HdrToneMapping::kCompositor;
  uint32_t display_peak_nits = 0;
  uint32_t sdr_reference_nits = 0;
};

struct HdrDecision {
  bool describe = false;
  bool tone_map_in_player = false;
  uint32_t target_peak_nits = 0;
};

inline uint32_t UsableTargetPeak(uint32_t nits, uint32_t volume_max) {
  if (nits > volume_max) nits = volume_max;
  return nits >= 10 ? nits : 0;
}

inline HdrDecision DecideHdr(const HdrInputs& inputs, const HdrMetadata& source) {
  HdrDecision decision;
  decision.describe = inputs.allowed && inputs.client_can_describe && inputs.output_is_hdr &&
                      inputs.source_describable && SourceIsHdr(source);
  if (!decision.describe) {
    if (SourceIsHdr(source)) {
      decision.target_peak_nits = UsableTargetPeak(inputs.sdr_reference_nits, kPqMaxLuminanceNits);
      decision.tone_map_in_player = decision.target_peak_nits > 0;
    }
    return decision;
  }

  if (inputs.requested == HdrToneMapping::kPlayer && inputs.display_peak_nits > 0) {
    const uint32_t peak = UsableTargetPeak(inputs.display_peak_nits, PrimaryVolumeMaxNits(source.transfer));
    if (peak > 0) {
      decision.tone_map_in_player = true;
      decision.target_peak_nits = peak;
    }
  }
  return decision;
}

}

#endif
