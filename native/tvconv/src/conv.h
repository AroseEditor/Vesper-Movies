#ifndef VTC_CONV_H
#define VTC_CONV_H

#include <stddef.h>
#include <stdint.h>

#include "util.h"

typedef struct conv conv;

typedef struct {
  uint8_t *data;
  size_t len, cap;
  int refs;
} segbuf;

conv *conv_open(const char *id, const char *url, const jv *plan, char **err);

void conv_close(conv *c);
void conv_ref(conv *c);
void conv_unref(conv *c);

char *conv_playlist(conv *c);
char *conv_master(conv *c);

segbuf *conv_segment(conv *c, int n, int timeout_ms, char *why, size_t whylen);
void conv_segment_done(conv *c, segbuf *b);

int conv_segment_count(const conv *c);
double conv_duration(const conv *c);
int conv_indexed(const conv *c);

char *conv_status_json(conv *c);
char *conv_subtitles_json(conv *c, int stream, int64_t since_ms, int max);

#endif
