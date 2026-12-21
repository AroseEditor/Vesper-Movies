#ifndef VYSE_LINUX_MPV_PLANE_GEOMETRY_H_
#define VYSE_LINUX_MPV_PLANE_GEOMETRY_H_

#include <cstdint>
#include <limits>

namespace mpv {

inline int32_t NormalizePlaneScale(int32_t scale) { return scale < 1 ? 1 : scale; }

inline int32_t PlaneOriginUnits(int32_t position, int32_t scale) {
  const int32_t divisor = NormalizePlaneScale(scale);
  const int32_t quotient = position / divisor;
  return (position % divisor != 0 && position < 0) ? quotient - 1 : quotient;
}

inline int32_t PlaneBufferExtent(int32_t position, int32_t extent, int32_t scale) {
  const int64_t block = NormalizePlaneScale(scale);
  const int64_t start = PlaneOriginUnits(position, scale);
  const int64_t far = static_cast<int64_t>(position) + extent;
  const int64_t end = far >= 0 ? (far + block - 1) / block : -((-far) / block);
  int64_t span = (end - start) * block;
  if (span < block) span = block;
  const int64_t cap = (static_cast<int64_t>(std::numeric_limits<int32_t>::max()) / block) * block;
  if (span > cap) span = cap;
  return static_cast<int32_t>(span);
}

inline int32_t PlaneSurfacePosition(int32_t position, int32_t scale, int32_t view_offset) {
  const int64_t sum = static_cast<int64_t>(PlaneOriginUnits(position, scale)) + view_offset;
  constexpr int64_t kMin = std::numeric_limits<int32_t>::min();
  constexpr int64_t kMax = std::numeric_limits<int32_t>::max();
  return static_cast<int32_t>(sum < kMin ? kMin : (sum > kMax ? kMax : sum));
}

}

#endif
