#ifndef VTC_HTTP_SRC_H
#define VTC_HTTP_SRC_H

#include <stdint.h>
#include <stddef.h>

typedef struct http_src http_src;

http_src *http_src_new(const char *url, const char *headers, int timeout_ms, const volatile int *stop);
void http_src_free(http_src *s);

int http_src_open(http_src *s, char *err, size_t errlen);

int http_src_read(http_src *s, uint8_t *buf, int len);

int http_src_seek(http_src *s, int64_t pos);

int64_t http_src_size(const http_src *s);
int64_t http_src_pos(const http_src *s);
int64_t http_src_bytes(const http_src *s);
const char *http_src_type(const http_src *s);
const char *http_src_error(const http_src *s);

#endif
