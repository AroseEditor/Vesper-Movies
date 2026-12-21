#ifndef VTC_MEDIA_H
#define VTC_MEDIA_H

#include <libavformat/avformat.h>

#include "http_src.h"
#include "util.h"

typedef struct {
  http_src *src;
  AVFormatContext *fmt;
  AVIOContext *io;
  volatile int stop;
  volatile int jump;
  int64_t budget_until;
  int custom_io_owned;
} input;

input *input_open(const char *url, const char *headers, const char *name, int timeout_ms, char *err, size_t errlen);
void input_close(input *in);

int64_t media_duration_us(const AVFormatContext *f);

char *media_probe_json(input *in);

int media_keyframes(input *in, int vidx, int64_t budget, int64_t **out, int *by_dts);

const void *media_dovi(const AVStream *st);

void media_video_info(const AVCodecParameters *par, int *profile, int *level, int *bit_depth);

#endif
