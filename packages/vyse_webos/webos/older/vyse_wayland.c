
#define _GNU_SOURCE

#include <dlfcn.h>
#include <pthread.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))

struct wl_interface;
struct wl_proxy;
struct wl_array;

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

struct wl_object {
  const struct wl_interface *interface;
  const void *implementation;
  uint32_t id;
};

union wl_argument {
  int32_t i;
  uint32_t u;
  int32_t f;
  const char *s;
  struct wl_object *o;
  uint32_t n;
  struct wl_array *a;
  int32_t h;
};

#define VYSE_MARSHAL_FLAG_DESTROY 1u
#define VYSE_MAX_ARGS 20
#define VYSE_REGISTRY_BIND 0u
#define VYSE_POINTER_SET_CURSOR 0u

typedef void (*vyse_listener)(void);

static struct {
  struct wl_proxy *(*array_flags)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, union wl_argument *);
  struct wl_proxy *(*array_constructor)(struct wl_proxy *, uint32_t, union wl_argument *, const struct wl_interface *, uint32_t);
  void (*array)(struct wl_proxy *, uint32_t, union wl_argument *);
  void (*destroy)(struct wl_proxy *);
  int (*add_listener)(struct wl_proxy *, vyse_listener *, void *);
  uint32_t (*get_version)(struct wl_proxy *);
} tv;

static pthread_once_t vyse_looked = PTHREAD_ONCE_INIT;

static void vyse_look(void) {
  tv.array_flags = (struct wl_proxy * (*)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, union wl_argument *))
      dlsym(RTLD_NEXT, "wl_proxy_marshal_array_flags");
  tv.array_constructor = (struct wl_proxy * (*)(struct wl_proxy *, uint32_t, union wl_argument *, const struct wl_interface *, uint32_t))
      dlsym(RTLD_NEXT, "wl_proxy_marshal_array_constructor_versioned");
  tv.array = (void (*)(struct wl_proxy *, uint32_t, union wl_argument *))dlsym(RTLD_NEXT, "wl_proxy_marshal_array");
  tv.destroy = (void (*)(struct wl_proxy *))dlsym(RTLD_NEXT, "wl_proxy_destroy");
  tv.add_listener = (int (*)(struct wl_proxy *, vyse_listener *, void *))dlsym(RTLD_NEXT, "wl_proxy_add_listener");
  tv.get_version = (uint32_t (*)(struct wl_proxy *))dlsym(RTLD_NEXT, "wl_proxy_get_version");
  if (tv.add_listener == NULL || (tv.array_flags == NULL && (tv.array_constructor == NULL || tv.array == NULL || tv.destroy == NULL))) {
    fprintf(stderr, "[vyse] the TV's Wayland library lacks what the app sends its requests with\n");
  }
}

#define VYSE_REGISTRIES 32
#define VYSE_OFFERS 160

struct vyse_registry {
  struct wl_proxy *registry;
  vyse_listener *listener;
  int count;
  struct {
    uint32_t name;
    uint32_t version;
  } offers[VYSE_OFFERS];
};

static pthread_mutex_t vyse_lock = PTHREAD_MUTEX_INITIALIZER;
static struct vyse_registry vyse_registries[VYSE_REGISTRIES];

static int vyse_is_registry(struct wl_proxy *proxy) {
  const struct wl_interface *own = proxy == NULL ? NULL : ((const struct wl_object *)proxy)->interface;
  return own != NULL && own->name != NULL && strcmp(own->name, "wl_registry") == 0;
}

static struct vyse_registry *vyse_find(struct wl_proxy *registry) {
  for (int i = 0; i < VYSE_REGISTRIES; i++) {
    if (vyse_registries[i].registry == registry) return &vyse_registries[i];
  }
  return NULL;
}

static uint32_t vyse_offered(struct wl_proxy *registry, uint32_t name) {
  uint32_t version = 0;
  pthread_mutex_lock(&vyse_lock);
  const struct vyse_registry *r = vyse_find(registry);
  if (r != NULL) {
    for (int i = 0; i < r->count; i++) {
      if (r->offers[i].name == name) {
        version = r->offers[i].version;
        break;
      }
    }
  }
  pthread_mutex_unlock(&vyse_lock);
  return version;
}

static void vyse_on_global(void *data, struct wl_proxy *registry, uint32_t name, const char *interface, uint32_t version) {
  vyse_listener *listener = NULL;
  int first = 0;
  pthread_mutex_lock(&vyse_lock);
  struct vyse_registry *r = vyse_find(registry);
  if (r != NULL) {
    listener = r->listener;
    first = r == &vyse_registries[0];
    int at = 0;
    while (at < r->count && r->offers[at].name != name) at++;
    if (at < VYSE_OFFERS) {
      r->offers[at].name = name;
      r->offers[at].version = version;
      if (at == r->count) r->count++;
    }
  }
  pthread_mutex_unlock(&vyse_lock);
  if (first) fprintf(stderr, "[vyse] the compositor offers %s, version %u\n", interface != NULL ? interface : "?", version);
  if (listener != NULL && listener[0] != NULL) {
    ((void (*)(void *, struct wl_proxy *, uint32_t, const char *, uint32_t))listener[0])(data, registry, name, interface, version);
  }
}

static void vyse_on_global_remove(void *data, struct wl_proxy *registry, uint32_t name) {
  vyse_listener *listener = NULL;
  pthread_mutex_lock(&vyse_lock);
  struct vyse_registry *r = vyse_find(registry);
  if (r != NULL) {
    listener = r->listener;
    for (int i = 0; i < r->count; i++) {
      if (r->offers[i].name == name) {
        r->offers[i] = r->offers[--r->count];
        break;
      }
    }
  }
  pthread_mutex_unlock(&vyse_lock);
  if (listener != NULL && listener[1] != NULL) {
    ((void (*)(void *, struct wl_proxy *, uint32_t))listener[1])(data, registry, name);
  }
}

static vyse_listener vyse_registry_listener[2] = {(vyse_listener)vyse_on_global, (vyse_listener)vyse_on_global_remove};

#define VYSE_POINTERS 8

enum { VYSE_NOBODY, VYSE_GIVEN_HERE, VYSE_EMBEDDERS, VYSE_LEFT_ALONE };

static struct {
  struct wl_proxy *pointer;
  int listener;
} vyse_pointers[VYSE_POINTERS];
static int vyse_pointer_count;
static vyse_listener *vyse_pointer_listener;
static void *vyse_pointer_data;
static uint32_t vyse_pointer_version;

static int vyse_is(struct wl_proxy *proxy, const char *name) {
  const struct wl_interface *own = proxy == NULL ? NULL : ((const struct wl_object *)proxy)->interface;
  return own != NULL && own->name != NULL && strcmp(own->name, name) == 0;
}

static uint32_t vyse_version(struct wl_proxy *proxy) { return tv.get_version != NULL ? tv.get_version(proxy) : 0; }

static void vyse_listen_to_every_pointer(void) {
  if (vyse_pointer_listener == NULL) return;
  for (int i = 0; i < vyse_pointer_count; i++) {
    if (vyse_pointers[i].listener != VYSE_NOBODY) continue;
    const uint32_t version = vyse_version(vyse_pointers[i].pointer);
    if (version != 0 && vyse_pointer_version != 0 && version > vyse_pointer_version) {
      vyse_pointers[i].listener = VYSE_LEFT_ALONE;
      fprintf(stderr, "[vyse] a pointer of another seat is version %u, newer than the app's %u: not listened to\n", version, vyse_pointer_version);
      continue;
    }
    if (tv.add_listener(vyse_pointers[i].pointer, vyse_pointer_listener, vyse_pointer_data) == 0) {
      vyse_pointers[i].listener = VYSE_GIVEN_HERE;
      fprintf(stderr, "[vyse] the pointer of another seat (%d) now reaches the app (a Magic Remote's, perhaps)\n", i);
    } else {
      vyse_pointers[i].listener = VYSE_LEFT_ALONE;
    }
  }
}

static void vyse_note_pointer(struct wl_proxy *pointer) {
  pthread_mutex_lock(&vyse_lock);
  if (vyse_pointer_count < VYSE_POINTERS) {
    vyse_pointers[vyse_pointer_count].pointer = pointer;
    vyse_pointers[vyse_pointer_count].listener = VYSE_NOBODY;
    vyse_pointer_count++;
    vyse_listen_to_every_pointer();
  }
  pthread_mutex_unlock(&vyse_lock);
}

static int vyse_pointer_listened(struct wl_proxy *pointer, vyse_listener *implementation, void *data) {
  pthread_mutex_lock(&vyse_lock);
  int at = -1;
  for (int i = 0; i < vyse_pointer_count; i++) {
    if (vyse_pointers[i].pointer == pointer) at = i;
  }
  int result;
  if (at >= 0 && vyse_pointers[at].listener == VYSE_GIVEN_HERE) {
    vyse_pointers[at].listener = VYSE_EMBEDDERS;
    result = 0;
  } else {
    result = tv.add_listener(pointer, implementation, data);
    if (result == 0 && at >= 0) vyse_pointers[at].listener = VYSE_EMBEDDERS;
  }
  if (result == 0 && vyse_pointer_listener == NULL) {
    vyse_pointer_listener = implementation;
    vyse_pointer_data = data;
    vyse_pointer_version = vyse_version(pointer);
  }
  vyse_listen_to_every_pointer();
  pthread_mutex_unlock(&vyse_lock);
  return result;
}

EXPORT int wl_proxy_add_listener(struct wl_proxy *proxy, vyse_listener *implementation, void *data) {
  pthread_once(&vyse_looked, vyse_look);
  if (tv.add_listener == NULL) return -1;
  if (implementation != NULL && vyse_is(proxy, "wl_pointer")) return vyse_pointer_listened(proxy, implementation, data);
  if (implementation == NULL || !vyse_is_registry(proxy)) return tv.add_listener(proxy, implementation, data);

  pthread_mutex_lock(&vyse_lock);
  struct vyse_registry *r = vyse_find(proxy);
  if (r == NULL) r = vyse_find(NULL);
  if (r == NULL) {
    pthread_mutex_unlock(&vyse_lock);
    return tv.add_listener(proxy, implementation, data);
  }
  const int result = tv.add_listener(proxy, vyse_registry_listener, data);
  if (result == 0) {
    r->registry = proxy;
    r->listener = implementation;
    r->count = 0;
  }
  pthread_mutex_unlock(&vyse_lock);
  return result;
}

EXPORT struct wl_proxy *wl_proxy_marshal_flags(struct wl_proxy *proxy, uint32_t opcode,
                                                const struct wl_interface *interface,
                                                uint32_t version, uint32_t flags, ...) {
  union wl_argument args[VYSE_MAX_ARGS];
  const struct wl_interface *own = ((const struct wl_object *)proxy)->interface;
  if (opcode == VYSE_POINTER_SET_CURSOR && own->name != NULL && strcmp(own->name, "wl_pointer") == 0) {
    static int said;
    if (!said) {
      said = 1;
      fprintf(stderr, "[vyse] wl_pointer.set_cursor left unsent (it breaks the pointer on webOS)\n");
    }
    return NULL;
  }
  const char *signature = own->methods[opcode].signature;
  int count = 0;
  va_list ap;
  va_start(ap, flags);
  for (const char *c = signature; *c != '\0' && count < VYSE_MAX_ARGS; c++) {
    switch (*c) {
      case 'i':
        args[count++].i = va_arg(ap, int32_t);
        break;
      case 'u':
        args[count++].u = va_arg(ap, uint32_t);
        break;
      case 'f':
        args[count++].f = va_arg(ap, int32_t);
        break;
      case 's':
        args[count++].s = va_arg(ap, const char *);
        break;
      case 'o':
      case 'n':
        args[count++].o = va_arg(ap, struct wl_object *);
        break;
      case 'a':
        args[count++].a = va_arg(ap, struct wl_array *);
        break;
      case 'h':
        args[count++].h = va_arg(ap, int32_t);
        break;
      default:
        break;
    }
  }
  va_end(ap);

  if (interface != NULL && opcode == VYSE_REGISTRY_BIND && strcmp(signature, "usun") == 0 && vyse_is_registry(proxy)) {
    const uint32_t offered = vyse_offered(proxy, args[0].u);
    if (offered != 0 && offered < version) {
      fprintf(stderr, "[vyse] %s: this TV's compositor has version %u of it, the app asked for %u and is given %u\n",
              interface->name != NULL ? interface->name : "?", offered, version, offered);
      version = offered;
      args[2].u = offered;
    }
  }

  pthread_once(&vyse_looked, vyse_look);
  const int pointer = interface != NULL && opcode == 0 && own->name != NULL && strcmp(own->name, "wl_seat") == 0;
  struct wl_proxy *made = NULL;
  if (tv.array_flags != NULL) {
    made = tv.array_flags(proxy, opcode, interface, version, flags, args);
  } else {
    if (interface != NULL) {
      if (tv.array_constructor != NULL) made = tv.array_constructor(proxy, opcode, args, interface, version);
    } else if (tv.array != NULL) {
      tv.array(proxy, opcode, args);
    }
    if ((flags & VYSE_MARSHAL_FLAG_DESTROY) != 0 && tv.destroy != NULL) tv.destroy(proxy);
  }
  if (pointer && made != NULL) vyse_note_pointer(made);
  return made;
}
