
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define EXPORT __attribute__((visibility("default")))

struct wl_interface;

struct wl_message {
  const char *name;
  const char *signature;
  const struct wl_interface **types;
};

struct wl_interface {
  const char *name;
  int version;
  int method_count;
  const struct wl_message *methods;
  int event_count;
  const struct wl_message *events;
};

extern const struct wl_interface wl_surface_interface;
extern const struct wl_interface wl_region_interface;

EXPORT int vyse_fallback_present(void) { return 1; }

enum { kFutexWait = 0, kFutexWake = 1, kFutexWaitBitset = 9, kFutexClockRealtime = 256 };
#define VYSE_BITSET_ANY (~0u)

struct vyse_futex_time {
  long tv_sec;
  long tv_nsec;
};

EXPORT void _ZNSt28__atomic_futex_unsigned_base19_M_futex_notify_allEPj(unsigned *addr) {
  syscall(SYS_futex, addr, kFutexWake, INT_MAX);
}

static bool vyse_futex_wait(unsigned *addr, unsigned val, bool has_timeout, long long s, long long ns,
                            bool realtime) {
  if (!has_timeout) {
    syscall(SYS_futex, addr, kFutexWait, val, NULL);
    return true;
  }
  if (s < 0) return false;
  struct vyse_futex_time at;
  at.tv_sec = s > LONG_MAX ? LONG_MAX : (long)s;
  at.tv_nsec = (long)ns;
  if (syscall(SYS_futex, addr, kFutexWaitBitset | (realtime ? kFutexClockRealtime : 0), val, &at, NULL,
              VYSE_BITSET_ANY) == -1) {
    if (errno == ETIMEDOUT) return false;
    if (errno != ENOSYS) return true;
    struct timespec now;
    clock_gettime(realtime ? CLOCK_REALTIME : CLOCK_MONOTONIC, &now);
    struct vyse_futex_time left;
    left.tv_sec = (long)(s - now.tv_sec);
    left.tv_nsec = (long)(ns - now.tv_nsec);
    if (left.tv_nsec < 0) {
      left.tv_nsec += 1000000000;
      --left.tv_sec;
    }
    if (left.tv_sec < 0) return false;
    if (syscall(SYS_futex, addr, kFutexWait, val, &left) == -1 && errno == ETIMEDOUT) return false;
  }
  return true;
}

EXPORT bool _ZNSt28__atomic_futex_unsigned_base19_M_futex_wait_untilEPjjbNSt6chrono8durationIxSt5ratioILx1ELx1EEEENS2_IxS3_ILx1ELx1000000000EEEE(
    unsigned *addr, unsigned val, bool has_timeout, long long s, long long ns) {
  return vyse_futex_wait(addr, val, has_timeout, s, ns, true);
}

EXPORT bool _ZNSt28__atomic_futex_unsigned_base26_M_futex_wait_until_steadyEPjjbNSt6chrono8durationIxSt5ratioILx1ELx1EEEENS2_IxS3_ILx1ELx1000000000EEEE(
    unsigned *addr, unsigned val, bool has_timeout, long long s, long long ns) {
  return vyse_futex_wait(addr, val, has_timeout, s, ns, false);
}

EXPORT int __snprintf(char *out, size_t size, const char *format, ...) {
  va_list args;
  va_start(args, format);
  const int n = vsnprintf(out, size, format, args);
  va_end(args);
  return n;
}

#define VYSE_LG_MALLOC(name)                                                                    \
  EXPORT void *name(void) {                                                                     \
    fprintf(stderr, "[vyse] a library of the TV asked for LG's " #name "(): answered with nothing\n"); \
    return NULL;                                                                                \
  }
VYSE_LG_MALLOC(get_arena_ptr)
VYSE_LG_MALLOC(put_arena_ptr)
VYSE_LG_MALLOC(get_heap_info)
VYSE_LG_MALLOC(get_heap_info_next)
VYSE_LG_MALLOC(malloc_info_fragmentation)
VYSE_LG_MALLOC(malloc_info_trace)

static const struct wl_interface vyse_imported_interface = {"wl_webos_imported", 2, 0, NULL, 0, NULL};

EXPORT extern const struct wl_interface wl_webos_exported_interface;

static const struct wl_interface *vyse_foreign_types[] = {
    &wl_webos_exported_interface, &wl_surface_interface, NULL,
    &vyse_imported_interface, NULL, NULL,
};

static const struct wl_message vyse_foreign_requests[] = {
    {"destroy", "", vyse_foreign_types + 2},
    {"export_element", "nou", vyse_foreign_types + 0},
    {"import_element", "nsu", vyse_foreign_types + 3},
};

EXPORT const struct wl_interface wl_webos_foreign_interface = {
    "wl_webos_foreign", 1, 3, vyse_foreign_requests, 0, NULL,
};

static const struct wl_interface *vyse_exported_types[] = {
    &wl_region_interface, &wl_region_interface, &wl_region_interface, NULL, NULL,
};

static const struct wl_message vyse_exported_requests[] = {
    {"destroy", "", vyse_exported_types + 3},
    {"set_exported_window", "oo", vyse_exported_types + 0},
    {"set_crop_region", "2ooo", vyse_exported_types + 0},
    {"set_property", "2ss", vyse_exported_types + 3},
};

static const struct wl_message vyse_exported_events[] = {
    {"window_id_assigned", "su", vyse_exported_types + 3},
};

EXPORT const struct wl_interface wl_webos_exported_interface = {
    "wl_webos_exported", 2, 4, vyse_exported_requests, 1, vyse_exported_events,
};
