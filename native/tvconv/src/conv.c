#include "conv.h"

#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavformat/avformat.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#include "media.h"

#define CACHE_MAX 6
#define CACHE_BYTES (40 * 1024 * 1024)
#define AHEAD 2
#define CARRY_BYTES (12 * 1024 * 1024)
#define INDEX_BUDGET (16 * 1024 * 1024)
#define OUT_TB ((AVRational){1, 90000})
#define TS_OFFSET 900000
#define DTS_LOOK 4
#define BITMAP_BYTES (24 * 1024 * 1024)
#define GRID_JUMP_US 250000

enum { MADE = 0, JUMPED = 1, FAILED = 2, STOPPED = 3 };

typedef struct {
  int64_t start_ms, end_ms;
  char *text;
  uint8_t *png;
  size_t png_len;
  int x, y, w, h, frame_w, frame_h;
} sub_cue;

typedef struct {
  int stream;
  int bitmap;
  enum AVCodecID codec;
  AVCodecContext *dec;
  sub_cue *cues;
  int n, cap;
  char *header;
} sub_track;

typedef struct qitem {
  AVPacket *pkt;
  int encoded;
  struct qitem *next;
} qitem;

struct conv {
  char id[32];
  int refs;
  pthread_mutex_t lock;
  pthread_cond_t cond;
  pthread_t thread;
  int thread_started;
  input *in;

  int vidx, aidx;
  int ac3;
  int ac3_channels, ac3_bitrate;
  int strip_dovi;
  int annexb_bsf;
  sub_track *subs;
  int nsubs;
  int nseg;
  int64_t *bound_ts;
  int64_t *bound_us;
  int indexed, by_dts;
  int make_dts;
  int64_t origin_us;
  double duration;
  double max_seg;
  char audio_desc[160];
  char video_desc[160];
  uint8_t tables[4 * 188];
  size_t tables_len;

  struct {
    int n;
    segbuf *b;
  } cache[CACHE_MAX];
  int ncache;
  size_t cache_bytes;
  int want;
  int making;
  int fail_n;
  char error[256];
  int closing;
  int64_t produced, seeks, bytes_out, sub_lines;
  int64_t asked_ms;

  int pos;
  AVFormatContext *oc;
  AVIOContext *oio;
  segbuf *cur;
  AVBSFContext *bsf;
  AVCodecContext *adec, *aenc;
  SwrContext *swr;
  AVChannelLayout swr_in_layout;
  int swr_in_fmt, swr_in_rate;
  AVAudioFifo *fifo;
  int64_t grid;
  int64_t audio_from_us;
  int waiting_key;
  qitem *carry, *carry_tail;
  size_t carry_bytes;
  AVPacket *vwin[DTS_LOOK];
  int nvwin;
  int64_t last_dts;
  int64_t frame_dur;
  int eof;
};

static int64_t us_of(conv *c, int stream, int64_t ts) {
  if (ts == AV_NOPTS_VALUE) return AV_NOPTS_VALUE;
  AVStream *st = c->in->fmt->streams[stream];
  return av_rescale_q(ts, st->time_base, AV_TIME_BASE_Q) - c->origin_us;
}

static int64_t out_ts(conv *c, int stream, int64_t ts, AVRational tb) {
  if (ts == AV_NOPTS_VALUE) return AV_NOPTS_VALUE;
  (void)stream;
  return av_rescale_q(ts, tb, OUT_TB) - av_rescale_q(c->origin_us, AV_TIME_BASE_Q, OUT_TB) + TS_OFFSET;
}

static segbuf *segbuf_new(void) {
  segbuf *b = calloc(1, sizeof *b);
  if (b) b->refs = 1;
  return b;
}

static void segbuf_put(segbuf *b) {
  if (b && --b->refs == 0) {
    free(b->data);
    free(b);
  }
}

static int out_write(void *opaque, const uint8_t *buf, int size) {
  conv *c = opaque;
  segbuf *b = c->cur;
  if (!b || size <= 0) return size;
  if (b->len + (size_t)size > b->cap) {
    size_t cap = b->cap ? b->cap : 1024 * 1024;
    while (cap < b->len + (size_t)size) cap *= 2;
    uint8_t *d = realloc(b->data, cap);
    if (!d) return AVERROR(ENOMEM);
    b->data = d;
    b->cap = cap;
  }
  memcpy(b->data + b->len, buf, (size_t)size);
  b->len += (size_t)size;
  return size;
}

static void qitems_free(qitem *q) {
  while (q) {
    qitem *next = q->next;
    av_packet_free(&q->pkt);
    free(q);
    q = next;
  }
}

static void carry_clear(conv *c) {
  qitems_free(c->carry);
  c->carry = c->carry_tail = NULL;
  c->carry_bytes = 0;
}

static int carry_push(conv *c, AVPacket *pkt, int encoded) {
  qitem *q = calloc(1, sizeof *q);
  if (!q) return AVERROR(ENOMEM);
  q->pkt = av_packet_clone(pkt);
  if (!q->pkt) {
    free(q);
    return AVERROR(ENOMEM);
  }
  q->encoded = encoded;
  if (c->carry_tail) c->carry_tail->next = q;
  else c->carry = q;
  c->carry_tail = q;
  c->carry_bytes += (size_t)pkt->size;
  return 0;
}

static void set_failure(conv *c, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void set_failure(conv *c, const char *fmt, ...) {
  char msg[256];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(msg, sizeof msg, fmt, ap);
  va_end(ap);
  pthread_mutex_lock(&c->lock);
  snprintf(c->error, sizeof c->error, "%s", msg);
  pthread_mutex_unlock(&c->lock);
  vlog("%s: %s", c->id, msg);
}

static int plan_segments(conv *c, double target, int64_t index_budget) {
  AVFormatContext *f = c->in->fmt;
  AVStream *vs = f->streams[c->vidx];
  int64_t dur_us = media_duration_us(f);
  if (dur_us <= 0) return -1;
  c->duration = dur_us / (double)AV_TIME_BASE;
  int64_t *k = NULL;
  int nk = media_keyframes(c->in, c->vidx, index_budget, &k, &c->by_dts);
  int64_t target_ts = av_rescale_q((int64_t)(target * AV_TIME_BASE), AV_TIME_BASE_Q, vs->time_base);
  if (nk >= 2) {
    c->indexed = 1;
    c->bound_ts = malloc(sizeof *c->bound_ts * (size_t)nk);
    c->bound_us = malloc(sizeof *c->bound_us * (size_t)(nk + 1));
    if (!c->bound_ts || !c->bound_us) {
      free(k);
      return -1;
    }
    int n = 0;
    for (int i = 0; i < nk; i++) {
      if (n == 0 || k[i] - c->bound_ts[n - 1] >= target_ts) c->bound_ts[n++] = k[i];
    }
    while (n > 1 && dur_us - us_of(c, c->vidx, c->bound_ts[n - 1]) < AV_TIME_BASE) n--;
    c->nseg = n;
    for (int i = 0; i < n; i++) c->bound_us[i] = i == 0 ? 0 : us_of(c, c->vidx, c->bound_ts[i]);
    c->bound_us[n] = dur_us;
  } else {
    c->indexed = 0;
    int n = (int)ceil(dur_us / (target * AV_TIME_BASE));
    if (n < 1) n = 1;
    if (n > 1 && dur_us - (int64_t)((n - 1) * target * AV_TIME_BASE) < AV_TIME_BASE) n--;
    c->bound_ts = malloc(sizeof *c->bound_ts * (size_t)n);
    c->bound_us = malloc(sizeof *c->bound_us * (size_t)(n + 1));
    if (!c->bound_ts || !c->bound_us) {
      free(k);
      return -1;
    }
    for (int i = 0; i < n; i++) {
      c->bound_us[i] = (int64_t)(i * target * AV_TIME_BASE);
      c->bound_ts[i] = av_rescale_q(c->bound_us[i] + c->origin_us, AV_TIME_BASE_Q, vs->time_base);
    }
    c->bound_us[n] = dur_us;
    c->nseg = n;
  }
  free(k);
  c->max_seg = 0;
  for (int i = 0; i < c->nseg; i++) {
    double d = (c->bound_us[i + 1] - c->bound_us[i]) / (double)AV_TIME_BASE;
    if (d > c->max_seg) c->max_seg = d;
  }
  return 0;
}

static void close_muxer(conv *c) {
  if (c->oc) {
    avformat_free_context(c->oc);
    c->oc = NULL;
  }
  if (c->oio) {
    av_freep(&c->oio->buffer);
    avio_context_free(&c->oio);
  }
}

static int open_muxer(conv *c) {
  close_muxer(c);
  int r = avformat_alloc_output_context2(&c->oc, NULL, "mpegts", NULL);
  if (r < 0 || !c->oc) return r < 0 ? r : AVERROR(ENOMEM);
  uint8_t *buf = av_malloc(32 * 1024);
  if (!buf) return AVERROR(ENOMEM);
  c->oio = avio_alloc_context(buf, 32 * 1024, 1, c, NULL, out_write, NULL);
  if (!c->oio) {
    av_free(buf);
    return AVERROR(ENOMEM);
  }
  c->oc->pb = c->oio;
  c->oc->flags |= AVFMT_FLAG_CUSTOM_IO;
  c->oc->avoid_negative_ts = AVFMT_AVOID_NEG_TS_DISABLED;
  AVStream *vin = c->in->fmt->streams[c->vidx];
  AVStream *vo = avformat_new_stream(c->oc, NULL);
  if (!vo) return AVERROR(ENOMEM);
  r = avcodec_parameters_copy(vo->codecpar, c->bsf ? c->bsf->par_out : vin->codecpar);
  if (r < 0) return r;
  vo->codecpar->codec_tag = 0;
  if (c->strip_dovi) {
    av_packet_side_data_remove(vo->codecpar->coded_side_data, &vo->codecpar->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
  }
  vo->time_base = OUT_TB;
  if (c->aidx >= 0) {
    AVStream *ao = avformat_new_stream(c->oc, NULL);
    if (!ao) return AVERROR(ENOMEM);
    if (c->ac3) r = avcodec_parameters_from_context(ao->codecpar, c->aenc);
    else r = avcodec_parameters_copy(ao->codecpar, c->in->fmt->streams[c->aidx]->codecpar);
    if (r < 0) return r;
    ao->codecpar->codec_tag = 0;
    ao->time_base = OUT_TB;
    const AVDictionaryEntry *lang = av_dict_get(c->in->fmt->streams[c->aidx]->metadata, "language", NULL, 0);
    if (lang) av_dict_set(&ao->metadata, "language", lang->value, 0);
  }
  AVDictionary *opts = NULL;
  av_dict_set(&opts, "mpegts_flags", "+resend_headers", 0);
  r = avformat_write_header(c->oc, &opts);
  av_dict_free(&opts);
  return r < 0 ? r : 0;
}

static void strip_dovi_nals(AVPacket *pkt) {
  uint8_t *d = pkt->data;
  int n = pkt->size, w = 0, i = 0;
  while (i < n) {
    int sc = 0;
    if (i + 3 <= n && d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1) sc = 3;
    else if (i + 4 <= n && d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 0 && d[i + 3] == 1) sc = 4;
    if (!sc) {
      d[w++] = d[i++];
      continue;
    }
    int start = i + sc, end = start;
    while (end < n && !(end + 3 <= n && d[end] == 0 && d[end + 1] == 0 && (d[end + 2] == 1 || (end + 4 <= n && d[end + 2] == 0 && d[end + 3] == 1)))) end++;
    int keep = 1;
    if (start + 2 <= n) {
      int type = (d[start] >> 1) & 0x3F;
      int layer = ((d[start] & 1) << 5) | (d[start + 1] >> 3);
      if (type == 62 || type == 63 || layer > 0) keep = 0;
    }
    if (keep) {
      memmove(d + w, d + i, (size_t)(end - i));
      w += end - i;
    }
    i = end;
  }
  pkt->size = w;
}

static int write_video_pkt(conv *c, AVPacket *pkt);

static int emit_video(conv *c, int count) {
  while (count-- > 0 && c->nvwin > 0) {
    AVPacket *p = c->vwin[0];
    if (p->dts == AV_NOPTS_VALUE || c->make_dts) {
      int64_t m = p->pts;
      for (int i = 1; i < c->nvwin; i++)
        if (c->vwin[i]->pts != AV_NOPTS_VALUE && c->vwin[i]->pts < m) m = c->vwin[i]->pts;
      int64_t dts = m - (DTS_LOOK * c->frame_dur);
      if (p->pts != AV_NOPTS_VALUE && dts > p->pts) dts = p->pts;
      if (c->last_dts != AV_NOPTS_VALUE && dts <= c->last_dts) dts = c->last_dts + 1;
      p->dts = dts;
    } else if (c->last_dts != AV_NOPTS_VALUE && p->dts <= c->last_dts) {
      p->dts = c->last_dts + 1;
    }
    if (p->pts == AV_NOPTS_VALUE) p->pts = p->dts;
    c->last_dts = p->dts;
    AVStream *vin = c->in->fmt->streams[c->vidx];
    AVStream *vo = c->oc->streams[0];
    int64_t pts = out_ts(c, c->vidx, p->pts, vin->time_base), dts = out_ts(c, c->vidx, p->dts, vin->time_base);
    p->pts = av_rescale_q(pts, OUT_TB, vo->time_base);
    p->dts = av_rescale_q(dts, OUT_TB, vo->time_base);
    p->duration = av_rescale_q(p->duration, vin->time_base, vo->time_base);
    p->stream_index = 0;
    p->pos = -1;
    int r = av_interleaved_write_frame(c->oc, p);
    av_packet_free(&c->vwin[0]);
    memmove(c->vwin, c->vwin + 1, sizeof c->vwin[0] * (size_t)(c->nvwin - 1));
    c->nvwin--;
    if (r < 0) return r;
  }
  return 0;
}

static int write_video_pkt(conv *c, AVPacket *pkt) {
  if (c->nvwin == DTS_LOOK) {
    int r = emit_video(c, 1);
    if (r < 0) return r;
  }
  AVPacket *p = av_packet_clone(pkt);
  if (!p) return AVERROR(ENOMEM);
  c->vwin[c->nvwin++] = p;
  return 0;
}

static int video_packet(conv *c, AVPacket *pkt) {
  if (!c->bsf) {
    if (c->strip_dovi) {
      int r = av_packet_make_writable(pkt);
      if (r < 0) return r;
      strip_dovi_nals(pkt);
    }
    return write_video_pkt(c, pkt);
  }
  int r = av_bsf_send_packet(c->bsf, pkt);
  if (r < 0) return r;
  AVPacket *o = av_packet_alloc();
  if (!o) return AVERROR(ENOMEM);
  while ((r = av_bsf_receive_packet(c->bsf, o)) >= 0) {
    if (c->strip_dovi) {
      r = av_packet_make_writable(o);
      if (r >= 0) strip_dovi_nals(o);
    }
    if (r >= 0) r = write_video_pkt(c, o);
    av_packet_unref(o);
    if (r < 0) break;
  }
  av_packet_free(&o);
  return r == AVERROR(EAGAIN) || r == AVERROR_EOF ? 0 : r;
}

static int write_audio_out(conv *c, AVPacket *pkt, AVRational tb) {
  AVStream *ao = c->oc->streams[1];
  pkt->pts = av_rescale_q(out_ts(c, c->aidx, pkt->pts, tb), OUT_TB, ao->time_base);
  pkt->dts = pkt->dts == AV_NOPTS_VALUE ? pkt->pts : av_rescale_q(out_ts(c, c->aidx, pkt->dts, tb), OUT_TB, ao->time_base);
  pkt->duration = av_rescale_q(pkt->duration, tb, ao->time_base);
  pkt->stream_index = 1;
  pkt->pos = -1;
  return av_interleaved_write_frame(c->oc, pkt);
}

static int open_encoder(conv *c) {
  avcodec_free_context(&c->aenc);
  const AVCodec *enc = avcodec_find_encoder(AV_CODEC_ID_AC3);
  if (!enc) return AVERROR_ENCODER_NOT_FOUND;
  AVStream *as = c->in->fmt->streams[c->aidx];
  c->aenc = avcodec_alloc_context3(enc);
  if (!c->aenc) return AVERROR(ENOMEM);
  int rate = as->codecpar->sample_rate;
  if (rate != 48000 && rate != 44100 && rate != 32000) rate = 48000;
  c->aenc->sample_rate = rate;
  c->aenc->sample_fmt = AV_SAMPLE_FMT_FLTP;
  if (c->ac3_channels >= 6) av_channel_layout_from_mask(&c->aenc->ch_layout, AV_CH_LAYOUT_5POINT1);
  else if (c->ac3_channels == 1) av_channel_layout_from_mask(&c->aenc->ch_layout, AV_CH_LAYOUT_MONO);
  else av_channel_layout_from_mask(&c->aenc->ch_layout, AV_CH_LAYOUT_STEREO);
  c->aenc->bit_rate = c->ac3_bitrate;
  c->aenc->time_base = (AVRational){1, rate};
  return avcodec_open2(c->aenc, enc, NULL);
}

static int open_decoder(conv *c) {
  AVStream *as = c->in->fmt->streams[c->aidx];
  const AVCodec *dec = avcodec_find_decoder(as->codecpar->codec_id);
  if (!dec) return AVERROR_DECODER_NOT_FOUND;
  c->adec = avcodec_alloc_context3(dec);
  if (!c->adec) return AVERROR(ENOMEM);
  int r = avcodec_parameters_to_context(c->adec, as->codecpar);
  if (r < 0) return r;
  c->adec->pkt_timebase = as->time_base;
  AVDictionary *o = NULL;
  if (as->codecpar->codec_id == AV_CODEC_ID_DTS) av_dict_set(&o, "core_only", "1", 0);
  if (as->codecpar->codec_id == AV_CODEC_ID_TRUEHD || as->codecpar->codec_id == AV_CODEC_ID_MLP) av_dict_set(&o, "downmix", "5.1(side)", 0);
  r = avcodec_open2(c->adec, dec, &o);
  av_dict_free(&o);
  return r;
}

static int encode_fifo(conv *c, int drain, int64_t end_us, int *done) {
  int fs = c->aenc->frame_size > 0 ? c->aenc->frame_size : 1536;
  for (;;) {
    int have = av_audio_fifo_size(c->fifo);
    if (have <= 0 || (have < fs && !drain)) break;
    AVFrame *fr = av_frame_alloc();
    if (!fr) return AVERROR(ENOMEM);
    fr->nb_samples = fs;
    fr->format = c->aenc->sample_fmt;
    fr->sample_rate = c->aenc->sample_rate;
    av_channel_layout_copy(&fr->ch_layout, &c->aenc->ch_layout);
    int r = av_frame_get_buffer(fr, 0);
    if (r < 0) {
      av_frame_free(&fr);
      return r;
    }
    av_samples_set_silence(fr->data, 0, fs, c->aenc->ch_layout.nb_channels, c->aenc->sample_fmt);
    av_audio_fifo_read(c->fifo, (void **)fr->data, have < fs ? have : fs);
    fr->pts = c->grid;
    c->grid += fs;
    r = avcodec_send_frame(c->aenc, fr);
    av_frame_free(&fr);
    if (r < 0) return r;
    AVPacket *pkt = av_packet_alloc();
    if (!pkt) return AVERROR(ENOMEM);
    while ((r = avcodec_receive_packet(c->aenc, pkt)) >= 0) {
      pkt->stream_index = c->aidx;
      int64_t t = av_rescale_q(pkt->pts, c->aenc->time_base, AV_TIME_BASE_Q) - c->origin_us;
      if (*done || (end_us != INT64_MAX && t >= end_us)) {
        *done = 1;
        r = carry_push(c, pkt, 1);
      } else {
        r = write_audio_out(c, pkt, c->aenc->time_base);
      }
      av_packet_unref(pkt);
      if (r < 0) break;
    }
    av_packet_free(&pkt);
    if (r < 0 && r != AVERROR(EAGAIN)) return r;
  }
  return 0;
}

static int resample_into_fifo(conv *c, AVFrame *f, int skip) {
  if (!c->swr || c->swr_in_fmt != f->format || c->swr_in_rate != f->sample_rate || av_channel_layout_compare(&c->swr_in_layout, &f->ch_layout)) {
    swr_free(&c->swr);
    int r = swr_alloc_set_opts2(&c->swr, &c->aenc->ch_layout, c->aenc->sample_fmt, c->aenc->sample_rate, &f->ch_layout, (enum AVSampleFormat)f->format,
                                f->sample_rate, 0, NULL);
    if (r < 0) return r;
    r = swr_init(c->swr);
    if (r < 0) return r;
    av_channel_layout_uninit(&c->swr_in_layout);
    av_channel_layout_copy(&c->swr_in_layout, &f->ch_layout);
    c->swr_in_fmt = f->format;
    c->swr_in_rate = f->sample_rate;
  }
  int outn = swr_get_out_samples(c->swr, f->nb_samples);
  if (outn <= 0) return 0;
  uint8_t **out = NULL;
  int r = av_samples_alloc_array_and_samples(&out, NULL, c->aenc->ch_layout.nb_channels, outn, c->aenc->sample_fmt, 0);
  if (r < 0) return r;
  int got = swr_convert(c->swr, out, outn, (const uint8_t **)f->extended_data, f->nb_samples);
  if (got > skip) {
    if (skip > 0) {
      int bps = av_get_bytes_per_sample(c->aenc->sample_fmt);
      for (int ch = 0; ch < c->aenc->ch_layout.nb_channels; ch++) memmove(out[ch], out[ch] + (size_t)skip * bps, (size_t)(got - skip) * bps);
    }
    r = av_audio_fifo_write(c->fifo, (void **)out, got - skip);
  } else {
    r = got < 0 ? got : 0;
  }
  av_freep(&out[0]);
  av_freep(&out);
  return r < 0 ? r : 0;
}

static int audio_transcode(conv *c, AVPacket *pkt, int64_t end_us, int *done) {
  int r = avcodec_send_packet(c->adec, pkt);
  if (r < 0 && r != AVERROR(EAGAIN) && r != AVERROR_INVALIDDATA) return r;
  if (r == AVERROR_INVALIDDATA) return 0;
  AVFrame *f = av_frame_alloc();
  if (!f) return AVERROR(ENOMEM);
  AVStream *as = c->in->fmt->streams[c->aidx];
  while ((r = avcodec_receive_frame(c->adec, f)) >= 0) {
    int64_t ts = f->best_effort_timestamp != AV_NOPTS_VALUE ? f->best_effort_timestamp : f->pts;
    int64_t start_us = us_of(c, c->aidx, ts);
    int64_t len_us = (int64_t)f->nb_samples * AV_TIME_BASE / (f->sample_rate > 0 ? f->sample_rate : 48000);
    int skip = 0;
    if (start_us != AV_NOPTS_VALUE && c->audio_from_us != INT64_MIN) {
      if (start_us + len_us <= c->audio_from_us) {
        av_frame_unref(f);
        continue;
      }
      if (start_us < c->audio_from_us) {
        skip = (int)av_rescale(c->audio_from_us - start_us, c->aenc->sample_rate, AV_TIME_BASE);
        start_us = c->audio_from_us;
      }
    }
    if (start_us != AV_NOPTS_VALUE) {
      int64_t at = av_rescale(start_us + c->origin_us, c->aenc->sample_rate, AV_TIME_BASE);
      int64_t expect = c->grid + av_audio_fifo_size(c->fifo);
      if (c->grid < 0 || llabs(at - expect) > av_rescale(GRID_JUMP_US, c->aenc->sample_rate, AV_TIME_BASE)) {
        if (c->grid >= 0) vlog("%s: the sound jumped %lld ms: its clock restarts", c->id, (long long)((at - expect) * 1000 / c->aenc->sample_rate));
        av_audio_fifo_reset(c->fifo);
        c->grid = at;
      }
    }
    (void)as;
    r = resample_into_fifo(c, f, skip);
    av_frame_unref(f);
    if (r < 0) break;
    r = encode_fifo(c, 0, end_us, done);
    if (r < 0) break;
  }
  av_frame_free(&f);
  return r == AVERROR(EAGAIN) || r == AVERROR_EOF ? 0 : r;
}

static int audio_flush_all(conv *c, int64_t end_us, int *done) {
  if (!c->ac3) return 0;
  int r = audio_transcode(c, NULL, end_us, done);
  if (r < 0) return r;
  r = encode_fifo(c, 1, end_us, done);
  if (r < 0) return r;
  r = avcodec_send_frame(c->aenc, NULL);
  if (r < 0 && r != AVERROR_EOF) return r;
  AVPacket *pkt = av_packet_alloc();
  if (!pkt) return AVERROR(ENOMEM);
  while (avcodec_receive_packet(c->aenc, pkt) >= 0) {
    r = write_audio_out(c, pkt, c->aenc->time_base);
    av_packet_unref(pkt);
    if (r < 0) break;
  }
  av_packet_free(&pkt);
  return r < 0 ? r : 0;
}

static sub_track *sub_for(conv *c, int stream) {
  for (int i = 0; i < c->nsubs; i++)
    if (c->subs[i].stream == stream) return &c->subs[i];
  return NULL;
}

static void cue_free(sub_cue *q) {
  free(q->text);
  free(q->png);
}

static int cue_place(sub_track *t, int64_t start, const char *text) {
  int lo = 0, hi = t->n;
  while (lo < hi) {
    int m = (lo + hi) / 2;
    if (t->cues[m].start_ms < start) lo = m + 1;
    else hi = m;
  }
  for (int i = lo; i < t->n && t->cues[i].start_ms == start; i++) {
    if (!text || (t->cues[i].text && !strcmp(t->cues[i].text, text)) || (!t->cues[i].text && !text)) return -1;
  }
  return lo;
}

static sub_cue *cue_insert(sub_track *t, int at) {
  if (t->n == t->cap) {
    int cap = t->cap ? t->cap * 2 : 256;
    sub_cue *q = realloc(t->cues, sizeof *q * (size_t)cap);
    if (!q) return NULL;
    t->cues = q;
    t->cap = cap;
  }
  memmove(t->cues + at + 1, t->cues + at, sizeof *t->cues * (size_t)(t->n - at));
  t->n++;
  memset(&t->cues[at], 0, sizeof t->cues[at]);
  return &t->cues[at];
}

static size_t bitmap_bytes(conv *c) {
  size_t s = 0;
  for (int i = 0; i < c->nsubs; i++)
    for (int j = 0; j < c->subs[i].n; j++) s += c->subs[i].cues[j].png_len;
  return s;
}

static void trim_bitmaps(conv *c, int64_t now_ms) {
  size_t have = bitmap_bytes(c);
  while (have > BITMAP_BYTES) {
    sub_track *bt = NULL;
    int bi = -1;
    int64_t far = -1;
    for (int i = 0; i < c->nsubs; i++) {
      sub_track *t = &c->subs[i];
      if (!t->bitmap) continue;
      for (int j = 0; j < t->n; j++) {
        if (!t->cues[j].png) continue;
        int64_t d = llabs(t->cues[j].start_ms - now_ms);
        if (d > far) far = d, bt = t, bi = j;
      }
    }
    if (!bt) break;
    have -= bt->cues[bi].png_len;
    cue_free(&bt->cues[bi]);
    memmove(bt->cues + bi, bt->cues + bi + 1, sizeof *bt->cues * (size_t)(bt->n - bi - 1));
    bt->n--;
  }
}

static void subtitle_text(conv *c, sub_track *t, AVPacket *pkt) {
  AVStream *st = c->in->fmt->streams[t->stream];
  if (pkt->pts == AV_NOPTS_VALUE || pkt->size <= 0) return;
  int64_t start = us_of(c, t->stream, pkt->pts) / 1000;
  int64_t end = pkt->duration > 0 ? start + av_rescale_q(pkt->duration, st->time_base, (AVRational){1, 1000}) : -1;
  const char *data = (const char *)pkt->data;
  int len = pkt->size;
  if (t->codec == AV_CODEC_ID_MOV_TEXT) {
    if (len < 2) return;
    int l = pkt->data[0] << 8 | pkt->data[1];
    data += 2;
    len = l < len - 2 ? l : len - 2;
  }
  char *text = malloc((size_t)len + 1);
  if (!text) return;
  memcpy(text, data, (size_t)len);
  text[len] = 0;
  pthread_mutex_lock(&c->lock);
  int at = cue_place(t, start, text);
  sub_cue *q = at >= 0 ? cue_insert(t, at) : NULL;
  if (q) {
    q->start_ms = start;
    q->end_ms = end;
    q->text = text;
    text = NULL;
    c->sub_lines++;
  }
  pthread_mutex_unlock(&c->lock);
  free(text);
}

static void subtitle_bitmap(conv *c, sub_track *t, AVPacket *pkt) {
  if (!t->dec || pkt->pts == AV_NOPTS_VALUE) return;
  AVSubtitle sub;
  int got = 0;
  if (avcodec_decode_subtitle2(t->dec, &sub, &got, pkt) < 0 || !got) return;
  int64_t at = us_of(c, t->stream, pkt->pts) / 1000;
  int64_t start = at + sub.start_display_time;
  int64_t end = sub.end_display_time > sub.start_display_time && sub.end_display_time != UINT32_MAX ? at + sub.end_display_time : -1;
  int x0 = INT32_MAX, y0 = INT32_MAX, x1 = 0, y1 = 0;
  for (unsigned i = 0; i < sub.num_rects; i++) {
    AVSubtitleRect *r = sub.rects[i];
    if (r->type != SUBTITLE_BITMAP || r->w <= 0 || r->h <= 0) continue;
    if (r->x < x0) x0 = r->x;
    if (r->y < y0) y0 = r->y;
    if (r->x + r->w > x1) x1 = r->x + r->w;
    if (r->y + r->h > y1) y1 = r->y + r->h;
  }
  pthread_mutex_lock(&c->lock);
  for (int i = t->n - 1; i >= 0; i--) {
    if (t->cues[i].start_ms < start) {
      if (t->cues[i].end_ms < 0 || t->cues[i].end_ms > start) t->cues[i].end_ms = start;
      break;
    }
  }
  pthread_mutex_unlock(&c->lock);
  if (x1 <= x0 || y1 <= y0) {
    avsubtitle_free(&sub);
    return;
  }
  int w = x1 - x0, h = y1 - y0;
  uint8_t *rgba = calloc((size_t)w * h, 4);
  if (!rgba) {
    avsubtitle_free(&sub);
    return;
  }
  for (unsigned i = 0; i < sub.num_rects; i++) {
    AVSubtitleRect *r = sub.rects[i];
    if (r->type != SUBTITLE_BITMAP || r->w <= 0 || r->h <= 0 || !r->data[0] || !r->data[1]) continue;
    const uint32_t *pal = (const uint32_t *)r->data[1];
    for (int y = 0; y < r->h; y++) {
      const uint8_t *src = r->data[0] + (size_t)y * r->linesize[0];
      uint8_t *dst = rgba + ((size_t)(r->y - y0 + y) * w + (r->x - x0)) * 4;
      for (int x = 0; x < r->w; x++) {
        uint32_t p = pal[src[x]];
        dst[x * 4 + 0] = (uint8_t)(p >> 16);
        dst[x * 4 + 1] = (uint8_t)(p >> 8);
        dst[x * 4 + 2] = (uint8_t)p;
        dst[x * 4 + 3] = (uint8_t)(p >> 24);
      }
    }
  }
  size_t png_len = 0;
  uint8_t *png = png_rgba(rgba, w, h, w * 4, &png_len);
  free(rgba);
  int fw = t->dec->width > 0 ? t->dec->width : c->in->fmt->streams[c->vidx]->codecpar->width;
  int fh = t->dec->height > 0 ? t->dec->height : c->in->fmt->streams[c->vidx]->codecpar->height;
  avsubtitle_free(&sub);
  if (!png) return;
  pthread_mutex_lock(&c->lock);
  int place = cue_place(t, start, NULL);
  sub_cue *q = place >= 0 ? cue_insert(t, place) : NULL;
  if (q) {
    q->start_ms = start;
    q->end_ms = end;
    q->png = png;
    q->png_len = png_len;
    q->x = x0;
    q->y = y0;
    q->w = w;
    q->h = h;
    q->frame_w = fw;
    q->frame_h = fh;
    png = NULL;
    c->sub_lines++;
    trim_bitmaps(c, start);
  }
  pthread_mutex_unlock(&c->lock);
  free(png);
}

static void subtitle_packet(conv *c, AVPacket *pkt) {
  sub_track *t = sub_for(c, pkt->stream_index);
  if (!t) return;
  if (t->bitmap) subtitle_bitmap(c, t, pkt);
  else subtitle_text(c, t, pkt);
}

static void reset_run(conv *c) {
  close_muxer(c);
  carry_clear(c);
  for (int i = 0; i < c->nvwin; i++) av_packet_free(&c->vwin[i]);
  c->nvwin = 0;
  c->last_dts = AV_NOPTS_VALUE;
  if (c->bsf) av_bsf_flush(c->bsf);
  if (c->adec) avcodec_flush_buffers(c->adec);
  if (c->fifo) av_audio_fifo_reset(c->fifo);
  c->grid = -1;
  c->eof = 0;
  c->pos = -1;
  for (int i = 0; i < c->nsubs; i++)
    if (c->subs[i].dec) avcodec_flush_buffers(c->subs[i].dec);
}

static int seek_unindexed(conv *c, int n) {
  AVFormatContext *f = c->in->fmt;
  int64_t size = http_src_size(c->in->src);
  if (size <= 0 || c->duration <= 0) return av_seek_frame(f, c->vidx, c->bound_ts[n], AVSEEK_FLAG_BACKWARD);
  double back = 6.0;
  for (int tries = 0; tries < 4; tries++, back *= 2) {
    double at = c->bound_us[n] / (double)AV_TIME_BASE - back;
    if (at <= 0) break;
    int64_t pos = (int64_t)((double)size * (at / c->duration));
    int r = av_seek_frame(f, -1, pos, AVSEEK_FLAG_BYTE);
    if (r < 0) return r;
    carry_clear(c);
    AVPacket *pkt = av_packet_alloc();
    if (!pkt) return AVERROR(ENOMEM);
    int64_t first_v = AV_NOPTS_VALUE;
    for (int k = 0; k < 4096 && r >= 0; k++) {
      r = av_read_frame(f, pkt);
      if (r < 0) break;
      int video = pkt->stream_index == c->vidx;
      int64_t t = pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts;
      r = carry_push(c, pkt, 0);
      av_packet_unref(pkt);
      if (video && t != AV_NOPTS_VALUE) {
        first_v = t;
        break;
      }
      if (c->carry_bytes > CARRY_BYTES) break;
    }
    av_packet_free(&pkt);
    if (r < 0 && r != AVERROR_EOF) return r;
    if (first_v != AV_NOPTS_VALUE && first_v <= c->bound_ts[n]) {
      vlog("%s: segment %d sought by bytes (%.1f s early, at %lld of %lld)", c->id, n, back, (long long)pos, (long long)size);
      return 0;
    }
  }
  carry_clear(c);
  return av_seek_frame(f, c->vidx, c->bound_ts[n], AVSEEK_FLAG_BACKWARD);
}

static int fresh(conv *c, int n) {
  reset_run(c);
  if (c->ac3) {
    int r = open_encoder(c);
    if (r < 0) return r;
  }
  c->in->jump = 0;
  AVStream *vs = c->in->fmt->streams[c->vidx];
  int64_t target = n == 0 ? (vs->start_time != AV_NOPTS_VALUE ? vs->start_time : 0) : c->bound_ts[n];
  int r = !c->indexed && n > 0 ? seek_unindexed(c, n) : av_seek_frame(c->in->fmt, c->vidx, target, AVSEEK_FLAG_BACKWARD);
  if (r < 0 && n > 0) return r;
  r = open_muxer(c);
  if (r < 0) return r;
  c->waiting_key = n > 0;
  c->audio_from_us = n > 0 ? c->bound_us[n] : INT64_MIN;
  c->pos = n;
  vlog("%s: a run from segment %d (%.3f s)", c->id, n, c->bound_us[n] / (double)AV_TIME_BASE);
  pthread_mutex_lock(&c->lock);
  c->seeks++;
  pthread_mutex_unlock(&c->lock);
  return 0;
}

static int next_packet(conv *c, qitem **pending, AVPacket *pkt, int *encoded) {
  *encoded = 0;
  if (*pending) {
    qitem *q = *pending;
    *pending = q->next;
    av_packet_move_ref(pkt, q->pkt);
    *encoded = q->encoded;
    av_packet_free(&q->pkt);
    free(q);
    return 0;
  }
  if (c->eof) return AVERROR_EOF;
  return av_read_frame(c->in->fmt, pkt);
}

static int make_segment(conv *c, int n, segbuf **out) {
  *out = NULL;
  int r;
  if (c->pos != n || !c->oc) {
    r = fresh(c, n);
    if (r < 0) {
      if (c->in->stop) return STOPPED;
      if (c->in->jump) return JUMPED;
      char e[128];
      av_strerror(r, e, sizeof e);
      set_failure(c, "could not start segment %d: %s", n, e);
      return FAILED;
    }
  } else {
    av_opt_set(c->oc->priv_data, "mpegts_flags", "+resend_headers", 0);
  }
  c->cur = segbuf_new();
  if (!c->cur) return FAILED;
  int last = n + 1 >= c->nseg;
  int64_t end_ts = last ? INT64_MAX : c->bound_ts[n + 1];
  int64_t end_us = last ? INT64_MAX : c->bound_us[n + 1];
  int vdone = 0, adone = c->aidx < 0;
  AVPacket *pkt = av_packet_alloc();
  if (!pkt) return FAILED;
  int result = MADE;
  qitem *pending = c->carry;
  c->carry = c->carry_tail = NULL;
  c->carry_bytes = 0;
  int64_t began = now_ms(), told = began, pkts = 0, last_v = AV_NOPTS_VALUE, last_a = AV_NOPTS_VALUE;
  int broken = 0;
  for (;;) {
    int encoded = 0;
    if (now_ms() - told > 5000) {
      told = now_ms();
      vlog("%s: segment %d after %lld ms: %lld packets, video at %lld (done %d), sound at %lld (done %d), %zu bytes carried, %lld read, %zu out", c->id, n,
           (long long)(told - began), (long long)pkts, (long long)last_v, vdone, (long long)last_a, adone, c->carry_bytes, (long long)http_src_bytes(c->in->src),
           c->cur ? c->cur->len : 0);
    }
    r = next_packet(c, &pending, pkt, &encoded);
    if (r >= 0) pkts++;
    if (r == AVERROR_EOF) {
      c->eof = 1;
      vdone = adone = 1;
      break;
    }
    if (r < 0) {
      if (c->in->stop) result = STOPPED;
      else if (c->in->jump) result = JUMPED;
      else {
        char e[128];
        av_strerror(r, e, sizeof e);
        set_failure(c, "reading for segment %d: %s%s%s", n, e, http_src_error(c->in->src)[0] ? " · " : "", http_src_error(c->in->src));
        result = FAILED;
      }
      break;
    }
    int s = encoded ? c->aidx : pkt->stream_index;
    if (s == c->vidx) {
      int64_t t = c->by_dts ? (pkt->dts != AV_NOPTS_VALUE ? pkt->dts : pkt->pts) : (pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts);
      int key = pkt->flags & AV_PKT_FLAG_KEY;
      last_v = t;
      if (c->waiting_key) {
        if (!key || t == AV_NOPTS_VALUE || t < c->bound_ts[n]) {
          av_packet_unref(pkt);
          continue;
        }
        c->waiting_key = 0;
      }
      if (vdone || (key && t != AV_NOPTS_VALUE && t >= end_ts)) {
        vdone = 1;
        r = carry_push(c, pkt, 0);
      } else {
        r = video_packet(c, pkt);
      }
    } else if (s == c->aidx) {
      last_a = pkt->pts;
      if (encoded) {
        int64_t t = av_rescale_q(pkt->pts, c->aenc->time_base, AV_TIME_BASE_Q) - c->origin_us;
        if (adone || (end_us != INT64_MAX && t >= end_us)) {
          adone = 1;
          r = carry_push(c, pkt, 1);
        } else {
          r = write_audio_out(c, pkt, c->aenc->time_base);
        }
      } else if (c->ac3) {
        if (adone) r = carry_push(c, pkt, 0);
        else r = audio_transcode(c, pkt, end_us, &adone);
      } else {
        int64_t t = us_of(c, s, pkt->pts != AV_NOPTS_VALUE ? pkt->pts : pkt->dts);
        if (c->audio_from_us != INT64_MIN && t != AV_NOPTS_VALUE && t < c->audio_from_us) {
          av_packet_unref(pkt);
          continue;
        }
        if (adone || (end_us != INT64_MAX && t != AV_NOPTS_VALUE && t >= end_us)) {
          adone = 1;
          r = carry_push(c, pkt, 0);
        } else {
          r = write_audio_out(c, pkt, c->in->fmt->streams[s]->time_base);
        }
      }
    } else {
      if (!encoded) subtitle_packet(c, pkt);
      r = 0;
    }
    av_packet_unref(pkt);
    if (r == AVERROR_INVALIDDATA && broken < 64) {
      if (!broken++) vlog("%s: segment %d: a broken packet of stream %d left out", c->id, n, s);
      r = 0;
    }
    if (r < 0) {
      char e[128];
      av_strerror(r, e, sizeof e);
      set_failure(c, "segment %d: %s", n, e);
      result = FAILED;
      break;
    }
    if (vdone && adone) break;
    if (c->carry_bytes > CARRY_BYTES) {
      vlog("%s: segment %d ends early (%zu bytes waiting for the next)", c->id, n, c->carry_bytes);
      break;
    }
    if (c->in->stop) {
      result = STOPPED;
      break;
    }
    if (c->in->jump) {
      result = JUMPED;
      break;
    }
  }
  av_packet_free(&pkt);
  if (pending) {
    if (result == MADE) {
      size_t bytes = 0;
      qitem *last = pending;
      for (qitem *q = pending; q; q = q->next) {
        bytes += (size_t)q->pkt->size;
        last = q;
      }
      if (c->carry_tail) c->carry_tail->next = pending;
      else c->carry = pending;
      c->carry_tail = last;
      c->carry_bytes += bytes;
    } else {
      qitems_free(pending);
    }
    pending = NULL;
  }
  if (result == MADE) {
    r = emit_video(c, c->nvwin);
    if (r >= 0 && c->eof) {
      int d = 0;
      r = audio_flush_all(c, INT64_MAX, &d);
    }
    if (r >= 0) r = av_interleaved_write_frame(c->oc, NULL);
    if (r >= 0) r = av_write_frame(c->oc, NULL);
    avio_flush(c->oc->pb);
    if (r < 0) {
      char e[128];
      av_strerror(r, e, sizeof e);
      set_failure(c, "finishing segment %d: %s", n, e);
      result = FAILED;
    }
  }
  if (result != MADE) {
    segbuf_put(c->cur);
    c->cur = NULL;
    reset_run(c);
    return result;
  }
  if (!c->tables_len && c->cur->len >= 188) {
    size_t k = 0;
    while (k + 188 <= c->cur->len && k < sizeof c->tables && c->cur->data[k] == 0x47) {
      int pid = (c->cur->data[k + 1] & 0x1F) << 8 | c->cur->data[k + 2];
      if (pid != 0x0000 && pid != 0x0011 && pid != 0x1000) break;
      k += 188;
    }
    memcpy(c->tables, c->cur->data, k);
    c->tables_len = k;
  }
  if (c->cur->len == 0 && c->tables_len) {
    out_write(c, c->tables, (int)c->tables_len);
    vlog("%s: segment %d had nothing in it: sent as the stream's tables", c->id, n);
  }
  *out = c->cur;
  c->cur = NULL;
  c->pos = c->eof ? -1 : n + 1;
  if (c->eof) reset_run(c);
  return MADE;
}

static int cached(conv *c, int n) {
  for (int i = 0; i < c->ncache; i++)
    if (c->cache[i].n == n) return i;
  return -1;
}

static void evict(conv *c, int i) {
  c->cache_bytes -= c->cache[i].b->len;
  segbuf_put(c->cache[i].b);
  c->cache[i] = c->cache[--c->ncache];
}

static void store(conv *c, int n, segbuf *b) {
  for (int i = c->ncache - 1; i >= 0; i--)
    if (c->cache[i].n < c->want - 1 || c->cache[i].n > c->want + AHEAD + 1) evict(c, i);
  while (c->ncache >= CACHE_MAX) {
    int far = 0;
    for (int i = 1; i < c->ncache; i++)
      if (abs(c->cache[i].n - c->want) > abs(c->cache[far].n - c->want)) far = i;
    evict(c, far);
  }
  c->cache[c->ncache].n = n;
  c->cache[c->ncache].b = b;
  c->ncache++;
  c->cache_bytes += b->len;
}

static int pick(conv *c) {
  if (c->want < 0) return -1;
  if (c->want < c->nseg && cached(c, c->want) < 0 && c->fail_n != c->want) return c->want;
  for (int k = c->want + 1; k <= c->want + AHEAD && k < c->nseg; k++) {
    if (cached(c, k) >= 0) continue;
    if (c->fail_n == k) return -1;
    return c->cache_bytes < CACHE_BYTES ? k : -1;
  }
  return -1;
}

static void *producer(void *arg) {
  conv *c = arg;
  pthread_mutex_lock(&c->lock);
  for (;;) {
    int n;
    while (!c->closing && (n = pick(c)) < 0) pthread_cond_wait(&c->cond, &c->lock);
    if (c->closing) break;
    c->making = n;
    pthread_mutex_unlock(&c->lock);
    segbuf *b = NULL;
    int64_t t0 = now_ms();
    int r = make_segment(c, n, &b);
    pthread_mutex_lock(&c->lock);
    c->making = -1;
    if (r == MADE) {
      store(c, n, b);
      c->produced++;
      c->bytes_out += (int64_t)b->len;
      if (now_ms() - t0 > 4000) vlog("%s: segment %d took %lld ms", c->id, n, (long long)(now_ms() - t0));
    } else if (r == FAILED) {
      c->fail_n = n;
    } else if (r == STOPPED) {
      break;
    }
    pthread_cond_broadcast(&c->cond);
  }
  pthread_cond_broadcast(&c->cond);
  pthread_mutex_unlock(&c->lock);
  return NULL;
}

segbuf *conv_segment(conv *c, int n, int timeout_ms, char *why, size_t whylen) {
  if (n < 0 || n >= c->nseg) {
    snprintf(why, whylen, "no segment %d", n);
    return NULL;
  }
  int64_t until = now_ms() + timeout_ms;
  pthread_mutex_lock(&c->lock);
  c->asked_ms = now_ms();
  if (c->want != n) {
    c->want = n;
    if (c->fail_n != n) c->fail_n = -1;
    if (c->making >= 0 && cached(c, n) < 0 && !(c->making == n || (c->making < n && n - c->making <= AHEAD))) c->in->jump = 1;
  } else if (c->fail_n == n) {
    c->fail_n = -1;
  }
  pthread_cond_broadcast(&c->cond);
  segbuf *b = NULL;
  for (;;) {
    int i = cached(c, n);
    if (i >= 0) {
      b = c->cache[i].b;
      b->refs++;
      break;
    }
    if (c->closing) {
      snprintf(why, whylen, "closed");
      break;
    }
    if (c->fail_n == n) {
      snprintf(why, whylen, "%s", c->error[0] ? c->error : "could not be made");
      break;
    }
    int64_t left = until - now_ms();
    if (left <= 0) {
      snprintf(why, whylen, "not made in %d s", timeout_ms / 1000);
      vlog("%s: segment %d not made in %d s (making %d, run at %d, %d cached, failed %d, %lld made)", c->id, n, timeout_ms / 1000, c->making, c->pos, c->ncache, c->fail_n,
           (long long)c->produced);
      break;
    }
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    int64_t wait = left > 1000 ? 1000 : left;
    ts.tv_sec += wait / 1000;
    ts.tv_nsec += (wait % 1000) * 1000000;
    if (ts.tv_nsec >= 1000000000) {
      ts.tv_sec++;
      ts.tv_nsec -= 1000000000;
    }
    pthread_cond_timedwait(&c->cond, &c->lock, &ts);
  }
  pthread_mutex_unlock(&c->lock);
  return b;
}

void conv_segment_done(conv *c, segbuf *b) {
  pthread_mutex_lock(&c->lock);
  segbuf_put(b);
  pthread_mutex_unlock(&c->lock);
}

static void conv_destroy(conv *c) {
  reset_run(c);
  av_bsf_free(&c->bsf);
  avcodec_free_context(&c->adec);
  avcodec_free_context(&c->aenc);
  swr_free(&c->swr);
  av_channel_layout_uninit(&c->swr_in_layout);
  if (c->fifo) av_audio_fifo_free(c->fifo);
  for (int i = 0; i < c->ncache; i++) segbuf_put(c->cache[i].b);
  for (int i = 0; i < c->nsubs; i++) {
    for (int j = 0; j < c->subs[i].n; j++) cue_free(&c->subs[i].cues[j]);
    free(c->subs[i].cues);
    free(c->subs[i].header);
    avcodec_free_context(&c->subs[i].dec);
  }
  free(c->subs);
  free(c->bound_ts);
  free(c->bound_us);
  input_close(c->in);
  pthread_mutex_destroy(&c->lock);
  pthread_cond_destroy(&c->cond);
  free(c);
}

void conv_ref(conv *c) {
  pthread_mutex_lock(&c->lock);
  c->refs++;
  pthread_mutex_unlock(&c->lock);
}

void conv_unref(conv *c) {
  pthread_mutex_lock(&c->lock);
  int left = --c->refs;
  if (left == 0) {
    c->closing = 1;
    c->in->stop = 1;
    pthread_cond_broadcast(&c->cond);
  }
  pthread_mutex_unlock(&c->lock);
  if (left == 0) {
    if (c->thread_started) pthread_join(c->thread, NULL);
    conv_destroy(c);
  }
}

void conv_close(conv *c) {
  pthread_mutex_lock(&c->lock);
  c->closing = 1;
  c->in->stop = 1;
  pthread_cond_broadcast(&c->cond);
  pthread_mutex_unlock(&c->lock);
  conv_unref(c);
}

static const char *codec_label(enum AVCodecID id) {
  switch (id) {
    case AV_CODEC_ID_DTS: return "DTS";
    case AV_CODEC_ID_TRUEHD: return "TrueHD";
    case AV_CODEC_ID_MLP: return "MLP";
    case AV_CODEC_ID_AC3: return "Dolby Digital";
    case AV_CODEC_ID_EAC3: return "Dolby Digital Plus";
    case AV_CODEC_ID_AAC: return "AAC";
    case AV_CODEC_ID_FLAC: return "FLAC";
    case AV_CODEC_ID_OPUS: return "Opus";
    case AV_CODEC_ID_VORBIS: return "Vorbis";
    case AV_CODEC_ID_MP3: return "MP3";
    case AV_CODEC_ID_HEVC: return "HEVC";
    case AV_CODEC_ID_H264: return "H.264";
    default: return avcodec_get_name(id);
  }
}

conv *conv_open(const char *id, const char *url, const jv *plan, char **err) {
  *err = NULL;
  conv *c = calloc(1, sizeof *c);
  if (!c) {
    *err = json_error("out of memory");
    return NULL;
  }
  snprintf(c->id, sizeof c->id, "%s", id);
  c->refs = 1;
  c->want = -1;
  c->making = -1;
  c->fail_n = -1;
  c->pos = -1;
  c->grid = -1;
  c->last_dts = AV_NOPTS_VALUE;
  pthread_mutex_init(&c->lock, NULL);
  pthread_cond_init(&c->cond, NULL);

  sbuf hdr;
  sb_init(&hdr);
  const jv *h = jv_get(plan, "headers");
  if (h && h->type == JV_OBJ)
    for (const jv *e = h->child; e; e = e->next)
      if (e->type == JV_STR && e->key && !strpbrk(e->key, "\r\n:") && !strpbrk(e->str, "\r\n")) sb_printf(&hdr, "%s: %s\r\n", e->key, e->str);
  char errbuf[256] = "";
  c->in = input_open(url, hdr.s ? hdr.s : "", jv_str(plan, "name", ""), (int)jv_num(plan, "timeout_ms", 30000), errbuf, sizeof errbuf);
  sb_free(&hdr);
  if (!c->in) {
    *err = json_error("could not open the film: %s", errbuf);
    goto fail;
  }
  AVFormatContext *f = c->in->fmt;
  c->origin_us = f->start_time != AV_NOPTS_VALUE ? f->start_time : 0;
  c->vidx = (int)jv_num(plan, "video", -1);
  c->aidx = (int)jv_num(plan, "audio", -1);
  if (c->vidx < 0 || c->vidx >= (int)f->nb_streams || f->streams[c->vidx]->codecpar->codec_type != AVMEDIA_TYPE_VIDEO) {
    *err = json_error("no video stream %d", c->vidx);
    goto fail;
  }
  if (c->aidx >= (int)f->nb_streams || (c->aidx >= 0 && f->streams[c->aidx]->codecpar->codec_type != AVMEDIA_TYPE_AUDIO)) {
    *err = json_error("no audio stream %d", c->aidx);
    goto fail;
  }
  for (unsigned i = 0; i < f->nb_streams; i++) f->streams[i]->discard = AVDISCARD_ALL;
  f->streams[c->vidx]->discard = AVDISCARD_DEFAULT;
  if (c->aidx >= 0) f->streams[c->aidx]->discard = AVDISCARD_DEFAULT;

  AVStream *vs = f->streams[c->vidx];
  AVRational fr = vs->avg_frame_rate.num ? vs->avg_frame_rate : vs->r_frame_rate;
  c->frame_dur = fr.num && fr.den ? av_rescale_q(1, av_inv_q(fr), vs->time_base) : av_rescale_q(40000, AV_TIME_BASE_Q, vs->time_base);
  if (c->frame_dur < 1) c->frame_dur = 1;

  enum AVCodecID vc = vs->codecpar->codec_id;
  c->strip_dovi = jv_bool(plan, "strip_dovi", 1) && vc == AV_CODEC_ID_HEVC;
  if ((vc == AV_CODEC_ID_H264 || vc == AV_CODEC_ID_HEVC) && vs->codecpar->extradata_size > 0 && vs->codecpar->extradata[0] == 1) {
    const AVBitStreamFilter *bf = av_bsf_get_by_name(vc == AV_CODEC_ID_H264 ? "h264_mp4toannexb" : "hevc_mp4toannexb");
    if (!bf || av_bsf_alloc(bf, &c->bsf) < 0) {
      *err = json_error("no %s filter in this build", vc == AV_CODEC_ID_H264 ? "h264_mp4toannexb" : "hevc_mp4toannexb");
      goto fail;
    }
    avcodec_parameters_copy(c->bsf->par_in, vs->codecpar);
    c->bsf->time_base_in = vs->time_base;
    if (av_bsf_init(c->bsf) < 0) {
      *err = json_error("could not set up the picture's filter");
      goto fail;
    }
  } else if (vc != AV_CODEC_ID_H264 && vc != AV_CODEC_ID_HEVC && vc != AV_CODEC_ID_MPEG2VIDEO && vc != AV_CODEC_ID_VC1) {
    *err = json_error("%s pictures don't go in MPEG-TS", avcodec_get_name(vc));
    goto fail;
  }
  {
    int profile, level, depth;
    media_video_info(vs->codecpar, &profile, &level, &depth);
    snprintf(c->video_desc, sizeof c->video_desc, "%s %dx%d%s%s", codec_label(vc), vs->codecpar->width, vs->codecpar->height, depth > 8 ? " 10-bit" : "",
             media_dovi(vs) && c->strip_dovi ? ", Dolby Vision layer left out" : "");
  }

  if (c->aidx >= 0) {
    AVStream *as = f->streams[c->aidx];
    const char *mode = jv_str(plan, "audio_mode", "copy");
    c->ac3 = !strcmp(mode, "ac3");
    if (c->ac3) {
      int ch = (int)jv_num(plan, "audio_channels", as->codecpar->ch_layout.nb_channels > 2 ? 6 : as->codecpar->ch_layout.nb_channels);
      c->ac3_channels = ch >= 6 ? 6 : (ch <= 1 ? 1 : 2);
      c->ac3_bitrate = (int)jv_num(plan, "audio_bitrate", c->ac3_channels == 6 ? 640000 : (c->ac3_channels == 2 ? 256000 : 192000));
      int r = open_decoder(c);
      if (r >= 0) r = open_encoder(c);
      if (r < 0) {
        char e[128];
        av_strerror(r, e, sizeof e);
        *err = json_error("could not set up the sound's conversion (%s): %s", avcodec_get_name(as->codecpar->codec_id), e);
        goto fail;
      }
      c->fifo = av_audio_fifo_alloc(AV_SAMPLE_FMT_FLTP, c->aenc->ch_layout.nb_channels, 8192);
      if (!c->fifo) {
        *err = json_error("out of memory");
        goto fail;
      }
      snprintf(c->audio_desc, sizeof c->audio_desc, "%s %d ch → Dolby Digital %s %d kb/s", codec_label(as->codecpar->codec_id), as->codecpar->ch_layout.nb_channels,
               c->ac3_channels == 6 ? "5.1" : (c->ac3_channels == 2 ? "2.0" : "1.0"), c->ac3_bitrate / 1000);
    } else {
      snprintf(c->audio_desc, sizeof c->audio_desc, "%s %d ch, copied", codec_label(as->codecpar->codec_id), as->codecpar->ch_layout.nb_channels);
    }
  } else {
    snprintf(c->audio_desc, sizeof c->audio_desc, "none");
  }

  const jv *subs = jv_get(plan, "subtitles");
  int ns = 0;
  if (subs && subs->type == JV_ARR)
    for (const jv *e = subs->child; e; e = e->next) ns++;
  if (ns) {
    c->subs = calloc((size_t)ns, sizeof *c->subs);
    if (!c->subs) {
      *err = json_error("out of memory");
      goto fail;
    }
    for (const jv *e = subs->child; e; e = e->next) {
      int s = (int)e->num;
      if (e->type != JV_NUM || s < 0 || s >= (int)f->nb_streams || f->streams[s]->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE) continue;
      sub_track *t = &c->subs[c->nsubs];
      t->stream = s;
      t->codec = f->streams[s]->codecpar->codec_id;
      const AVCodecDescriptor *d = avcodec_descriptor_get(t->codec);
      t->bitmap = d && (d->props & AV_CODEC_PROP_BITMAP_SUB);
      if (t->bitmap) {
        const AVCodec *dec = avcodec_find_decoder(t->codec);
        if (!dec) continue;
        t->dec = avcodec_alloc_context3(dec);
        if (!t->dec || avcodec_parameters_to_context(t->dec, f->streams[s]->codecpar) < 0 || avcodec_open2(t->dec, dec, NULL) < 0) {
          avcodec_free_context(&t->dec);
          continue;
        }
        t->dec->pkt_timebase = f->streams[s]->time_base;
      } else if (f->streams[s]->codecpar->extradata_size > 0) {
        const AVCodecParameters *p = f->streams[s]->codecpar;
        t->header = malloc((size_t)p->extradata_size + 1);
        if (t->header) {
          memcpy(t->header, p->extradata, (size_t)p->extradata_size);
          t->header[p->extradata_size] = 0;
        }
      }
      f->streams[s]->discard = AVDISCARD_DEFAULT;
      c->nsubs++;
    }
  }

  double target = jv_num(plan, "segment", 2.0);
  if (target < 1) target = 1;
  if (target > 10) target = 10;
  int64_t budget = (int64_t)jv_num(plan, "index_budget", INDEX_BUDGET);
  if (budget < 64 * 1024) budget = 64 * 1024;
  if (plan_segments(c, target, budget) < 0) {
    *err = json_error("could not plan the film's segments (no duration?)");
    goto fail;
  }
  {
    const char *fmt = f->iformat ? f->iformat->name : "";
    c->make_dts = strstr(fmt, "matroska") != NULL || strstr(fmt, "avi") != NULL;
  }
  av_seek_frame(f, c->vidx, vs->start_time != AV_NOPTS_VALUE ? vs->start_time : 0, AVSEEK_FLAG_BACKWARD);
  c->pos = -1;
  vlog("%s: %s; %s; %d segments of ~%.1f s (%s), %d subtitle tracks read", c->id, c->video_desc, c->audio_desc, c->nseg, target,
       c->indexed ? "from the index" : "no index", c->nsubs);

  if (pthread_create(&c->thread, NULL, producer, c) != 0) {
    *err = json_error("could not start the producer");
    goto fail;
  }
  c->thread_started = 1;
  return c;
fail:
  conv_destroy(c);
  return NULL;
}

char *conv_playlist(conv *c) {
  sbuf b;
  sb_init(&b);
  sb_puts(&b, "#EXTM3U\n#EXT-X-VERSION:3\n");
  sb_printf(&b, "#EXT-X-TARGETDURATION:%d\n", (int)ceil(c->max_seg > 0 ? c->max_seg : 2));
  sb_puts(&b, "#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n");
  for (int i = 0; i < c->nseg; i++) {
    double d = (c->bound_us[i + 1] - c->bound_us[i]) / (double)AV_TIME_BASE;
    sb_printf(&b, "#EXTINF:%.3f,\n%d.ts\n", d, i);
  }
  sb_puts(&b, "#EXT-X-ENDLIST\n");
  return sb_take(&b);
}

char *conv_master(conv *c) {
  AVStream *vs = c->in->fmt->streams[c->vidx];
  int64_t br = c->in->fmt->bit_rate > 0 ? c->in->fmt->bit_rate : 20000000;
  sbuf b;
  sb_init(&b);
  sb_puts(&b, "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-INDEPENDENT-SEGMENTS\n");
  sb_printf(&b, "#EXT-X-STREAM-INF:BANDWIDTH=%lld,RESOLUTION=%dx%d\nindex.m3u8\n", (long long)br, vs->codecpar->width, vs->codecpar->height);
  return sb_take(&b);
}

int conv_segment_count(const conv *c) { return c->nseg; }
double conv_duration(const conv *c) { return c->duration; }
int conv_indexed(const conv *c) { return c->indexed; }

char *conv_status_json(conv *c) {
  sbuf b;
  sb_init(&b);
  pthread_mutex_lock(&c->lock);
  sb_printf(&b, "{\"ok\":true,\"id\":\"%s\",\"segments\":%d,\"want\":%d,\"making\":%d,\"produced\":%lld,\"seeks\":%lld,\"bytes\":%lld,\"cached\":%d,\"sub_lines\":%lld,\"indexed\":%s",
            c->id, c->nseg, c->want, c->making, (long long)c->produced, (long long)c->seeks, (long long)c->bytes_out, c->ncache, (long long)c->sub_lines,
            c->indexed ? "true" : "false");
  sb_puts(&b, ",\"video\":");
  sb_json_str(&b, c->video_desc);
  sb_puts(&b, ",\"audio\":");
  sb_json_str(&b, c->audio_desc);
  sb_puts(&b, ",\"error\":");
  sb_json_str(&b, c->error[0] ? c->error : NULL);
  sb_puts(&b, ",\"read_bytes\":");
  sb_json_num(&b, (double)http_src_bytes(c->in->src));
  pthread_mutex_unlock(&c->lock);
  sb_putc(&b, '}');
  return sb_take(&b);
}

char *conv_subtitles_json(conv *c, int stream, int64_t since_ms, int max) {
  sbuf b;
  sb_init(&b);
  pthread_mutex_lock(&c->lock);
  sub_track *t = sub_for(c, stream);
  if (!t) {
    pthread_mutex_unlock(&c->lock);
    return json_error("subtitle stream %d is not read", stream);
  }
  sb_puts(&b, "{\"ok\":true,\"bitmap\":");
  sb_puts(&b, t->bitmap ? "true" : "false");
  sb_puts(&b, ",\"codec\":");
  sb_json_str(&b, avcodec_get_name(t->codec));
  if (t->header) {
    sb_puts(&b, ",\"header\":");
    sb_json_str(&b, t->header);
  }
  sb_puts(&b, ",\"lines\":[");
  int out = 0;
  for (int i = 0; i < t->n && out < max; i++) {
    sub_cue *q = &t->cues[i];
    int64_t end = q->end_ms >= 0 ? q->end_ms : (i + 1 < t->n ? t->cues[i + 1].start_ms : q->start_ms + 8000);
    if (end < since_ms) continue;
    if (out++) sb_putc(&b, ',');
    sb_puts(&b, "{\"start\":");
    sb_json_num(&b, q->start_ms / 1000.0);
    sb_puts(&b, ",\"end\":");
    sb_json_num(&b, end / 1000.0);
    if (q->text) {
      sb_puts(&b, ",\"text\":");
      sb_json_str(&b, q->text);
    }
    if (q->png) {
      sb_puts(&b, ",\"png\":\"");
      sb_base64(&b, q->png, q->png_len);
      sb_printf(&b, "\",\"x\":%d,\"y\":%d,\"w\":%d,\"h\":%d,\"frame_w\":%d,\"frame_h\":%d", q->x, q->y, q->w, q->h, q->frame_w, q->frame_h);
    }
    sb_putc(&b, '}');
  }
  pthread_mutex_unlock(&c->lock);
  sb_puts(&b, "]}");
  char *s = sb_take(&b);
  return s ? s : json_error("out of memory");
}
