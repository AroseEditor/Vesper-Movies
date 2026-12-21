#include "media.h"

#include <libavcodec/avcodec.h>
#include <libavutil/avstring.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/pixdesc.h>
#include <stdlib.h>
#include <string.h>

#define IO_BUF (64 * 1024)

static int io_read(void *opaque, uint8_t *buf, int size) {
  input *in = opaque;
  if (in->stop || in->jump) return AVERROR_EXIT;
  if (in->budget_until > 0 && http_src_bytes(in->src) >= in->budget_until) return AVERROR(ENOSPC);
  int n = http_src_read(in->src, buf, size);
  if (n == 0) return AVERROR_EOF;
  if (n == -2) return AVERROR_EXIT;
  if (n < 0) return AVERROR(EIO);
  return n;
}

static int64_t io_seek(void *opaque, int64_t offset, int whence) {
  input *in = opaque;
  int64_t size = http_src_size(in->src);
  whence &= ~AVSEEK_FORCE;
  if (whence == AVSEEK_SIZE) return size >= 0 ? size : AVERROR(ENOSYS);
  int64_t to;
  switch (whence) {
    case SEEK_SET: to = offset; break;
    case SEEK_CUR: to = http_src_pos(in->src) + offset; break;
    case SEEK_END:
      if (size < 0) return AVERROR(ENOSYS);
      to = size + offset;
      break;
    default: return AVERROR(EINVAL);
  }
  if (http_src_seek(in->src, to) < 0) return AVERROR(EINVAL);
  return to;
}

static int interrupted(void *opaque) {
  input *in = opaque;
  return in->stop || in->jump;
}

input *input_open(const char *url, const char *headers, const char *name, int timeout_ms, char *err, size_t errlen) {
  input *in = calloc(1, sizeof *in);
  if (!in) {
    snprintf(err, errlen, "out of memory");
    return NULL;
  }
  in->src = http_src_new(url, headers, timeout_ms, &in->stop);
  if (!in->src) {
    snprintf(err, errlen, "not an address this converter reads: %s", url ? url : "(none)");
    goto fail;
  }
  if (http_src_open(in->src, err, errlen) < 0) goto fail;
  uint8_t *buf = av_malloc(IO_BUF);
  if (!buf) {
    snprintf(err, errlen, "out of memory");
    goto fail;
  }
  in->io = avio_alloc_context(buf, IO_BUF, 0, in, io_read, NULL, io_seek);
  if (!in->io) {
    av_free(buf);
    snprintf(err, errlen, "out of memory");
    goto fail;
  }
  in->io->seekable = http_src_size(in->src) >= 0 ? AVIO_SEEKABLE_NORMAL : 0;
  in->fmt = avformat_alloc_context();
  if (!in->fmt) {
    snprintf(err, errlen, "out of memory");
    goto fail;
  }
  in->fmt->pb = in->io;
  in->fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
  in->fmt->interrupt_callback.callback = interrupted;
  in->fmt->interrupt_callback.opaque = in;
  in->fmt->probesize = 4 * 1024 * 1024;
  AVDictionary *opts = NULL;
  av_dict_set(&opts, "use_mfra_for", "auto", 0);
  int r = avformat_open_input(&in->fmt, name && *name ? name : "", NULL, &opts);
  av_dict_free(&opts);
  if (r < 0) {
    in->fmt = NULL;
    char e[128];
    av_strerror(r, e, sizeof e);
    snprintf(err, errlen, "%s", in->stop ? "stopped" : (http_src_error(in->src)[0] && r == AVERROR(EIO) ? http_src_error(in->src) : e));
    goto fail;
  }
  return in;
fail:
  input_close(in);
  return NULL;
}

void input_close(input *in) {
  if (!in) return;
  if (in->fmt) avformat_close_input(&in->fmt);
  if (in->io) {
    av_freep(&in->io->buffer);
    avio_context_free(&in->io);
  }
  http_src_free(in->src);
  free(in);
}

int64_t media_duration_us(const AVFormatContext *f) {
  if (f->duration > 0) return f->duration;
  int64_t best = 0;
  int64_t origin = f->start_time != AV_NOPTS_VALUE ? f->start_time : 0;
  for (unsigned i = 0; i < f->nb_streams; i++) {
    const AVStream *st = f->streams[i];
    if (st->duration <= 0 || st->duration == AV_NOPTS_VALUE) continue;
    int64_t start = st->start_time != AV_NOPTS_VALUE ? av_rescale_q(st->start_time, st->time_base, AV_TIME_BASE_Q) : origin;
    int64_t end = start + av_rescale_q(st->duration, st->time_base, AV_TIME_BASE_Q) - origin;
    if (end > best) best = end;
  }
  return best;
}

const void *media_dovi(const AVStream *st) {
  const AVPacketSideData *sd = av_packet_side_data_get(st->codecpar->coded_side_data, st->codecpar->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF);
  return sd && sd->size >= (int)sizeof(AVDOVIDecoderConfigurationRecord) ? sd->data : NULL;
}

void media_video_info(const AVCodecParameters *par, int *profile, int *level, int *bit_depth) {
  *profile = par->profile;
  *level = par->level;
  *bit_depth = par->bits_per_raw_sample;
  const uint8_t *e = par->extradata;
  int n = par->extradata_size;
  if (par->codec_id == AV_CODEC_ID_HEVC && e && n >= 23 && e[0] == 1) {
    *profile = e[1] & 0x1F;
    *level = e[12];
    *bit_depth = (e[17] & 7) + 8;
  } else if (par->codec_id == AV_CODEC_ID_H264 && e && n >= 4 && e[0] == 1) {
    *profile = e[1];
    *level = e[3];
    if (!*bit_depth) *bit_depth = (*profile == 110 || *profile == 122 || *profile == 244) ? 10 : 8;
  }
  if (!*bit_depth && par->format >= 0) {
    const AVPixFmtDescriptor *d = av_pix_fmt_desc_get((enum AVPixelFormat)par->format);
    if (d) *bit_depth = d->comp[0].depth;
  }
}

static const char *type_name(enum AVMediaType t) {
  switch (t) {
    case AVMEDIA_TYPE_VIDEO: return "video";
    case AVMEDIA_TYPE_AUDIO: return "audio";
    case AVMEDIA_TYPE_SUBTITLE: return "subtitle";
    case AVMEDIA_TYPE_ATTACHMENT: return "attachment";
    default: return "data";
  }
}

static void meta(sbuf *b, const AVDictionary *m, const char *key, const char *json_key) {
  const AVDictionaryEntry *e = av_dict_get(m, key, NULL, 0);
  if (!e || !e->value || !*e->value) return;
  sb_printf(b, ",\"%s\":", json_key);
  sb_json_str(b, e->value);
}

char *media_probe_json(input *in) {
  AVFormatContext *f = in->fmt;
  sbuf b;
  sb_init(&b);
  sb_puts(&b, "{\"ok\":true,\"format\":");
  sb_json_str(&b, f->iformat ? f->iformat->name : "");
  sb_puts(&b, ",\"duration\":");
  sb_json_num(&b, media_duration_us(f) / (double)AV_TIME_BASE);
  sb_puts(&b, ",\"bit_rate\":");
  sb_json_num(&b, (double)f->bit_rate);
  sb_puts(&b, ",\"size\":");
  sb_json_num(&b, (double)http_src_size(in->src));
  sb_puts(&b, ",\"content_type\":");
  sb_json_str(&b, http_src_type(in->src));
  sb_printf(&b, ",\"stream_count\":%u,\"streams\":[", f->nb_streams);
  for (unsigned i = 0; i < f->nb_streams; i++) {
    const AVStream *st = f->streams[i];
    const AVCodecParameters *p = st->codecpar;
    if (i) sb_putc(&b, ',');
    sb_printf(&b, "{\"index\":%u,\"type\":\"%s\",\"codec\":", i, type_name(p->codec_type));
    sb_json_str(&b, avcodec_get_name(p->codec_id));
    if (p->codec_type == AVMEDIA_TYPE_VIDEO) {
      int profile, level, depth;
      media_video_info(p, &profile, &level, &depth);
      const char *pn = profile >= 0 ? avcodec_profile_name(p->codec_id, profile) : NULL;
      sb_puts(&b, ",\"profile\":");
      sb_json_str(&b, pn);
      sb_printf(&b, ",\"profile_id\":%d,\"level\":%d,\"width\":%d,\"height\":%d,\"bit_depth\":%d", profile, level, p->width, p->height, depth);
      AVRational fr = st->avg_frame_rate.num ? st->avg_frame_rate : st->r_frame_rate;
      sb_puts(&b, ",\"fps\":");
      sb_json_num(&b, fr.num && fr.den ? av_q2d(fr) : 0);
      sb_puts(&b, ",\"color_transfer\":");
      sb_json_str(&b, p->color_trc != AVCOL_TRC_UNSPECIFIED ? av_color_transfer_name(p->color_trc) : NULL);
      sb_puts(&b, ",\"color_primaries\":");
      sb_json_str(&b, p->color_primaries != AVCOL_PRI_UNSPECIFIED ? av_color_primaries_name(p->color_primaries) : NULL);
      sb_printf(&b, ",\"annexb\":%s", p->extradata && p->extradata_size >= 4 && p->extradata[0] == 0 ? "true" : "false");
      const AVDOVIDecoderConfigurationRecord *dv = media_dovi(st);
      if (dv) {
        sb_printf(&b, ",\"dovi\":{\"profile\":%d,\"level\":%d,\"rpu\":%s,\"el\":%s,\"bl\":%s,\"bl_compat\":%d}", dv->dv_profile, dv->dv_level,
                  dv->rpu_present_flag ? "true" : "false", dv->el_present_flag ? "true" : "false", dv->bl_present_flag ? "true" : "false",
                  dv->dv_bl_signal_compatibility_id);
      }
      sb_printf(&b, ",\"cover\":%s", st->disposition & AV_DISPOSITION_ATTACHED_PIC ? "true" : "false");
    } else if (p->codec_type == AVMEDIA_TYPE_AUDIO) {
      char layout[64] = "";
      av_channel_layout_describe(&p->ch_layout, layout, sizeof layout);
      sb_printf(&b, ",\"channels\":%d,\"layout\":", p->ch_layout.nb_channels);
      sb_json_str(&b, layout);
      sb_printf(&b, ",\"sample_rate\":%d,\"bit_rate\":%lld", p->sample_rate, (long long)p->bit_rate);
      const char *pn = p->profile >= 0 ? avcodec_profile_name(p->codec_id, p->profile) : NULL;
      sb_puts(&b, ",\"profile\":");
      sb_json_str(&b, pn);
    } else if (p->codec_type == AVMEDIA_TYPE_SUBTITLE) {
      const AVCodecDescriptor *d = avcodec_descriptor_get(p->codec_id);
      int text = d && (d->props & AV_CODEC_PROP_TEXT_SUB);
      int bitmap = d && (d->props & AV_CODEC_PROP_BITMAP_SUB);
      sb_printf(&b, ",\"text\":%s,\"bitmap\":%s", text ? "true" : "false", bitmap ? "true" : "false");
    }
    sb_printf(&b, ",\"default\":%s,\"forced\":%s,\"hearing_impaired\":%s", st->disposition & AV_DISPOSITION_DEFAULT ? "true" : "false",
              st->disposition & AV_DISPOSITION_FORCED ? "true" : "false", st->disposition & AV_DISPOSITION_HEARING_IMPAIRED ? "true" : "false");
    meta(&b, st->metadata, "language", "lang");
    meta(&b, st->metadata, "title", "title");
    sb_putc(&b, '}');
  }
  sb_puts(&b, "]}");
  char *s = sb_take(&b);
  return s ? s : json_error("out of memory");
}

static int cmp_i64(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return x < y ? -1 : x > y;
}

int media_keyframes(input *in, int vidx, int64_t budget, int64_t **out, int *by_dts) {
  *out = NULL;
  AVFormatContext *f = in->fmt;
  AVStream *st = f->streams[vidx];
  *by_dts = f->iformat && strstr(f->iformat->name, "mov") != NULL;
  int64_t before = http_src_bytes(in->src);
  if (avformat_index_get_entries_count(st) < 2) {
    in->budget_until = before + budget;
    av_seek_frame(f, vidx, st->start_time != AV_NOPTS_VALUE ? st->start_time : 0, AVSEEK_FLAG_BACKWARD);
    in->budget_until = 0;
    in->io->error = 0;
    in->io->eof_reached = 0;
  }
  int64_t spent = http_src_bytes(in->src) - before;
  int n = avformat_index_get_entries_count(st);
  if (spent >= budget) {
    vlog("index: gave up after %lld bytes", (long long)spent);
    return 0;
  }
  int64_t *k = malloc(sizeof *k * (size_t)(n > 0 ? n : 1));
  if (!k) return 0;
  int c = 0;
  for (int i = 0; i < n; i++) {
    const AVIndexEntry *e = avformat_index_get_entry(st, i);
    if (e && (e->flags & AVINDEX_KEYFRAME) && e->timestamp != AV_NOPTS_VALUE) k[c++] = e->timestamp;
  }
  qsort(k, (size_t)c, sizeof *k, cmp_i64);
  int u = 0;
  for (int i = 0; i < c; i++)
    if (!u || k[i] != k[u - 1]) k[u++] = k[i];
  double dur = media_duration_us(f) / (double)AV_TIME_BASE;
  double tb = av_q2d(st->time_base);
  int64_t t0 = st->start_time != AV_NOPTS_VALUE ? st->start_time : 0;
  int usable = u >= 2;
  if (usable && (k[0] - t0) * tb > 10) usable = 0;
  if (usable && dur > 0) {
    double last = (k[u - 1] - t0) * tb;
    double slack = dur * .05 > 30 ? dur * .05 : 30;
    if (dur - last > slack) usable = 0;
  }
  vlog("index: %d keyframes (%s), %lld bytes read for it", u, usable ? "usable" : "not usable", (long long)spent);
  if (!usable) {
    free(k);
    return 0;
  }
  *out = k;
  return u;
}
