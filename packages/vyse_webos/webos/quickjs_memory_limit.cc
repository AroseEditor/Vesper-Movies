
#include <stddef.h>

#include "quickjs/quickjs.h"

extern "C" __attribute__((visibility("default"))) __attribute__((used)) void jsSetMemoryLimit(JSRuntime* rt, size_t limit) {
  JS_SetMemoryLimit(rt, limit);
}
