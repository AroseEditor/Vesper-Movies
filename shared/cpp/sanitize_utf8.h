#ifndef SANITIZE_UTF8_H_
#define SANITIZE_UTF8_H_

#include <simdutf.h>

#include <cstring>
#include <string>

static inline std::string SanitizeUtf8(const char* input, size_t len) {
  if (!input || len == 0) return std::string();

  if (simdutf::validate_utf8(input, len)) {
    return std::string(input, len);
  }

  std::string result;
  result.reserve(len);
  size_t pos = 0;

  while (pos < len) {
    auto r = simdutf::validate_utf8_with_errors(input + pos, len - pos);
    if (r.count > 0) {
      result.append(input + pos, r.count);
    }
    pos += r.count;
    if (r.error == simdutf::error_code::SUCCESS) {
      break;
    }
    result.append("\xEF\xBF\xBD");
    pos++;
  }

  return result;
}

static inline std::string SanitizeUtf8(const char* input) {
  return input ? SanitizeUtf8(input, strlen(input)) : std::string();
}

#endif
