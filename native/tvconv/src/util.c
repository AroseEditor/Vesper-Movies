#include "util.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <zlib.h>

void sb_init(sbuf *b) { memset(b, 0, sizeof *b); }

void sb_free(sbuf *b) {
  free(b->s);
  memset(b, 0, sizeof *b);
}

static int sb_grow(sbuf *b, size_t more) {
  if (b->failed) return 0;
  if (b->len + more + 1 <= b->cap) return 1;
  size_t cap = b->cap ? b->cap : 256;
  while (cap < b->len + more + 1) {
    if (cap > ((size_t)-1) / 2) {
      b->failed = 1;
      return 0;
    }
    cap *= 2;
  }
  char *s = realloc(b->s, cap);
  if (!s) {
    b->failed = 1;
    return 0;
  }
  b->s = s;
  b->cap = cap;
  return 1;
}

void sb_putn(sbuf *b, const char *s, size_t n) {
  if (!n || !sb_grow(b, n)) return;
  memcpy(b->s + b->len, s, n);
  b->len += n;
  b->s[b->len] = 0;
}

void sb_puts(sbuf *b, const char *s) { sb_putn(b, s, strlen(s)); }

void sb_putc(sbuf *b, char c) { sb_putn(b, &c, 1); }

void sb_printf(sbuf *b, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char small[256];
  va_list again;
  va_copy(again, ap);
  int n = vsnprintf(small, sizeof small, fmt, ap);
  va_end(ap);
  if (n < 0) {
    va_end(again);
    return;
  }
  if ((size_t)n < sizeof small) {
    sb_putn(b, small, (size_t)n);
  } else if (sb_grow(b, (size_t)n)) {
    vsnprintf(b->s + b->len, (size_t)n + 1, fmt, again);
    b->len += (size_t)n;
  }
  va_end(again);
}

char *sb_take(sbuf *b) {
  if (b->failed) {
    sb_free(b);
    return NULL;
  }
  if (!b->s && !sb_grow(b, 0)) return NULL;
  char *s = b->s;
  memset(b, 0, sizeof *b);
  return s;
}

static size_t utf8_len(const unsigned char *s, size_t n) {
  unsigned c = s[0];
  size_t need;
  unsigned min;
  if (c < 0x80) return 1;
  if (c >= 0xC2 && c <= 0xDF) need = 2, min = 0x80;
  else if (c >= 0xE0 && c <= 0xEF) need = 3, min = 0x800;
  else if (c >= 0xF0 && c <= 0xF4) need = 4, min = 0x10000;
  else return 0;
  if (n < need) return 0;
  unsigned cp = c & (0x3F >> (need - 1));
  for (size_t i = 1; i < need; i++) {
    if ((s[i] & 0xC0) != 0x80) return 0;
    cp = (cp << 6) | (s[i] & 0x3F);
  }
  if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) return 0;
  return need;
}

void sb_json_strn(sbuf *b, const char *str, size_t n) {
  if (!str) {
    sb_puts(b, "null");
    return;
  }
  const unsigned char *s = (const unsigned char *)str;
  sb_putc(b, '"');
  size_t i = 0;
  while (i < n) {
    unsigned char c = s[i];
    if (c == '"' || c == '\\') {
      sb_putc(b, '\\');
      sb_putc(b, (char)c);
      i++;
    } else if (c < 0x20) {
      switch (c) {
        case '\n': sb_puts(b, "\\n"); break;
        case '\r': sb_puts(b, "\\r"); break;
        case '\t': sb_puts(b, "\\t"); break;
        default: sb_printf(b, "\\u%04x", c); break;
      }
      i++;
    } else if (c < 0x80) {
      sb_putc(b, (char)c);
      i++;
    } else {
      size_t l = utf8_len(s + i, n - i);
      if (l) {
        sb_putn(b, (const char *)s + i, l);
        i += l;
      } else {
        sb_puts(b, "\xEF\xBF\xBD");
        i++;
      }
    }
  }
  sb_putc(b, '"');
}

void sb_json_str(sbuf *b, const char *s) { sb_json_strn(b, s, s ? strlen(s) : 0); }

void sb_json_num(sbuf *b, double v) {
  if (!isfinite(v)) {
    sb_puts(b, "null");
    return;
  }
  if (v == floor(v) && fabs(v) < 9.007199254740992e15) {
    sb_printf(b, "%lld", (long long)v);
  } else {
    sb_printf(b, "%.6f", v);
    while (b->len && b->s[b->len - 1] == '0') b->s[--b->len] = 0;
    if (b->len && b->s[b->len - 1] == '.') b->s[--b->len] = 0;
  }
}

char *json_error(const char *fmt, ...) {
  char msg[512];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(msg, sizeof msg, fmt, ap);
  va_end(ap);
  sbuf b;
  sb_init(&b);
  sb_puts(&b, "{\"ok\":false,\"error\":");
  sb_json_str(&b, msg);
  sb_putc(&b, '}');
  return sb_take(&b);
}

typedef struct {
  const char *p;
  int depth;
} jparse;

static void skip_ws(jparse *j) {
  while (*j->p == ' ' || *j->p == '\t' || *j->p == '\n' || *j->p == '\r') j->p++;
}

static jv *jv_new(jv_type t) {
  jv *v = calloc(1, sizeof *v);
  if (v) v->type = t;
  return v;
}

static void put_utf8(sbuf *b, unsigned cp) {
  char o[4];
  if (cp < 0x80) {
    o[0] = (char)cp;
    sb_putn(b, o, 1);
  } else if (cp < 0x800) {
    o[0] = (char)(0xC0 | (cp >> 6));
    o[1] = (char)(0x80 | (cp & 0x3F));
    sb_putn(b, o, 2);
  } else if (cp < 0x10000) {
    o[0] = (char)(0xE0 | (cp >> 12));
    o[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
    o[2] = (char)(0x80 | (cp & 0x3F));
    sb_putn(b, o, 3);
  } else {
    o[0] = (char)(0xF0 | (cp >> 18));
    o[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    o[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    o[3] = (char)(0x80 | (cp & 0x3F));
    sb_putn(b, o, 4);
  }
}

static int hex4(const char *p, unsigned *out) {
  unsigned v = 0;
  for (int i = 0; i < 4; i++) {
    char c = p[i];
    v <<= 4;
    if (c >= '0' && c <= '9') v |= (unsigned)(c - '0');
    else if (c >= 'a' && c <= 'f') v |= (unsigned)(c - 'a' + 10);
    else if (c >= 'A' && c <= 'F') v |= (unsigned)(c - 'A' + 10);
    else return 0;
  }
  *out = v;
  return 1;
}

static char *parse_string(jparse *j) {
  if (*j->p != '"') return NULL;
  j->p++;
  sbuf b;
  sb_init(&b);
  for (;;) {
    char c = *j->p;
    if (!c) goto fail;
    if (c == '"') {
      j->p++;
      break;
    }
    if (c == '\\') {
      j->p++;
      char e = *j->p++;
      switch (e) {
        case '"': sb_putc(&b, '"'); break;
        case '\\': sb_putc(&b, '\\'); break;
        case '/': sb_putc(&b, '/'); break;
        case 'b': sb_putc(&b, '\b'); break;
        case 'f': sb_putc(&b, '\f'); break;
        case 'n': sb_putc(&b, '\n'); break;
        case 'r': sb_putc(&b, '\r'); break;
        case 't': sb_putc(&b, '\t'); break;
        case 'u': {
          unsigned cp;
          if (!hex4(j->p, &cp)) goto fail;
          j->p += 4;
          if (cp >= 0xD800 && cp <= 0xDBFF && j->p[0] == '\\' && j->p[1] == 'u') {
            unsigned lo;
            if (hex4(j->p + 2, &lo) && lo >= 0xDC00 && lo <= 0xDFFF) {
              cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
              j->p += 6;
            }
          }
          if (cp >= 0xD800 && cp <= 0xDFFF) cp = 0xFFFD;
          put_utf8(&b, cp);
          break;
        }
        default: goto fail;
      }
    } else {
      sb_putc(&b, c);
      j->p++;
    }
  }
  if (!b.s) sb_puts(&b, "");
  return sb_take(&b);
fail:
  sb_free(&b);
  return NULL;
}

static jv *parse_value(jparse *j);

static jv *parse_container(jparse *j, int object) {
  if (++j->depth > 64) return NULL;
  jv *v = jv_new(object ? JV_OBJ : JV_ARR);
  if (!v) return NULL;
  j->p++;
  skip_ws(j);
  jv **tail = &v->child;
  if (*j->p == (object ? '}' : ']')) {
    j->p++;
    j->depth--;
    return v;
  }
  for (;;) {
    char *key = NULL;
    skip_ws(j);
    if (object) {
      key = parse_string(j);
      if (!key) goto fail;
      skip_ws(j);
      if (*j->p != ':') {
        free(key);
        goto fail;
      }
      j->p++;
    }
    jv *item = parse_value(j);
    if (!item) {
      free(key);
      goto fail;
    }
    item->key = key;
    *tail = item;
    tail = &item->next;
    skip_ws(j);
    if (*j->p == ',') {
      j->p++;
      continue;
    }
    if (*j->p == (object ? '}' : ']')) {
      j->p++;
      break;
    }
    goto fail;
  }
  j->depth--;
  return v;
fail:
  jv_free(v);
  return NULL;
}

static jv *parse_value(jparse *j) {
  skip_ws(j);
  char c = *j->p;
  if (c == '{') return parse_container(j, 1);
  if (c == '[') return parse_container(j, 0);
  if (c == '"') {
    char *s = parse_string(j);
    if (!s) return NULL;
    jv *v = jv_new(JV_STR);
    if (!v) {
      free(s);
      return NULL;
    }
    v->str = s;
    return v;
  }
  if (!strncmp(j->p, "true", 4)) {
    j->p += 4;
    jv *v = jv_new(JV_BOOL);
    if (v) v->num = 1;
    return v;
  }
  if (!strncmp(j->p, "false", 5)) {
    j->p += 5;
    return jv_new(JV_BOOL);
  }
  if (!strncmp(j->p, "null", 4)) {
    j->p += 4;
    return jv_new(JV_NULL);
  }
  if (c == '-' || (c >= '0' && c <= '9')) {
    char *end;
    double d = strtod(j->p, &end);
    if (end == j->p) return NULL;
    j->p = end;
    jv *v = jv_new(JV_NUM);
    if (v) v->num = d;
    return v;
  }
  return NULL;
}

jv *jv_parse(const char *text) {
  if (!text) return NULL;
  jparse j = {text, 0};
  jv *v = parse_value(&j);
  if (!v) return NULL;
  skip_ws(&j);
  if (*j.p) {
    jv_free(v);
    return NULL;
  }
  return v;
}

void jv_free(jv *v) {
  while (v) {
    jv *next = v->next;
    jv_free(v->child);
    free(v->str);
    free(v->key);
    free(v);
    v = next;
  }
}

const jv *jv_get(const jv *obj, const char *key) {
  if (!obj || obj->type != JV_OBJ) return NULL;
  for (const jv *c = obj->child; c; c = c->next)
    if (c->key && !strcmp(c->key, key)) return c;
  return NULL;
}

const char *jv_str(const jv *obj, const char *key, const char *fallback) {
  const jv *v = jv_get(obj, key);
  return v && v->type == JV_STR ? v->str : fallback;
}

double jv_num(const jv *obj, const char *key, double fallback) {
  const jv *v = jv_get(obj, key);
  return v && (v->type == JV_NUM || v->type == JV_BOOL) ? v->num : fallback;
}

int jv_bool(const jv *obj, const char *key, int fallback) {
  const jv *v = jv_get(obj, key);
  if (!v) return fallback;
  if (v->type == JV_BOOL || v->type == JV_NUM) return v->num != 0;
  return fallback;
}

void sb_base64(sbuf *b, const uint8_t *d, size_t n) {
  static const char t[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  char q[4];
  size_t i = 0;
  for (; i + 3 <= n; i += 3) {
    uint32_t v = (uint32_t)d[i] << 16 | (uint32_t)d[i + 1] << 8 | d[i + 2];
    q[0] = t[v >> 18];
    q[1] = t[(v >> 12) & 63];
    q[2] = t[(v >> 6) & 63];
    q[3] = t[v & 63];
    sb_putn(b, q, 4);
  }
  if (n - i == 1) {
    uint32_t v = (uint32_t)d[i] << 16;
    q[0] = t[v >> 18];
    q[1] = t[(v >> 12) & 63];
    q[2] = q[3] = '=';
    sb_putn(b, q, 4);
  } else if (n - i == 2) {
    uint32_t v = (uint32_t)d[i] << 16 | (uint32_t)d[i + 1] << 8;
    q[0] = t[v >> 18];
    q[1] = t[(v >> 12) & 63];
    q[2] = t[(v >> 6) & 63];
    q[3] = '=';
    sb_putn(b, q, 4);
  }
}

static void be32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v >> 24);
  p[1] = (uint8_t)(v >> 16);
  p[2] = (uint8_t)(v >> 8);
  p[3] = (uint8_t)v;
}

static void chunk_crc(uint8_t *chunk, size_t data_len) {
  uLong c = crc32(0L, Z_NULL, 0);
  c = crc32(c, chunk + 4, (uInt)(4 + data_len));
  be32(chunk + 8 + data_len, (uint32_t)c);
}

uint8_t *png_rgba(const uint8_t *rgba, int w, int h, int stride, size_t *out_len) {
  if (w <= 0 || h <= 0 || w > 16384 || h > 16384) return NULL;
  size_t row = (size_t)w * 4 + 1;
  size_t raw_len = row * (size_t)h;
  if (raw_len > 256u * 1024 * 1024) return NULL;
  uint8_t *raw = malloc(raw_len);
  if (!raw) return NULL;
  for (int y = 0; y < h; y++) {
    raw[(size_t)y * row] = 0;
    memcpy(raw + (size_t)y * row + 1, rgba + (size_t)y * (size_t)stride, (size_t)w * 4);
  }
  uLongf zlen = compressBound((uLong)raw_len);
  size_t head = 8 + (12 + 13);
  uint8_t *png = malloc(head + 12 + zlen + 12);
  if (!png) {
    free(raw);
    return NULL;
  }
  int zr = compress2(png + head + 8, &zlen, raw, (uLong)raw_len, 3);
  free(raw);
  if (zr != Z_OK) {
    free(png);
    return NULL;
  }
  static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
  uint8_t *p = png;
  memcpy(p, sig, 8);
  p += 8;
  be32(p, 13);
  memcpy(p + 4, "IHDR", 4);
  be32(p + 8, (uint32_t)w);
  be32(p + 12, (uint32_t)h);
  p[16] = 8;
  p[17] = 6;
  p[18] = p[19] = p[20] = 0;
  chunk_crc(p, 13);
  p += 25;
  be32(p, (uint32_t)zlen);
  memcpy(p + 4, "IDAT", 4);
  chunk_crc(p, zlen);
  p += 12 + zlen;
  be32(p, 0);
  memcpy(p + 4, "IEND", 4);
  chunk_crc(p, 0);
  p += 12;
  *out_len = (size_t)(p - png);
  uint8_t *smaller = realloc(png, *out_len);
  return smaller ? smaller : png;
}

#define LOG_LINES 400
#define LOG_LEN 320

static char log_ring[LOG_LINES][LOG_LEN];
static int log_head, log_count;
static pthread_mutex_t log_lock = PTHREAD_MUTEX_INITIALIZER;

int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

void vlogv(const char *fmt, va_list ap) {
  char line[LOG_LEN];
  time_t t = time(NULL);
  struct tm tm;
  localtime_r(&t, &tm);
  int n = snprintf(line, sizeof line, "%02d:%02d:%02d ", tm.tm_hour, tm.tm_min, tm.tm_sec);
  if (n < 0) n = 0;
  vsnprintf(line + n, sizeof line - (size_t)n, fmt, ap);
  size_t l = strlen(line);
  while (l && (line[l - 1] == '\n' || line[l - 1] == '\r')) line[--l] = 0;
  if (!l) return;
  pthread_mutex_lock(&log_lock);
  memcpy(log_ring[log_head], line, l + 1);
  log_head = (log_head + 1) % LOG_LINES;
  if (log_count < LOG_LINES) log_count++;
  pthread_mutex_unlock(&log_lock);
  static int echo = -1;
  if (echo < 0) {
#ifdef VTC_LOG_STDERR
    echo = 1;
#else
    const char *e = getenv("VTC_LOG_STDERR");
    echo = e && *e && *e != '0';
#endif
  }
  if (echo) fprintf(stderr, "[vtc] %s\n", line);
}

void vlog(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vlogv(fmt, ap);
  va_end(ap);
}

char *log_json(void) {
  sbuf b;
  sb_init(&b);
  sb_puts(&b, "{\"lines\":[");
  pthread_mutex_lock(&log_lock);
  int start = (log_head - log_count + LOG_LINES) % LOG_LINES;
  for (int i = 0; i < log_count; i++) {
    if (i) sb_putc(&b, ',');
    sb_json_str(&b, log_ring[(start + i) % LOG_LINES]);
  }
  pthread_mutex_unlock(&log_lock);
  sb_puts(&b, "]}");
  return sb_take(&b);
}
