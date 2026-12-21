#ifndef VTC_UTIL_H
#define VTC_UTIL_H

#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>

typedef struct {
  char *s;
  size_t len, cap;
  int failed;
} sbuf;

void sb_init(sbuf *b);
void sb_free(sbuf *b);
void sb_putn(sbuf *b, const char *s, size_t n);
void sb_puts(sbuf *b, const char *s);
void sb_putc(sbuf *b, char c);
void sb_printf(sbuf *b, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
char *sb_take(sbuf *b);

void sb_json_str(sbuf *b, const char *s);
void sb_json_strn(sbuf *b, const char *s, size_t n);
void sb_json_num(sbuf *b, double v);
char *json_error(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

typedef enum { JV_NULL, JV_BOOL, JV_NUM, JV_STR, JV_ARR, JV_OBJ } jv_type;

typedef struct jv jv;
struct jv {
  jv_type type;
  double num;
  char *str;
  char *key;
  jv *child;
  jv *next;
};

jv *jv_parse(const char *text);
void jv_free(jv *v);
const jv *jv_get(const jv *obj, const char *key);
const char *jv_str(const jv *obj, const char *key, const char *fallback);
double jv_num(const jv *obj, const char *key, double fallback);
int jv_bool(const jv *obj, const char *key, int fallback);

void sb_base64(sbuf *b, const uint8_t *data, size_t len);
uint8_t *png_rgba(const uint8_t *rgba, int w, int h, int stride, size_t *out_len);

void vlog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void vlogv(const char *fmt, va_list ap);
char *log_json(void);

int64_t now_ms(void);

#endif
