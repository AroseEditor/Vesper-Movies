#ifndef VYSE_LINUX_MPV_VIDEO_PARAMS_H_
#define VYSE_LINUX_MPV_VIDEO_PARAMS_H_

#include <mpv/client.h>

#include <cstring>
#include <string>

namespace mpv {

struct SourceHdrMetadata {
  std::string transfer;
  std::string primaries;
  double max_cll = 0.0;
  double max_fall = 0.0;
  double max_luminance = 0.0;
  double min_luminance = 0.0;
};

inline SourceHdrMetadata ParseSourceHdrMetadata(const mpv_node* params) {
  SourceHdrMetadata metadata;
  if (params == nullptr || params->format != MPV_FORMAT_NODE_MAP || params->u.list == nullptr) return metadata;
  const mpv_node_list& entries = *params->u.list;
  if (entries.keys == nullptr || entries.values == nullptr) return metadata;

  auto name = [](const mpv_node& value, std::string* out) {
    if (value.format != MPV_FORMAT_STRING || value.u.string == nullptr) return;
    out->assign(value.u.string);
  };

  auto number = [](const mpv_node& value, double* out) {
    if (value.format == MPV_FORMAT_DOUBLE) {
      *out = value.u.double_;
      return true;
    }
    if (value.format == MPV_FORMAT_INT64) {
      *out = static_cast<double>(value.u.int64);
      return true;
    }
    return false;
  };

  auto positive = [&number](const mpv_node& value, double* out) {
    double parsed = 0.0;
    if (!number(value, &parsed) || !(parsed > 0.0)) return;
    *out = parsed;
  };

  for (int i = 0; i < entries.num; ++i) {
    const char* key = entries.keys[i];
    if (key == nullptr) continue;
    const mpv_node& value = entries.values[i];
    if (std::strcmp(key, "gamma") == 0) {
      name(value, &metadata.transfer);
    } else if (std::strcmp(key, "primaries") == 0) {
      name(value, &metadata.primaries);
    } else if (std::strcmp(key, "max-cll") == 0) {
      positive(value, &metadata.max_cll);
    } else if (std::strcmp(key, "max-fall") == 0) {
      positive(value, &metadata.max_fall);
    } else if (std::strcmp(key, "max-luma") == 0) {
      positive(value, &metadata.max_luminance);
    } else if (std::strcmp(key, "min-luma") == 0) {
      double parsed = 0.0;
      if (number(value, &parsed) && parsed >= 0.0) metadata.min_luminance = parsed;
    }
  }
  return metadata;
}

}

#endif
