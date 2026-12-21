#ifndef VTC_H
#define VTC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define VTC_API __declspec(dllexport)
#else
#define VTC_API __attribute__((visibility("default")))
#endif

VTC_API char *vtc_start(const char *ca_file);

VTC_API char *vtc_probe(const char *url, const char *options_json);

VTC_API char *vtc_open(const char *url, const char *plan_json);

VTC_API void vtc_close(const char *id);

VTC_API char *vtc_status(const char *id);

VTC_API char *vtc_subtitles(const char *id, int stream, int64_t since_ms, int max);

VTC_API char *vtc_log(void);

VTC_API void vtc_free(char *s);

#ifdef __cplusplus
}
#endif

#endif
