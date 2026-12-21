#include "vtc.h"

#include <errno.h>
#include <fcntl.h>
#include <libavformat/avformat.h>
#include <libavutil/log.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>

#include "conv.h"
#include "media.h"
#include "util.h"

#define VTC_VERSION "1.0.0"
#define MAX_FILMS 2
#define MAX_CONNECTIONS 32
#define SEGMENT_WAIT_MS 90000
#define IDLE_MS 15000

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int listen_fd = -1, port, connections, next_id;
static char key[40];
static pthread_t accept_thread;

static struct {
  char id[24];
  conv *c;
} films[MAX_FILMS];

static void ff_log(void *avcl, int level, const char *fmt, va_list ap) {
  (void)avcl;
  if (level > AV_LOG_WARNING) return;
  vlogv(fmt, ap);
}

static conv *film_get(const char *id) {
  conv *c = NULL;
  pthread_mutex_lock(&lock);
  for (int i = 0; i < MAX_FILMS; i++) {
    if (films[i].c && !strcmp(films[i].id, id)) {
      c = films[i].c;
      conv_ref(c);
      break;
    }
  }
  pthread_mutex_unlock(&lock);
  return c;
}

static int send_all(int fd, const void *data, size_t len) {
  const char *p = data;
  while (len) {
    struct pollfd pf = {fd, POLLOUT, 0};
    int r = poll(&pf, 1, 30000);
    if (r <= 0) return -1;
    ssize_t n = send(fd, p, len, MSG_NOSIGNAL);
    if (n < 0) {
      if (errno == EINTR || errno == EAGAIN) continue;
      return -1;
    }
    p += n;
    len -= (size_t)n;
  }
  return 0;
}

static int respond(int fd, int status, const char *reason, const char *type, const void *body, size_t len, int head, int keep, const char *extra) {
  char h[512];
  int n = snprintf(h, sizeof h,
                   "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\nCache-Control: no-cache\r\nAccess-Control-Allow-Origin: *\r\nConnection: %s\r\n%s\r\n",
                   status, reason, type, len, keep ? "keep-alive" : "close", extra ? extra : "");
  if (send_all(fd, h, (size_t)n) < 0) return -1;
  if (!head && len && send_all(fd, body, len) < 0) return -1;
  return 0;
}

static int respond_text(int fd, int status, const char *reason, const char *text, int head, int keep) {
  return respond(fd, status, reason, "text/plain; charset=utf-8", text, strlen(text), head, keep, NULL);
}

static int read_head(int fd, char *buf, int cap, int first) {
  int len = 0;
  for (;;) {
    struct pollfd pf = {fd, POLLIN, 0};
    int r = poll(&pf, 1, first ? 30000 : IDLE_MS);
    if (r <= 0) return -1;
    ssize_t n = recv(fd, buf + len, (size_t)(cap - 1 - len), 0);
    if (n == 0) return 0;
    if (n < 0) {
      if (errno == EINTR || errno == EAGAIN) continue;
      return -1;
    }
    len += (int)n;
    buf[len] = 0;
    if (strstr(buf, "\r\n\r\n")) return len;
    if (len >= cap - 1) return -1;
  }
}

static const char *header(const char *head, const char *name) {
  size_t l = strlen(name);
  for (const char *p = strstr(head, "\r\n"); p; p = strstr(p + 2, "\r\n")) {
    if (!strncasecmp(p + 2, name, l) && p[2 + l] == ':') {
      const char *v = p + 3 + l;
      while (*v == ' ') v++;
      return v;
    }
  }
  return NULL;
}

static int serve(int fd, const char *head, int keep) {
  char method[8], target[1024];
  if (sscanf(head, "%7s %1023s", method, target) != 2) return respond_text(fd, 400, "Bad Request", "bad request", 0, 0) ? -1 : 0;
  int is_head = !strcmp(method, "HEAD");
  if (strcmp(method, "GET") && !is_head) return respond_text(fd, 405, "Method Not Allowed", "GET or HEAD", 0, keep);
  char *q = strchr(target, '?');
  if (q) *q = 0;
  char *p = target;
  if (*p != '/' || strncmp(p + 1, key, strlen(key)) || p[1 + strlen(key)] != '/') return respond_text(fd, 404, "Not Found", "not found", is_head, keep);
  p += 2 + strlen(key);
  char *slash = strchr(p, '/');
  if (!slash) return respond_text(fd, 404, "Not Found", "not found", is_head, keep);
  *slash = 0;
  const char *file = slash + 1;
  conv *c = film_get(p);
  if (!c) return respond_text(fd, 404, "Not Found", "no such film", is_head, keep);
  int r;
  if (!strcmp(file, "index.m3u8") || !strcmp(file, "master.m3u8")) {
    char *pl = !strcmp(file, "index.m3u8") ? conv_playlist(c) : conv_master(c);
    r = pl ? respond(fd, 200, "OK", "application/vnd.apple.mpegurl", pl, strlen(pl), is_head, keep, NULL) : respond_text(fd, 500, "Internal Server Error", "out of memory", is_head, 0);
    free(pl);
  } else {
    char *end = NULL;
    long n = strtol(file, &end, 10);
    if (end == file || strcmp(end, ".ts") || n < 0 || n > 1000000) {
      r = respond_text(fd, 404, "Not Found", "not found", is_head, keep);
    } else {
      char why[256] = "";
      segbuf *b = conv_segment(c, (int)n, SEGMENT_WAIT_MS, why, sizeof why);
      if (!b) {
        vlog("segment %ld not served: %s", n, why);
        r = respond_text(fd, 503, "Service Unavailable", why, is_head, 0);
      } else {
        size_t from = 0, to = b->len;
        const char *range = header(head, "Range");
        char extra[96] = "";
        int status = 200;
        long long a = -1, z = -1;
        if (range && sscanf(range, "bytes=%lld-%lld", &a, &z) >= 1 && a >= 0 && (size_t)a < b->len) {
          from = (size_t)a;
          if (z >= a && (size_t)z < b->len) to = (size_t)z + 1;
          status = 206;
          snprintf(extra, sizeof extra, "Content-Range: bytes %zu-%zu/%zu\r\n", from, to - 1, b->len);
        }
        r = respond(fd, status, status == 206 ? "Partial Content" : "OK", "video/mp2t", b->data + from, to - from, is_head, keep, extra);
        conv_segment_done(c, b);
      }
    }
  }
  conv_unref(c);
  return r;
}

static void *connection(void *arg) {
  int fd = (int)(intptr_t)arg;
  char head[16384];
  for (int first = 1;; first = 0) {
    int n = read_head(fd, head, sizeof head, first);
    if (n <= 0) break;
    const char *conn = header(head, "Connection");
    int keep = strstr(head, "HTTP/1.1") != NULL;
    if (conn && !strncasecmp(conn, "close", 5)) keep = 0;
    if (conn && !strncasecmp(conn, "keep-alive", 10)) keep = 1;
    if (serve(fd, head, keep) < 0 || !keep) break;
  }
  close(fd);
  pthread_mutex_lock(&lock);
  connections--;
  pthread_mutex_unlock(&lock);
  return NULL;
}

static void *acceptor(void *arg) {
  (void)arg;
  for (;;) {
    int fd = accept(listen_fd, NULL, NULL);
    if (fd < 0) {
      if (errno == EINTR || errno == ECONNABORTED || errno == EMFILE || errno == ENFILE) {
        if (errno == EMFILE || errno == ENFILE) usleep(100000);
        continue;
      }
      vlog("the server stopped taking connections: %s", strerror(errno));
      break;
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
    pthread_mutex_lock(&lock);
    int busy = connections >= MAX_CONNECTIONS;
    if (!busy) connections++;
    pthread_mutex_unlock(&lock);
    if (busy) {
      respond_text(fd, 503, "Service Unavailable", "busy", 0, 0);
      close(fd);
      continue;
    }
    pthread_t t;
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&at, 256 * 1024);
    if (pthread_create(&t, &at, connection, (void *)(intptr_t)fd) != 0) {
      close(fd);
      pthread_mutex_lock(&lock);
      connections--;
      pthread_mutex_unlock(&lock);
    }
    pthread_attr_destroy(&at);
  }
  return NULL;
}

static void make_key(void) {
  uint8_t r[18];
  int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  ssize_t got = fd >= 0 ? read(fd, r, sizeof r) : -1;
  if (fd >= 0) close(fd);
  if (got != (ssize_t)sizeof r) {
    uint64_t x = (uint64_t)now_ms() * 0x9E3779B97F4A7C15ull ^ (uint64_t)(uintptr_t)&got;
    for (size_t i = 0; i < sizeof r; i++) {
      x ^= x << 13;
      x ^= x >> 7;
      x ^= x << 17;
      r[i] = (uint8_t)x;
    }
  }
  static const char t[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  for (int i = 0, k = 0; i < 18; i += 3) {
    uint32_t v = (uint32_t)r[i] << 16 | (uint32_t)r[i + 1] << 8 | r[i + 2];
    key[k++] = t[v >> 18];
    key[k++] = t[(v >> 12) & 63];
    key[k++] = t[(v >> 6) & 63];
    key[k++] = t[v & 63];
  }
  key[24] = 0;
}

static int start_locked(char *err, size_t errlen) {
  if (listen_fd >= 0) return 0;
  signal(SIGPIPE, SIG_IGN);
  av_log_set_callback(ff_log);
  int fd = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0) {
    snprintf(err, errlen, "socket: %s", strerror(errno));
    return -1;
  }
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  struct sockaddr_in a;
  memset(&a, 0, sizeof a);
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = 0;
  socklen_t al = sizeof a;
  if (bind(fd, (struct sockaddr *)&a, sizeof a) < 0 || listen(fd, 16) < 0 || getsockname(fd, (struct sockaddr *)&a, &al) < 0) {
    snprintf(err, errlen, "listen: %s", strerror(errno));
    close(fd);
    return -1;
  }
  listen_fd = fd;
  port = ntohs(a.sin_port);
  make_key();
  if (pthread_create(&accept_thread, NULL, acceptor, NULL) != 0) {
    snprintf(err, errlen, "could not start the server's thread");
    close(fd);
    listen_fd = -1;
    return -1;
  }
  pthread_detach(accept_thread);
  vlog("the converter %s listens on 127.0.0.1:%d", VTC_VERSION, port);
  return 0;
}

char *vtc_start(const char *ca_file) {
  (void)ca_file;
  char err[256];
  pthread_mutex_lock(&lock);
  int r = start_locked(err, sizeof err);
  int p = port;
  pthread_mutex_unlock(&lock);
  if (r < 0) return json_error("%s", err);
  sbuf b;
  sb_init(&b);
  sb_printf(&b, "{\"ok\":true,\"port\":%d,\"key\":\"%s\",\"version\":\"%s\",\"ffmpeg\":", p, key, VTC_VERSION);
  sb_json_str(&b, av_version_info());
  sb_putc(&b, '}');
  return sb_take(&b);
}

char *vtc_probe(const char *url, const char *options_json) {
  jv *o = jv_parse(options_json ? options_json : "{}");
  sbuf hdr;
  sb_init(&hdr);
  const jv *h = jv_get(o, "headers");
  if (h && h->type == JV_OBJ)
    for (const jv *e = h->child; e; e = e->next)
      if (e->type == JV_STR && e->key && !strpbrk(e->key, "\r\n:") && !strpbrk(e->str, "\r\n")) sb_printf(&hdr, "%s: %s\r\n", e->key, e->str);
  char err[256] = "";
  int64_t t0 = now_ms();
  input *in = input_open(url, hdr.s ? hdr.s : "", jv_str(o, "name", ""), (int)jv_num(o, "timeout_ms", 30000), err, sizeof err);
  sb_free(&hdr);
  jv_free(o);
  if (!in) {
    vlog("probe failed: %s", err);
    return json_error("%s", err);
  }
  char *json = media_probe_json(in);
  vlog("probed in %lld ms (%lld bytes read)", (long long)(now_ms() - t0), (long long)http_src_bytes(in->src));
  input_close(in);
  return json;
}

char *vtc_open(const char *url, const char *plan_json) {
  char err[256];
  pthread_mutex_lock(&lock);
  int r = start_locked(err, sizeof err);
  int id_n = ++next_id;
  pthread_mutex_unlock(&lock);
  if (r < 0) return json_error("%s", err);
  jv *plan = jv_parse(plan_json ? plan_json : "{}");
  if (!plan || plan->type != JV_OBJ) {
    jv_free(plan);
    return json_error("the plan is not JSON");
  }
  char id[24];
  snprintf(id, sizeof id, "f%d", id_n);
  char *errjson = NULL;
  conv *c = conv_open(id, url, plan, &errjson);
  jv_free(plan);
  if (!c) return errjson ? errjson : json_error("could not open the film");
  conv *gone = NULL;
  pthread_mutex_lock(&lock);
  int slot = -1;
  for (int i = 0; i < MAX_FILMS; i++)
    if (!films[i].c) {
      slot = i;
      break;
    }
  if (slot < 0) {
    slot = 0;
    gone = films[0].c;
    memmove(films, films + 1, sizeof films[0] * (MAX_FILMS - 1));
    slot = MAX_FILMS - 1;
  }
  snprintf(films[slot].id, sizeof films[slot].id, "%s", id);
  films[slot].c = c;
  int p = port;
  pthread_mutex_unlock(&lock);
  if (gone) conv_close(gone);
  sbuf b;
  sb_init(&b);
  sb_printf(&b, "{\"ok\":true,\"id\":\"%s\",\"url\":\"http://127.0.0.1:%d/%s/%s/master.m3u8\",\"media\":\"http://127.0.0.1:%d/%s/%s/index.m3u8\",\"segments\":%d,\"duration\":", id, p, key,
            id, p, key, id, conv_segment_count(c));
  sb_json_num(&b, conv_duration(c));
  sb_printf(&b, ",\"indexed\":%s}", conv_indexed(c) ? "true" : "false");
  return sb_take(&b);
}

void vtc_close(const char *id) {
  if (!id) return;
  conv *c = NULL;
  pthread_mutex_lock(&lock);
  for (int i = 0; i < MAX_FILMS; i++) {
    if (films[i].c && !strcmp(films[i].id, id)) {
      c = films[i].c;
      films[i].c = NULL;
      films[i].id[0] = 0;
      break;
    }
  }
  pthread_mutex_unlock(&lock);
  if (c) {
    vlog("%s closed", id);
    conv_close(c);
  }
}

char *vtc_status(const char *id) {
  conv *c = id ? film_get(id) : NULL;
  if (!c) return json_error("no film %s", id ? id : "");
  char *s = conv_status_json(c);
  conv_unref(c);
  return s;
}

char *vtc_subtitles(const char *id, int stream, int64_t since_ms, int max) {
  conv *c = id ? film_get(id) : NULL;
  if (!c) return json_error("no film %s", id ? id : "");
  char *s = conv_subtitles_json(c, stream, since_ms, max > 0 ? max : 50);
  conv_unref(c);
  return s;
}

char *vtc_log(void) { return log_json(); }

void vtc_free(char *s) { free(s); }
