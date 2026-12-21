#include "http_src.h"

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#include "util.h"

#define BUF_SIZE (256 * 1024)
#define READ_THROUGH (1024 * 1024)
#define TRIES 4

struct http_src {
  char host[256];
  char port[8];
  char *path;
  char *headers;
  int timeout_ms;
  const volatile int *stop;

  int fd;
  int chunked;
  int64_t chunk_left;
  int64_t body_left;
  int64_t skip;

  int64_t pos;
  int64_t size;
  int64_t got;
  int ranges;

  uint8_t *buf;
  int buf_pos, buf_len;
  char type[96];
  char error[256];
};

static void set_error(http_src *s, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void set_error(http_src *s, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(s->error, sizeof s->error, fmt, ap);
  va_end(ap);
}

static int stopped(const http_src *s) { return s->stop && *s->stop; }

http_src *http_src_new(const char *url, const char *headers, int timeout_ms, const volatile int *stop) {
  if (!url || strncmp(url, "http://", 7) != 0) return NULL;
  http_src *s = calloc(1, sizeof *s);
  if (!s) return NULL;
  s->fd = -1;
  s->size = -1;
  s->ranges = 1;
  s->timeout_ms = timeout_ms > 0 ? timeout_ms : 30000;
  s->stop = stop;
  const char *h = url + 7;
  const char *slash = strchr(h, '/');
  size_t hostlen = slash ? (size_t)(slash - h) : strlen(h);
  char hostport[300];
  if (hostlen >= sizeof hostport) goto fail;
  memcpy(hostport, h, hostlen);
  hostport[hostlen] = 0;
  char *colon = strrchr(hostport, ':');
  if (colon && !strchr(colon, ']')) {
    *colon = 0;
    snprintf(s->port, sizeof s->port, "%s", colon + 1);
  } else {
    snprintf(s->port, sizeof s->port, "80");
  }
  snprintf(s->host, sizeof s->host, "%s", hostport);
  s->path = strdup(slash ? slash : "/");
  s->headers = strdup(headers ? headers : "");
  s->buf = malloc(BUF_SIZE);
  if (!s->path || !s->headers || !s->buf) goto fail;
  return s;
fail:
  http_src_free(s);
  return NULL;
}

static void drop_connection(http_src *s) {
  if (s->fd >= 0) close(s->fd);
  s->fd = -1;
  s->buf_pos = s->buf_len = 0;
  s->chunked = 0;
  s->chunk_left = 0;
  s->body_left = -1;
  s->skip = 0;
}

void http_src_free(http_src *s) {
  if (!s) return;
  drop_connection(s);
  free(s->path);
  free(s->headers);
  free(s->buf);
  free(s);
}

static int wait_fd(http_src *s, int fd, int write, int ms) {
  int64_t until = now_ms() + ms;
  for (;;) {
    if (stopped(s)) return -2;
    int64_t left = until - now_ms();
    if (left <= 0) return 0;
    struct pollfd p = {fd, (short)(write ? POLLOUT : POLLIN), 0};
    int r = poll(&p, 1, left > 1000 ? 1000 : (int)left);
    if (r > 0) return (p.revents & (POLLERR | POLLNVAL)) && !(p.revents & (POLLIN | POLLHUP)) ? -1 : 1;
    if (r < 0 && errno != EINTR) return -1;
  }
}

static int connect_to(http_src *s) {
  struct addrinfo hints, *res = NULL;
  memset(&hints, 0, sizeof hints);
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  int e = getaddrinfo(s->host, s->port, &hints, &res);
  if (e || !res) {
    set_error(s, "address %s: %s", s->host, gai_strerror(e));
    return -1;
  }
  int fd = -1;
  for (struct addrinfo *a = res; a; a = a->ai_next) {
    fd = socket(a->ai_family, a->ai_socktype | SOCK_CLOEXEC, a->ai_protocol);
    if (fd < 0) continue;
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    if (connect(fd, a->ai_addr, a->ai_addrlen) == 0) break;
    if (errno == EINPROGRESS && wait_fd(s, fd, 1, 10000) == 1) {
      int err = 0;
      socklen_t l = sizeof err;
      getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &l);
      if (!err) break;
    }
    close(fd);
    fd = -1;
  }
  freeaddrinfo(res);
  if (fd < 0) {
    set_error(s, "could not connect to %s:%s", s->host, s->port);
    return -1;
  }
  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
#ifdef SO_NOSIGPIPE
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
  return fd;
}

static int send_all(http_src *s, int fd, const char *data, size_t len) {
  while (len) {
    int w = wait_fd(s, fd, 1, s->timeout_ms);
    if (w != 1) return w == -2 ? -2 : -1;
#ifdef MSG_NOSIGNAL
    ssize_t n = send(fd, data, len, MSG_NOSIGNAL);
#else
    ssize_t n = send(fd, data, len, 0);
#endif
    if (n < 0) {
      if (errno == EAGAIN || errno == EINTR) continue;
      return -1;
    }
    data += n;
    len -= (size_t)n;
  }
  return 0;
}

static int recv_some(http_src *s, uint8_t *out, int len) {
  for (;;) {
    int w = wait_fd(s, s->fd, 0, s->timeout_ms);
    if (w == -2) return -2;
    if (w == 0) {
      set_error(s, "nothing came for %d s", s->timeout_ms / 1000);
      return -1;
    }
    if (w < 0) return -1;
    ssize_t n = recv(s->fd, out, (size_t)len, 0);
    if (n < 0) {
      if (errno == EAGAIN || errno == EINTR) continue;
      set_error(s, "read: %s", strerror(errno));
      return -1;
    }
    if (n > 0) s->got += n;
    return (int)n;
  }
}

static int fill(http_src *s) {
  if (s->buf_pos < s->buf_len) return 1;
  int n = recv_some(s, s->buf, BUF_SIZE);
  if (n <= 0) return n;
  s->buf_pos = 0;
  s->buf_len = n;
  return 1;
}

static int read_line(http_src *s, char *line, size_t cap) {
  size_t n = 0;
  for (;;) {
    int f = fill(s);
    if (f <= 0) return f == 0 ? -1 : f;
    char c = (char)s->buf[s->buf_pos++];
    if (c == '\n') break;
    if (c != '\r' && n + 1 < cap) line[n++] = c;
  }
  line[n] = 0;
  return 0;
}

static int request(http_src *s, int64_t pos) {
  drop_connection(s);
  s->fd = connect_to(s);
  if (s->fd < 0) return -1;
  sbuf req;
  sb_init(&req);
  sb_printf(&req, "GET %s HTTP/1.1\r\nHost: %s:%s\r\nUser-Agent: Vesper-Movies\r\nAccept: */*\r\nConnection: close\r\n", s->path, s->host, s->port);
  if (s->ranges) sb_printf(&req, "Range: bytes=%lld-\r\n", (long long)pos);
  sb_puts(&req, s->headers);
  sb_puts(&req, "\r\n");
  if (req.failed) {
    sb_free(&req);
    return -1;
  }
  int r = send_all(s, s->fd, req.s, req.len);
  sb_free(&req);
  if (r < 0) {
    if (r == -1) set_error(s, "could not send the request");
    return r;
  }
  char line[2048];
  r = read_line(s, line, sizeof line);
  if (r < 0) {
    if (r == -1 && !s->error[0]) set_error(s, "no answer");
    return r;
  }
  int status = 0;
  if (sscanf(line, "HTTP/%*s %d", &status) != 1) {
    set_error(s, "not an HTTP answer");
    return -1;
  }
  int64_t length = -1, range_start = -1, range_total = -1;
  s->chunked = 0;
  for (;;) {
    r = read_line(s, line, sizeof line);
    if (r < 0) return r;
    if (!line[0]) break;
    char *colon = strchr(line, ':');
    if (!colon) continue;
    *colon = 0;
    char *v = colon + 1;
    while (*v == ' ' || *v == '\t') v++;
    if (!strcasecmp(line, "Content-Length")) length = strtoll(v, NULL, 10);
    else if (!strcasecmp(line, "Content-Range")) {
      long long a, b, t;
      if (sscanf(v, "bytes %lld-%lld/%lld", &a, &b, &t) == 3) range_start = a, range_total = t;
      else if (sscanf(v, "bytes */%lld", &t) == 1) range_total = t;
    } else if (!strcasecmp(line, "Transfer-Encoding") && strstr(v, "chunked")) s->chunked = 1;
    else if (!strcasecmp(line, "Content-Type")) snprintf(s->type, sizeof s->type, "%s", v);
  }
  if (status == 416) {
    if (range_total >= 0) s->size = range_total;
    s->body_left = 0;
    s->pos = pos;
    return 0;
  }
  if (status == 206) {
    if (range_start != pos) {
      set_error(s, "asked for %lld, got %lld", (long long)pos, (long long)range_start);
      return -1;
    }
    if (range_total >= 0) s->size = range_total;
    s->body_left = length;
    s->pos = pos;
    return 0;
  }
  if (status == 200) {
    if (length >= 0) s->size = length;
    s->body_left = length;
    s->pos = pos;
    if (pos > 0) {
      s->ranges = 0;
      if (pos > 64LL * 1024 * 1024) {
        set_error(s, "the server can't start part way (no Range)");
        return -3;
      }
      s->skip = pos;
    }
    return 0;
  }
  set_error(s, "HTTP %d", status);
  return status >= 500 || status == 408 || status == 429 ? -1 : -3;
}

int http_src_open(http_src *s, char *err, size_t errlen) {
  int r = -1;
  for (int t = 0; t < TRIES; t++) {
    if (t) usleep(500000u << (t - 1));
    r = request(s, s->pos);
    if (r == 0 || r == -2 || r == -3) break;
  }
  if (r != 0 && err) snprintf(err, errlen, "%s", r == -2 ? "stopped" : s->error);
  return r == 0 ? 0 : -1;
}

static int body_read(http_src *s, uint8_t *out, int len) {
  if (s->chunked) {
    if (s->chunk_left == 0) {
      char line[64];
      int r = read_line(s, line, sizeof line);
      if (r < 0) return r;
      if (!line[0]) {
        r = read_line(s, line, sizeof line);
        if (r < 0) return r;
      }
      s->chunk_left = strtoll(line, NULL, 16);
      if (s->chunk_left == 0) return 0;
    }
    if (len > s->chunk_left) len = (int)s->chunk_left;
  } else if (s->body_left >= 0) {
    if (s->body_left == 0) return 0;
    if (len > s->body_left) len = (int)s->body_left;
  }
  int f = fill(s);
  if (f <= 0) return f;
  int n = s->buf_len - s->buf_pos;
  if (n > len) n = len;
  memcpy(out, s->buf + s->buf_pos, (size_t)n);
  s->buf_pos += n;
  if (s->chunked) s->chunk_left -= n;
  else if (s->body_left > 0) s->body_left -= n;
  return n;
}

int http_src_read(http_src *s, uint8_t *out, int len) {
  if (len <= 0) return 0;
  if (s->size >= 0 && s->pos >= s->size) return 0;
  for (int t = 0;; t++) {
    if (stopped(s)) return -2;
    if (s->fd < 0) {
      int r = request(s, s->pos);
      if (r == -2) return -2;
      if (r == -3) return -1;
      if (r < 0) goto again;
    }
    while (s->skip > 0) {
      uint8_t sink[16384];
      int want = s->skip > (int64_t)sizeof sink ? (int)sizeof sink : (int)s->skip;
      int n = body_read(s, sink, want);
      if (n == -2) return -2;
      if (n <= 0) goto again;
      s->skip -= n;
    }
    {
      int n = body_read(s, out, len);
      if (n > 0) {
        s->pos += n;
        return n;
      }
      if (n == -2) return -2;
      if (n == 0 && (s->size < 0 || s->pos >= s->size)) return 0;
      if (n == 0) set_error(s, "the server ended early at %lld", (long long)s->pos);
    }
  again:
    drop_connection(s);
    if (t + 1 >= TRIES) return -1;
    vlog("read at %lld failed (%s), trying again", (long long)s->pos, s->error);
    usleep(500000u << t);
  }
}

int http_src_seek(http_src *s, int64_t pos) {
  if (pos < 0 || (s->size >= 0 && pos > s->size)) return -1;
  if (pos == s->pos) return 0;
  int64_t ahead = pos - s->pos;
  if (s->fd >= 0 && ahead > 0 && ahead < READ_THROUGH && s->ranges) {
    s->skip += ahead;
    s->pos = pos;
    return 0;
  }
  drop_connection(s);
  s->pos = pos;
  return 0;
}

int64_t http_src_size(const http_src *s) { return s->size; }
int64_t http_src_pos(const http_src *s) { return s->pos; }
int64_t http_src_bytes(const http_src *s) { return s->got; }
const char *http_src_type(const http_src *s) { return s->type; }
const char *http_src_error(const http_src *s) { return s->error; }
